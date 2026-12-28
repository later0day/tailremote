import CryptoKit
import Foundation

/// Connection configuration for the Cloudflare Direct relay.
/// `hostSecret` is held in a separate 0600 key file (CloudflareKeyStore),
/// never persisted to settings.json, never logged or printed.
struct CloudflareRelayConfig: Equatable, Sendable {
    var enabled: Bool
    var workerURL: String

    static let disabled = CloudflareRelayConfig(enabled: false, workerURL: "")

    /// Storage key under the shared settings dictionary.
    static let settingsKey = "cloudflareRelay"

    var dictionary: [String: Any] {
        ["enabled": enabled, "workerURL": workerURL]
    }

    init(enabled: Bool, workerURL: String) {
        self.enabled = enabled
        self.workerURL = workerURL
    }

    init?(dictionary: [String: Any]) {
        guard let enabled = JSONObject.bool(dictionary, "enabled"),
              let rawURL = dictionary["workerURL"] as? String else { return nil }
        self.enabled = enabled
        self.workerURL = rawURL
    }

    static func load(from url: URL = SettingsStore.defaultURL) -> CloudflareRelayConfig {
        // SettingsStore (DirectNetwork.swift) belongs to boundary C, so the
        // cloudflare relay subtree is loaded through its public dictionary
        // primitives rather than adding a SettingsStore method.
        guard let sub = SettingsStore.readDictionary(from: url)[settingsKey] as? [String: Any],
              let config = CloudflareRelayConfig(dictionary: sub) else {
            return .disabled
        }
        return config
    }

    static func save(_ config: CloudflareRelayConfig, to url: URL = SettingsStore.defaultURL) throws {
        try SettingsStore.update(at: url) { root in
            root[settingsKey] = config.dictionary
        }
    }

    /// Normalizes the admin-provided worker address (https://… or wss://…,
    /// at the origin root) to the WSS endpoint URL used by the Mac.
    /// Production requires wss/https; plain ws/http is allowed only for
    /// localhost development. Returns nil when the address is unusable.
    func websocketURL() -> URL? {
        let trimmed = workerURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.allSatisfy({ $0 > 0x20 && $0 != 0x7f }) else { return nil }
        guard let base = URL(string: trimmed), let scheme = base.scheme?.lowercased(),
              base.user == nil, base.password == nil, base.query == nil, base.fragment == nil,
              base.path.isEmpty || base.path == "/" else { return nil }
        if let port = base.port, !(1...65535).contains(port) { return nil }
        guard ["https", "wss", "http", "ws"].contains(scheme), let host = base.host, !host.isEmpty else { return nil }
        let secure: Bool
        switch scheme {
        case "https", "wss": secure = true
        default:
            // Plain-text transport only for loopback development.
            guard Self.isLoopbackHost(host) else { return nil }
            secure = false
        }
        var components = URLComponents()
        components.scheme = secure ? "wss" : "ws"
        // Darwin URL.host returns an unbracketed IPv6 literal, whereas
        // URLComponents needs brackets to construct a valid authority.
        components.host = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        if let port = base.port { components.port = port }
        components.path = "/api/relay/host"
        return components.url
    }

    static func isLoopbackHost(_ host: String) -> Bool {
        ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host.lowercased())
    }
}

/// 0600 private key file for the Cloudflare host secret, mirroring
/// LocalKeyStore's storage discipline (atomic write, owner-only perms,
/// no-follow on read, no logging). Secret material never enters
/// settings.json, URLs, or console output.
/// Loader bridging the cloudflare relay subtree from the shared settings
/// dictionary. SettingsStore (DirectNetwork.swift) belongs to boundary C,
/// so no SettingsStore method is added; its public dictionary primitives
/// are used instead.
extension SettingsStore {
    static func loadCloudflareRelay(from url: URL = SettingsStore.defaultURL) -> CloudflareRelayConfig {
        guard let sub = SettingsStore.readDictionary(from: url)[CloudflareRelayConfig.settingsKey] as? [String: Any],
              let config = CloudflareRelayConfig(dictionary: sub) else {
            return .disabled
        }
        return config
    }
}

enum CloudflareKeyStore {
    static let secretHexLength = 64

    static var defaultURL: URL {
        SettingsStore.defaultURL
            .deletingLastPathComponent()
            .appendingPathComponent("cloudflare.key")
    }

    static func isValidSecret(_ secret: String) -> Bool {
        let bytes = Array(secret.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        guard bytes.count == secretHexLength else { return false }
        return bytes.allSatisfy { b in
            (b >= 0x30 && b <= 0x39) || (b >= 0x61 && b <= 0x66)
        }
    }

    /// Reads a secret from the key file; returns nil when missing or invalid.
    /// Never logs or echoes the value.
    static func readSecret(from url: URL = defaultURL) -> String? {
        let uid = geteuid()
        var st = stat()
        guard Darwin.lstat(url.path, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_uid == uid,
              (st.st_mode & 0o077) == 0,
              st.st_size > 0, st.st_size <= 256 else { return nil }
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        guard Darwin.fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG,
              st.st_uid == uid, (st.st_mode & 0o077) == 0,
              st.st_size > 0, st.st_size <= 256 else { return nil }
        var buf = [UInt8](repeating: 0, count: Int(st.st_size))
        var total = 0
        while total < buf.count {
            let remaining = buf.count - total
            let n = buf.withUnsafeMutableBytes { raw in
                Darwin.read(fd, raw.baseAddress!.advanced(by: total), remaining)
            }
            if n < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if n == 0 { break }
            total += Int(n)
        }
        let trimmed = String(decoding: buf.prefix(total), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return isValidSecret(trimmed) ? trimmed : nil
    }

    static func writeSecret(_ secret: String, to url: URL = defaultURL) throws {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidSecret(trimmed) else {
            throw PlatformError("The host secret must be 32 bytes of lowercase hex (64 characters).", status: 400)
        }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try writeCloudflarePrivateFile(Data((trimmed + "\n").utf8), to: url)
    }

    static func removeSecret(at url: URL = defaultURL) {
        try? FileManager.default.removeItem(at: url)
    }
}

/// Atomic 0600 owner-only file write used by CloudflareKeyStore.
/// (Self-contained: DirectNetwork.swift's equivalent helpers are private,
/// and that file belongs to boundary C.)
func writeCloudflarePrivateFile(_ data: Data, to url: URL) throws {
    let dir = url.deletingLastPathComponent()
    let tmpPath = dir.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp").path
    let fd = Darwin.open(tmpPath, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard fd >= 0 else {
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
    var closed = false
    defer {
        if !closed { Darwin.close(fd) }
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
    let rc = Darwin.close(fd)
    closed = true
    if rc != 0 {
        _ = Darwin.unlink(tmpPath)
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
    if Darwin.rename(tmpPath, url.path) != 0 {
        _ = Darwin.unlink(tmpPath)
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
}
