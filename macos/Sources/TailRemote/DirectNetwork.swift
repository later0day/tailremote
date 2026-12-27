import Darwin
import Foundation
import Security

struct DirectNetworkConfig: Equatable, Sendable {
    static let defaultPort: UInt16 = 7444

    static func isValidPort(_ port: Int) -> Bool {
        (1024...65535).contains(port) && port != Int(TSAccess.localPort) && port != TSAccess.remotePort
    }

    static func isValidPort(_ port: UInt16) -> Bool {
        isValidPort(Int(port))
    }

    var enabled: Bool = false
    var port: UInt16 = defaultPort
    var token: String = ""

    var dictionary: [String: Any] {
        ["enabled": enabled, "port": Int(port), "token": token]
    }

    init(enabled: Bool = false, port: UInt16 = defaultPort, token: String = "") {
        self.enabled = enabled
        self.port = port
        self.token = token
    }

    init?(dictionary dict: [String: Any]) {
        guard let enabled = JSONObject.bool(dict, "enabled"),
              let port = JSONObject.int(dict, "port"), (0...65535).contains(port),
              let token = dict["token"] as? String else { return nil }
        self.enabled = enabled
        self.port = UInt16(port)
        self.token = token
    }

    private static let crockfordAlphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ".utf8)
    static let shortTokenLength = 6

    static func generateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: shortTokenLength)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        var chars = [UInt8]()
        chars.reserveCapacity(shortTokenLength)
        for b in bytes {
            chars.append(crockfordAlphabet[Int(b & 31)])
        }
        return String(decoding: chars, as: UTF8.self)
    }

    static func isShortToken(_ token: String) -> Bool {
        let bytes = Array(token.utf8)
        guard bytes.count == shortTokenLength else { return false }
        for b in bytes {
            if !crockfordAlphabet.contains(b) { return false }
        }
        return true
    }

    static func normalizeShortCandidate(_ candidate: String) -> String {
        var out = [UInt8]()
        out.reserveCapacity(candidate.utf8.count)
        for raw in candidate.utf8 {
            if raw == 0x20 || raw == 0x09 || raw == 0x0A || raw == 0x0D || raw == 0x2D {
                continue
            }
            var c = raw
            if c >= 0x61 && c <= 0x7A { c -= 32 }
            if c == 0x4F { c = 0x30 } // O -> 0
            else if c == 0x49 || c == 0x4C { c = 0x31 } // I, L -> 1
            out.append(c)
        }
        return String(decoding: out, as: UTF8.self)
    }

    static func tokenMatches(_ candidate: String, expected: String) -> Bool {
        if isShortToken(expected) {
            return constantTimeEqual(normalizeShortCandidate(candidate), expected)
        }
        return constantTimeEqual(candidate, expected)
    }

    static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let lhs = Array(a.utf8)
        let rhs = Array(b.utf8)
        guard !lhs.isEmpty, lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<lhs.count {
            diff |= lhs[i] ^ rhs[i]
        }
        return diff == 0
    }
}

struct DirectNetworkInterface: Equatable, Sendable {
    let name: String
    let address: String
    let label: String
}

enum DirectNetwork {
    static func interfaces() -> [DirectNetworkInterface] {
        enumerateInterfaces(collectLinkLocal: false).active
    }

    static func resolveHostIP(hostHeader: String?, clientIP: String?) -> String? {
        let lists = enumerateInterfaces(collectLinkLocal: true)
        return resolveHostIP(
            hostHeader: hostHeader,
            clientIP: clientIP,
            active: lists.active,
            linkLocal: lists.linkLocal
        )
    }

    /// IPv6 global unicast addresses (GUAs) suitable for public use, from
    /// UP/RUNNING non-loopback interfaces, deduplicated and stably sorted
    /// (physical adapters first, then by name and address). Dynamically
    /// re-enumerated on every call; empty when this Mac has no public IPv6.
    /// An entry does NOT prove inbound reachability (a router IPv6 firewall
    /// may still drop unsolicited traffic); it is a candidate only.
    static func publicIPv6Addresses() -> [String] {
        var candidates: [String] = []
        var seen: Set<String> = []
        for iface in enumerateIPv6Interfaces() {
            guard candidates.count < maxPublicV6 else { break }
            guard isPublicIPv6Candidate(iface.address) else { continue }
            guard seen.insert(iface.address).inserted else { continue }
            candidates.append(iface.address)
        }
        return candidates
    }

    /// A bare IP literal formatted for a URL authority: IPv6 gets brackets,
    /// everything else (IPv4 or a hostname) is returned as-is.
    static func urlHost(_ ip: String) -> String {
        let value = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard parseIPv6(value) != nil, !value.hasPrefix("[") else { return value }
        return "[\(value)]"
    }

    static func normalizeMappedIPv4(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("["), value.hasSuffix("]") {
            value = String(value.dropFirst().dropLast())
        }
        if value.lowercased().hasPrefix("::ffff:") {
            let tail = String(value.dropFirst(7))
            let parts = tail.split(separator: ".")
            if parts.count == 4, parts.allSatisfy({ Int($0).map({ (0...255).contains($0) }) ?? false }) {
                return tail
            }
        }
        return value
    }

    static func resolveHostIP(
        hostHeader: String?,
        clientIP: String?,
        active: [DirectNetworkInterface],
        linkLocal: [DirectNetworkInterface]
    ) -> String? {
        guard !active.isEmpty || !linkLocal.isEmpty else { return nil }
        if let rawHost = hostHeader {
            let host = normalizeMappedIPv4(stripPort(rawHost))
            if let matched = active.first(where: { $0.address == host }) {
                return matched.address
            }
            if isLinkLocalIPv4(host),
               let matched = linkLocal.first(where: { $0.address == host }) {
                return matched.address
            }
        }
        if let rawClientIP = clientIP {
            let clientIP = normalizeMappedIPv4(rawClientIP)
            let clientParts = clientIP.split(separator: ".")
            if clientParts.count == 4,
               let a = Int(clientParts[0]), let b = Int(clientParts[1]),
               let c = Int(clientParts[2]), let d = Int(clientParts[3]),
               (0...255).contains(a), (0...255).contains(b),
               (0...255).contains(c), (0...255).contains(d) {
                let pool = (a == 169 && b == 254) ? linkLocal : active
                if !pool.isEmpty {
                    let prefix24 = "\(a).\(b).\(c)."
                    if let matched = pool.first(where: { $0.address.hasPrefix(prefix24) }) {
                        return matched.address
                    }
                    let prefix16 = "\(a).\(b)."
                    if let matched = pool.first(where: { $0.address.hasPrefix(prefix16) }) {
                        return matched.address
                    }
                }
            }
        }
        return active.first?.address
    }

    private static func enumerateInterfaces(
        collectLinkLocal: Bool
    ) -> (active: [DirectNetworkInterface], linkLocal: [DirectNetworkInterface]) {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return ([], []) }
        defer { freeifaddrs(first) }

        var seen: [String] = []
        var activeResults: [DirectNetworkInterface] = []
        var linkLocalResults: [DirectNetworkInterface] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  (flags & IFF_RUNNING) != 0,
                  (flags & IFF_LOOPBACK) == 0,
                  let addr = current.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET) else { continue }

            var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len),
                              &hostBuffer, socklen_t(hostBuffer.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: hostBuffer)
            let isLinkLocal = isLinkLocalIPv4(ip)
            if !isLinkLocal && isExcludedIPv4(ip) { continue }
            if isLinkLocal && !collectLinkLocal { continue }
            guard !seen.contains(ip) else { continue }
            seen.append(ip)

            let name = String(cString: current.pointee.ifa_name)
            let kind = classify(ip: ip, interfaceName: name)
            let item = DirectNetworkInterface(name: name, address: ip, label: "\(kind) · \(ip)")
            if isLinkLocal {
                linkLocalResults.append(item)
            } else {
                activeResults.append(item)
            }
        }

        let sortedActive = activeResults.insertionSorted { lhs, rhs in
            let lRank = sortRank(lhs)
            let rRank = sortRank(rhs)
            if lRank != rRank { return lRank < rRank }
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            return lhs.address < rhs.address
        }
        let sortedLinkLocal = linkLocalResults.insertionSorted { lhs, rhs in
            let lEn = lhs.name.hasPrefix("en") ? 0 : 1
            let rEn = rhs.name.hasPrefix("en") ? 0 : 1
            if lEn != rEn { return lEn < rEn }
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            return lhs.address < rhs.address
        }
        return (sortedActive, sortedLinkLocal)
    }

    static func shareURL(ip: String, port: UInt16, token: String) -> String {
        if DirectNetworkConfig.isShortToken(token) {
            return "http://\(urlHost(ip)):\(port)/t/\(token)"
        }
        return "http://\(urlHost(ip)):\(port)/?token=\(token)"
    }

    static func qrURL(ip: String, port: UInt16, token: String) -> String {
        if DirectNetworkConfig.isShortToken(token) {
            return "HTTP://\(urlHost(ip)):\(port)/T/\(token)"
        }
        return shareURL(ip: ip, port: port, token: token)
    }

    static func baseURL(ip: String, port: UInt16) -> String {
        "http://\(urlHost(ip)):\(port)"
    }

    // ---- IPv6 public candidates ---------------------------------------------------

    private static let maxPublicV6 = 4

    /// IPv6 addresses of UP/RUNNING non-loopback interfaces, physical
    /// (built-in) adapters first, then by interface name and address.
    /// Link-local entries carry a zone suffix ("%en0") on macOS; they are
    /// kept as-is here and never pass the GUA filter (which rejects zoned
    /// literals), so only zone-free GUAs survive.
    private static func enumerateIPv6Interfaces() -> [DirectNetworkInterface] {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return [] }
        defer { freeifaddrs(first) }

        var results: [DirectNetworkInterface] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  (flags & IFF_RUNNING) != 0,
                  (flags & IFF_LOOPBACK) == 0,
                  let addr = current.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET6) else { continue }

            var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len),
                              &hostBuffer, socklen_t(hostBuffer.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: hostBuffer)

            let name = String(cString: current.pointee.ifa_name)
            results.append(DirectNetworkInterface(
                name: name,
                address: ip,
                label: "\(name) · \(ip)"
            ))
        }

        return results.insertionSorted { lhs, rhs in
            let lRank = ipv6SortRank(lhs.name)
            let rRank = ipv6SortRank(rhs.name)
            if lRank != rRank { return lRank < rRank }
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            return compareIPv6Literal(lhs.address, rhs.address) == .orderedAscending
        }
    }

    /// Non-virtual first (en0 and friends, bridge members), virtual
    /// adapters (utun/awdl/llw/bridge/VM/containers) last: their addresses
    /// are real but less trustworthy as public candidates.
    private static func ipv6SortRank(_ name: String) -> Int {
        if name.hasPrefix("en") { return 0 }
        if name.hasPrefix("bridge") { return 0 }
        if name.hasPrefix("utun") { return 1 }
        if name.hasPrefix("awdl") || name.hasPrefix("llw") { return 1 }
        return 1
    }

    /// Pure address classification for a textual IPv6 address: true only
    /// for a global unicast address (2000::/3) the internet routes and we
    /// are willing to publish — not ULA, not link-local, not an
    /// IPv4-mapped/compatible form, not Teredo/6to4/documentation.
    /// Zoned literals ("fe80::1%en0") are rejected.
    static func isPublicIPv6Candidate(_ raw: String) -> Bool {
        guard let words = parseIPv6(raw) else { return false }
        return isPublicIPv6Words(words)
    }

    private static func isPublicIPv6Words(_ words: [UInt16]) -> Bool {
        guard words.count == 8 else { return false }
        // Global unicast space is 2000::/3: the first three bits are 001.
        // This alone excludes unspecified, loopback, ULA (fc00::/7),
        // link-local (fe80::/10), multicast (ff00::/8), IPv4-mapped and
        // IPv4-compatible (::/96 and ::ffff:0:0/96).
        let high = words[0]
        guard high & 0xE000 == 0x2000 else { return false }
        // 2001::/32 Teredo, 2001:db8::/32 documentation, 2002::/16 6to4.
        if high == 0x2001 {
            let second = words[1]
            if second == 0x0000 { return false }   // Teredo
            if second == 0x0DB8 { return false }   // documentation
        } else if high == 0x2002 {
            return false                            // 6to4
        }
        return true
    }

    /// Parses a textual IPv6 literal into eight 16-bit groups, or nil.
    /// Accepts "::" compression and embedded IPv4 tails; rejects zone
    /// indices ("%en0"), brackets, ports, empty pieces and overflow.
    static func parseIPv6(_ raw: String) -> [UInt16]? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty,
              !text.contains("%"),
              !text.contains("["),
              !text.contains("]") else { return nil }

        let halves = text.components(separatedBy: "::")
        guard halves.count <= 2 else { return nil }
        let headText = halves[0]
        let tailText = halves.count == 2 ? halves[1] : ""

        guard let head = parseIPv6Groups(headText),
              let tail = parseIPv6Groups(tailText) else { return nil }

        let missing = 8 - head.count - tail.count
        if halves.count == 2 {
            guard missing >= 1 else { return nil }
        } else {
            guard headText.isEmpty || missing == 0 else { return nil }
        }
        var words = head
        words.append(contentsOf: [UInt16](repeating: 0, count: missing))
        words.append(contentsOf: tail)
        guard words.count == 8 else { return nil }
        return words
    }

    /// The colon-separated groups of one "::" half ("" means none).
    /// A trailing embedded IPv4 dotted quad counts as two groups.
    private static func parseIPv6Groups(_ text: String) -> [UInt16]? {
        guard !text.isEmpty else { return [] }
        let pieces = text.components(separatedBy: ":")
        var groups: [UInt16] = []
        for (index, piece) in pieces.enumerated() {
            let isLast = index == pieces.count - 1
            if piece.contains(".") {
                guard isLast, let pair = parseIPv6EmbeddedIPv4(piece) else { return nil }
                groups.append(pair.0)
                groups.append(pair.1)
            } else {
                guard let value = parseIPv6HexGroup(piece) else { return nil }
                groups.append(value)
            }
        }
        return groups
    }

    private static func parseIPv6HexGroup(_ piece: String) -> UInt16? {
        let chars = Array(piece)
        guard (1...4).contains(chars.count) else { return nil }
        var value: UInt32 = 0
        for ch in chars {
            guard let digit = hexDigit(ch) else { return nil }
            value = value << 4 | UInt32(digit)
        }
        return UInt16(value)
    }

    /// An embedded IPv4 dotted quad as two 16-bit groups.
    private static func parseIPv6EmbeddedIPv4(_ text: String) -> (UInt16, UInt16)? {
        let parts = text.components(separatedBy: ".")
        guard parts.count == 4 else { return nil }
        var octets = [UInt16]()
        for part in parts {
            let chars = Array(part)
            guard (1...3).contains(chars.count),
                  chars.allSatisfy({ $0.isNumber && $0.isASCII }) else { return nil }
            guard let value = UInt16(part), value <= 255 else { return nil }
            octets.append(value)
        }
        return (octets[0] << 8 | octets[1], octets[2] << 8 | octets[3])
    }

    private static func hexDigit(_ ch: Character) -> Int? {
        switch ch {
        case "0"..."9": return ch.wholeNumberValue
        case "a"..."f": return ch.asciiValue.map { Int($0 - 97 + 10) }
        case "A"..."F": return ch.asciiValue.map { Int($0 - 65 + 10) }
        default: return nil
        }
    }

    /// Compares two textual IPv6 literals by their 16-bit groups
    /// (lexicographic on the parsed words), so IPv6 candidates sort
    /// numerically, not alphabetically. Falls back to a plain string
    /// compare when either side fails to parse.
    private static func compareIPv6Literal(_ a: String, _ b: String) -> ComparisonResult {
        guard let lhs = parseIPv6(a), let rhs = parseIPv6(b) else {
            return a.compare(b)
        }
        for i in 0..<8 {
            if lhs[i] != rhs[i] {
                return lhs[i] < rhs[i] ? .orderedAscending : .orderedDescending
            }
        }
        return .orderedSame
    }

    static func isLinkLocalIPv4(_ ip: String) -> Bool {
        ip.hasPrefix("169.254.")
    }

    static func isExcludedIPv4(_ ip: String) -> Bool {
        ip.hasPrefix("127.") ||
        isLinkLocalIPv4(ip) ||
        ip.hasPrefix("198.18.") ||
        ip.hasPrefix("198.19.")
    }

    static func stripPort(_ authority: String) -> String {
        if authority.hasPrefix("[") {
            if let end = authority.firstIndex(of: "]") {
                return String(authority[authority.index(after: authority.startIndex)..<end])
            }
            return authority
        }
        if let colon = authority.lastIndex(of: ":") {
            return String(authority[..<colon])
        }
        return authority
    }

    private static func classify(ip: String, interfaceName: String) -> String {
        let parts = ip.split(separator: ".").compactMap { Int($0) }
        if parts.count == 4 {
            if parts[0] == 100 && (64...127).contains(parts[1]) {
                return "VPN"
            }
            if interfaceName.hasPrefix("utun") || interfaceName.hasPrefix("wg") || interfaceName.hasPrefix("zt") {
                return "VPN"
            }
            if parts[0] == 192 && parts[1] == 168 {
                return "LAN"
            }
            if parts[0] == 10 || (parts[0] == 172 && (16...31).contains(parts[1])) {
                return interfaceName.hasPrefix("en") ? "LAN" : "Private"
            }
        }
        return interfaceName
    }

    private static func sortRank(_ item: DirectNetworkInterface) -> Int {
        if item.label.hasPrefix("LAN") && item.name.hasPrefix("en") { return 0 }
        if item.label.hasPrefix("LAN") { return 1 }
        if item.label.hasPrefix("VPN") { return 2 }
        if item.label.hasPrefix("Private") { return 3 }
        return 4
    }
}

enum JSONObject {
    static func decode(_ data: Data) throws -> [String: Any] {
        guard let obj = try? JSONSerialization.jsonObject(with: data),
              let dict = obj as? [String: Any] else {
            throw PlatformError("Invalid JSON object.", status: 400)
        }
        return dict
    }

    static func bool(_ dict: [String: Any], _ key: String) -> Bool? {
        guard let num = dict[key] as? NSNumber, CFGetTypeID(num) == CFBooleanGetTypeID() else { return nil }
        return num.boolValue
    }

    static func int(_ dict: [String: Any], _ key: String) -> Int? {
        guard let num = dict[key] as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() else { return nil }
        return Int(exactly: num)
    }

    static func double(_ dict: [String: Any], _ key: String) -> Double? {
        guard let num = dict[key] as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() else { return nil }
        return num.doubleValue
    }

    static func optBool(_ dict: [String: Any], _ key: String) throws -> Bool? {
        guard let raw = dict[key], !(raw is NSNull) else { return nil }
        guard let v = bool(dict, key) else { throw PlatformError("Invalid \(key).", status: 400) }
        return v
    }

    static func optInt(_ dict: [String: Any], _ key: String) throws -> Int? {
        guard let raw = dict[key], !(raw is NSNull) else { return nil }
        guard let v = int(dict, key) else { throw PlatformError("Invalid \(key).", status: 400) }
        return v
    }

    static func optDouble(_ dict: [String: Any], _ key: String) throws -> Double? {
        guard let raw = dict[key], !(raw is NSNull) else { return nil }
        guard let v = double(dict, key), v.isFinite else { throw PlatformError("Invalid \(key).", status: 400) }
        return v
    }

    static func optString(_ dict: [String: Any], _ key: String) throws -> String? {
        guard let raw = dict[key], !(raw is NSNull) else { return nil }
        guard let v = raw as? String else { throw PlatformError("Invalid \(key).", status: 400) }
        return v
    }
}

private func writeAtomicPrivateFile(_ data: Data, to url: URL) throws {
    let dir = url.deletingLastPathComponent()
    let tmpPath = dir.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp").path
    let fd = Darwin.open(tmpPath, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard fd >= 0 else {
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
    var closed = false
    defer {
        if !closed { _ = Darwin.close(fd) }
    }
    guard Darwin.fchmod(fd, 0o600) == 0 else {
        let err = errno
        _ = Darwin.close(fd)
        closed = true
        _ = Darwin.unlink(tmpPath)
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
    }
    let writeErr: Int32 = data.withUnsafeBytes { rawBuf in
        guard let base = rawBuf.baseAddress else { return 0 }
        var written = 0
        while written < rawBuf.count {
            let n = Darwin.write(fd, base.advanced(by: written), rawBuf.count - written)
            if n < 0 {
                if errno == EINTR { continue }
                return errno
            }
            written += n
        }
        return 0
    }
    if writeErr != 0 || Darwin.fsync(fd) != 0 {
        let err = writeErr != 0 ? writeErr : errno
        _ = Darwin.close(fd)
        closed = true
        _ = Darwin.unlink(tmpPath)
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
    }
    let closeRc = Darwin.close(fd)
    closed = true
    if closeRc != 0 {
        let err = errno
        _ = Darwin.unlink(tmpPath)
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
    }
    if Darwin.rename(tmpPath, url.path) != 0 {
        let err = errno
        _ = Darwin.unlink(tmpPath)
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
    }
}

@_silgen_name("flock")
private func posixFlock(_ fd: Int32, _ op: Int32) -> Int32

private func acquirePrivateFileLock(for url: URL, createDir: Bool) throws -> Int32 {
    let dir = url.deletingLastPathComponent()
    if createDir {
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }
    let uid = geteuid()
    var dst = stat()
    guard Darwin.lstat(dir.path, &dst) == 0,
          (dst.st_mode & S_IFMT) == S_IFDIR else {
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENOTDIR))
    }
    if dst.st_uid == uid {
        if createDir,
           dir.standardizedFileURL != FileManager.default.temporaryDirectory.standardizedFileURL,
           (dst.st_mode & 0o777) != 0o700 {
            guard Darwin.chmod(dir.path, 0o700) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
        }
    } else if !(dst.st_uid == 0 && (dst.st_mode & S_ISVTX) != 0) {
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
    }

    let lockPath = url.path + ".lock"
    let fd = Darwin.open(lockPath, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard fd >= 0 else {
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
    var lst = stat()
    guard Darwin.fstat(fd, &lst) == 0,
          (lst.st_mode & S_IFMT) == S_IFREG,
          lst.st_uid == uid else {
        _ = Darwin.close(fd)
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
    }
    _ = Darwin.fchmod(fd, 0o600)
    while posixFlock(fd, LOCK_EX) != 0 {
        if errno == EINTR { continue }
        let err = errno
        _ = Darwin.close(fd)
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
    }
    return fd
}

private func releasePrivateFileLock(_ fd: Int32) {
    _ = posixFlock(fd, LOCK_UN)
    _ = Darwin.close(fd)
}

enum SettingsStore {
    private static let lock = NSLock()
    private static var cachedDeviceIDs: [String: String] = [:]

    static var localDeviceID: String? {
        loadOrCreateDeviceID()
    }

    static var defaultURL: URL {
        if let override = ProcessInfo.processInfo.environment["TAILREMOTE_SETTINGS_PATH"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appending(path: "TailRemote/settings.json")
    }

    static func isValidDeviceID(_ raw: String?) -> Bool {
        guard let raw else { return false }
        let bytes = Array(raw.utf8)
        guard bytes.count >= 16 && bytes.count < 64 else { return false }
        for b in bytes {
            let ok = (b >= 0x30 && b <= 0x39)
                || (b >= 0x41 && b <= 0x5A)
                || (b >= 0x61 && b <= 0x7A)
                || b == 0x2D
            if !ok { return false }
        }
        return true
    }

    static func loadOrCreateDeviceID(from url: URL = defaultURL) -> String? {
        let cacheKey = url.standardizedFileURL.path
        lock.lock()
        if let cached = cachedDeviceIDs[cacheKey], Darwin.access(cacheKey, F_OK) == 0 {
            lock.unlock()
            return cached
        }
        lock.unlock()

        if let existing = readDictionary(from: url)["deviceId"] as? String,
           isValidDeviceID(existing) {
            lock.lock()
            cachedDeviceIDs[cacheKey] = existing
            lock.unlock()
            return existing
        }

        let created = UUID().uuidString.lowercased()
        var resolved: String?
        do {
            try update(at: url) { root in
                if let existing = root["deviceId"] as? String, isValidDeviceID(existing) {
                    resolved = existing
                } else {
                    root["deviceId"] = created
                    resolved = created
                }
            }
        } catch {
            return nil
        }
        guard let finalID = resolved, isValidDeviceID(finalID) else { return nil }
        lock.lock()
        cachedDeviceIDs[cacheKey] = finalID
        lock.unlock()
        return finalID
    }

    static func loadDirectNetwork(
        from url: URL = defaultURL,
        tailscaleInstalled: () -> Bool = { TSAccess.isInstalled() }
    ) -> DirectNetworkConfig {
        let root = readDictionary(from: url)
        if let sub = root["directNetwork"] as? [String: Any] {
            if var decoded = DirectNetworkConfig(dictionary: sub) {
                if decoded.port == 0 { decoded.port = DirectNetworkConfig.defaultPort }
                return decoded
            }
            if let enabled = JSONObject.bool(sub, "enabled") {
                let port = JSONObject.int(sub, "port").flatMap { (1...65535).contains($0) ? UInt16($0) : nil }
                    ?? DirectNetworkConfig.defaultPort
                let token = (sub["token"] as? String) ?? ""
                return DirectNetworkConfig(enabled: enabled, port: port, token: token)
            }
        }
        return DirectNetworkConfig(enabled: !tailscaleInstalled())
    }

    static func saveDirectNetwork(_ config: DirectNetworkConfig, to url: URL = defaultURL) throws {
        try update(at: url) { root in
            root["directNetwork"] = config.dictionary
        }
    }

    static func loadSkippedUpdateVersion(from url: URL = defaultURL) -> String? {
        readDictionary(from: url)["skippedUpdateVersion"] as? String
    }

    static func saveSkippedUpdateVersion(_ version: String?, to url: URL = defaultURL) {
        try? update(at: url) { root in
            if let version, !version.isEmpty {
                root["skippedUpdateVersion"] = version
            } else {
                root.removeValue(forKey: "skippedUpdateVersion")
            }
        }
    }

    static func update(at url: URL = defaultURL, _ mutate: (inout [String: Any]) -> Void) throws {
        lock.lock()
        defer { lock.unlock() }
        let lockFD = try acquirePrivateFileLock(for: url, createDir: true)
        defer { releasePrivateFileLock(lockFD) }
        var root = readDictionaryUnlocked(from: url)
        mutate(&root)
        try writeDictionaryUnlocked(root, to: url)
    }

    static func readDictionary(from url: URL = defaultURL) -> [String: Any] {
        lock.lock()
        defer { lock.unlock() }
        return readDictionaryUnlocked(from: url)
    }

    static func writeDictionary(_ dict: [String: Any], to url: URL = defaultURL) throws {
        lock.lock()
        defer { lock.unlock() }
        let lockFD = try acquirePrivateFileLock(for: url, createDir: true)
        defer { releasePrivateFileLock(lockFD) }
        try writeDictionaryUnlocked(dict, to: url)
    }

    private static func repairPrivatePermissions(for url: URL) {
        let uid = geteuid()
        let dir = url.deletingLastPathComponent()
        if dir.standardizedFileURL != FileManager.default.temporaryDirectory.standardizedFileURL {
            var dst = stat()
            if Darwin.lstat(dir.path, &dst) == 0,
               (dst.st_mode & S_IFMT) == S_IFDIR,
               dst.st_uid == uid,
               (dst.st_mode & 0o777) != 0o700 {
                _ = Darwin.chmod(dir.path, 0o700)
            }
        }
        var fst = stat()
        if Darwin.lstat(url.path, &fst) == 0,
           (fst.st_mode & S_IFMT) == S_IFREG,
           fst.st_uid == uid,
           (fst.st_mode & 0o777) != 0o600 {
            _ = Darwin.chmod(url.path, 0o600)
        }
    }

    private static func readDictionaryUnlocked(from url: URL) -> [String: Any] {
        repairPrivatePermissions(for: url)
        guard let data = try? Data(contentsOf: url),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return dict
    }

    private static func writeDictionaryUnlocked(_ dict: [String: Any], to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        repairPrivatePermissions(for: url)
        let data = try JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys])
        try writeAtomicPrivateFile(data, to: url)
    }
}

enum LocalKeyStore {
    static let headerName = "X-TailRemote-Local"
    static let keyByteCount = 32
    static let keyHexLength = keyByteCount * 2

    static var defaultURL: URL {
        SettingsStore.defaultURL
            .deletingLastPathComponent()
            .appendingPathComponent("local.key")
    }

    static func generateKey() -> String {
        var bytes = [UInt8](repeating: 0, count: keyByteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else { return "" }
        let hex: [UInt8] = Array("0123456789abcdef".utf8)
        var chars = [UInt8]()
        chars.reserveCapacity(keyHexLength)
        for b in bytes {
            chars.append(hex[Int(b >> 4)])
            chars.append(hex[Int(b & 0x0F)])
        }
        return String(decoding: chars, as: UTF8.self)
    }

    static func isValidKey(_ key: String) -> Bool {
        let bytes = Array(key.utf8)
        guard bytes.count == keyHexLength else { return false }
        for b in bytes {
            let isDigit = b >= 0x30 && b <= 0x39
            let isLowerHex = b >= 0x61 && b <= 0x66
            if !isDigit && !isLowerHex { return false }
        }
        return true
    }

    private static func acquireLock(for url: URL, createDir: Bool) throws -> Int32 {
        try acquirePrivateFileLock(for: url, createDir: createDir)
    }

    private static func releaseLock(_ fd: Int32) {
        releasePrivateFileLock(fd)
    }

    static func write(_ key: String, to url: URL = defaultURL) throws {
        guard isValidKey(key) else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(EINVAL))
        }
        let lockFD = try acquireLock(for: url, createDir: true)
        defer { releaseLock(lockFD) }
        try writeAtomicPrivateFile(Data((key + "\n").utf8), to: url)
    }

    static func read(from url: URL = defaultURL) -> String? {
        let uid = geteuid()
        let dir = url.deletingLastPathComponent()
        var dst = stat()
        guard Darwin.lstat(dir.path, &dst) == 0,
              (dst.st_mode & S_IFMT) == S_IFDIR,
              dst.st_uid == uid || (dst.st_uid == 0 && (dst.st_mode & S_ISVTX) != 0) else {
            return nil
        }
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { _ = Darwin.close(fd) }
        var fst = stat()
        guard Darwin.fstat(fd, &fst) == 0,
              (fst.st_mode & S_IFMT) == S_IFREG,
              fst.st_uid == uid,
              (fst.st_mode & 0o077) == 0,
              fst.st_size > 0,
              fst.st_size <= 256 else {
            return nil
        }
        var buf = [UInt8](repeating: 0, count: Int(fst.st_size))
        var total = 0
        while total < buf.count {
            let n = buf.withUnsafeMutableBytes { raw in
                Darwin.read(fd, raw.baseAddress!.advanced(by: total), raw.count - total)
            }
            if n < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if n == 0 { break }
            total += n
        }
        let trimmed = String(decoding: buf.prefix(total), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return isValidKey(trimmed) ? trimmed : nil
    }

    static func remove(at url: URL = defaultURL, matching expectedKey: String? = nil) {
        guard let lockFD = try? acquireLock(for: url, createDir: false) else { return }
        defer { releaseLock(lockFD) }
        if let expectedKey {
            guard let current = read(from: url),
                  DirectNetworkConfig.constantTimeEqual(current, expectedKey) else {
                return
            }
        }
        _ = Darwin.unlink(url.path)
    }
}
