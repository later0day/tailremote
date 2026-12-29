import Foundation
import MachO

/// This source tree is newer than the fork's historical 2.5.2 binaries, even
/// when a local build still carries the upstream development version 2.0.0.
enum ForkUpdatePolicy {
    static let repository = "later0day/tailremote"
    static let channel = "fork"
    static let minimumVersion = "2.5.3"
    static let sourceDescription = "Source: later0day/tailremote · fork channel (requires 2.5.3+)"
    static let releaseBase = "https://github.com/later0day/tailremote/releases"
    static let manifestURL = URL(string: releaseBase + "/latest/download/latest.json")!

    static func supports(_ version: String) -> Bool {
        guard version.range(of: #"^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$"#, options: .regularExpression) != nil,
              let parts = SemVer.parseStrict(version), parts.allSatisfy({ $0 <= Int(Int32.max) }) else { return false }
        return version == minimumVersion || SemVer.isNewer(version, than: minimumVersion)
    }

    static func releaseURL(version: String) -> URL? {
        guard supports(version) else { return nil }
        return URL(string: releaseBase + "/tag/v" + version)
    }

    static func validSHA256(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }
    }

    static func assetURL(_ url: URL, version: String, names: [String]) -> Bool {
        supports(version) && names.contains { name in
            url.absoluteString == releaseBase + "/download/v" + version + "/" + name
        }
    }

    static func assetNames(platform: String, version: String) -> [String] {
        switch platform {
        case "macos", "macos-arm64", "macos-x86_64":
            let arches = platform == "macos" ? ["arm64", "x86_64"] : [String(platform.dropFirst(6))]
            return arches.flatMap { ["TailRemote-\(version)-\($0).zip", "TailRemote-\(version)-\($0).tar.xz", "TailRemote-\(version)-\($0)-bcj.tar.xz"] }
        case "windows-x64": return ["TailRemote-\(version)-windows-x64.zip"]
        case "windows-x64-setup": return ["TailRemote-\(version)-windows-x64-setup.exe"]
        case "linux-arch-x86_64": return ["tailremote-\(version)-1-x86_64.pkg.tar.zst"]
        case "linux-deb-amd64": return ["tailremote_\(version)_amd64.deb"]
        case "linux-deb-arm64": return ["tailremote_\(version)_arm64.deb"]
        default: return []
        }
    }

    static var currentMacPlatform: String {
        #if arch(arm64)
        return "macos-arm64"
        #else
        return "macos-x86_64"
        #endif
    }

    static func validatesRelease(_ release: UpdateRelease) -> Bool {
        let names = assetNames(platform: currentMacPlatform, version: release.version)
        return supports(release.version) && validSHA256(release.sha256) &&
            !release.urls.isEmpty && release.urls.count <= 4 &&
            release.urls.allSatisfy { assetURL($0, version: release.version, names: names) }
    }

    static func validates(_ asset: UpdateManifest.PlatformAsset, platform: String, version: String) -> Bool {
        let names = assetNames(platform: platform, version: version)
        guard asset.version == nil || asset.version == version,
              validSHA256(asset.sha256), !asset.resolvedURLs.isEmpty,
              asset.resolvedURLs.count == asset.rawURLs.count, asset.rawURLs.count <= 4,
              asset.resolvedURLs.allSatisfy({ assetURL($0, version: version, names: names) }) else { return false }
        for (raw, urls, hash) in [(asset.rawXzURLs, asset.resolvedXzURLs, asset.xzSha256), (asset.rawXzArm64URLs, asset.resolvedXzArm64URLs, asset.xzArm64Sha256)] {
            if raw.isEmpty && hash == nil { continue }
            guard !urls.isEmpty, urls.count == raw.count, raw.count <= 4, let hash, validSHA256(hash),
                  urls.allSatisfy({ assetURL($0, version: version, names: names.filter { $0.hasSuffix(".tar.xz") }) }) else { return false }
        }
        return true
    }

    static func manifestURLAllowed(_ url: URL) -> Bool {
        if url == manifestURL { return true }
        let prefix = releaseBase + "/download/v"
        guard url.absoluteString.hasPrefix(prefix), url.absoluteString.hasSuffix("/latest.json") else { return false }
        let version = String(url.absoluteString.dropFirst(prefix.count).dropLast("/latest.json".count))
        // Reading a historical manifest is safe; its release eligibility is
        // checked separately. No cross-repository or arbitrary URL override.
        return version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil
    }

    static func redirectAllowed(_ url: URL, hop: Int) -> Bool {
        guard hop <= 4, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.user == nil, parts.password == nil,
              parts.port == nil || parts.port == 443, parts.fragment == nil else { return false }
        if parts.host == "github.com" {
            guard parts.query == nil, !parts.percentEncodedPath.contains("%"),
                  !parts.path.contains("..") else { return false }
            return parts.path.hasPrefix("/later0day/tailremote/releases/download/")
                || url == manifestURL
        }
        return ["release-assets.githubusercontent.com", "objects.githubusercontent.com"].contains(parts.host ?? "")
            && parts.path.hasPrefix("/github-production-release-asset/")
    }
}

struct UpdateManifest: Sendable {
    struct PlatformAsset: Sendable {
        let version: String?
        let urls: [String]?
        let url: String?
        let sha256: String
        let xzUrls: [String]?
        let xzUrl: String?
        let xzSha256: String?
        let xzArm64Urls: [String]?
        let xzArm64Url: String?
        let xzArm64Sha256: String?

        init?(dictionary dict: [String: Any]) {
            guard let sha256 = dict["sha256"] as? String else { return nil }
            let rawVersion = (dict["version"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            self.version = rawVersion?.isEmpty == false ? rawVersion : nil
            self.urls = dict["urls"] as? [String]
            self.url = dict["url"] as? String
            self.sha256 = sha256
            self.xzUrls = dict["xzUrls"] as? [String]
            self.xzUrl = (dict["xzUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawXzSha = (dict["xzSha256"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            self.xzSha256 = rawXzSha?.isEmpty == false ? rawXzSha : nil
            self.xzArm64Urls = dict["xzArm64Urls"] as? [String]
            self.xzArm64Url = (dict["xzArm64Url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawXzArm64Sha = (dict["xzArm64Sha256"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            self.xzArm64Sha256 = rawXzArm64Sha?.isEmpty == false ? rawXzArm64Sha : nil
        }

        var rawURLs: [String] { urls?.isEmpty == false ? urls! : (url.map { [$0] } ?? []) }
        var rawXzURLs: [String] { xzUrls?.isEmpty == false ? xzUrls! : (xzUrl.flatMap { $0.isEmpty ? nil : [$0] } ?? []) }
        var rawXzArm64URLs: [String] { xzArm64Urls?.isEmpty == false ? xzArm64Urls! : (xzArm64Url.flatMap { $0.isEmpty ? nil : [$0] } ?? []) }
        var resolvedURLs: [URL] { rawURLs.compactMap { URL(string: $0) } }
        var resolvedXzURLs: [URL] { rawXzURLs.compactMap { URL(string: $0) } }
        var resolvedXzArm64URLs: [URL] { rawXzArm64URLs.compactMap { URL(string: $0) } }

        func preferredDownload(supportsArm64Xz: Bool) -> (urls: [URL], sha256: String)? {
            if supportsArm64Xz, !resolvedXzArm64URLs.isEmpty, let sha = xzArm64Sha256 {
                return (resolvedXzArm64URLs, sha.lowercased())
            }
            if !resolvedXzURLs.isEmpty, let sha = xzSha256 {
                return (resolvedXzURLs, sha.lowercased())
            }
            guard !resolvedURLs.isEmpty else { return nil }
            return (resolvedURLs, sha256.lowercased())
        }
    }

    let version: String?
    let notes: String?
    let notesI18n: [String: String]?
    let platforms: [String: PlatformAsset]

    init(data: Data) throws {
        let dict = try JSONObject.decode(data)
        let rawVersion = (dict["version"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let topVersion = rawVersion?.isEmpty == false ? rawVersion : nil
        guard dict["repository"] as? String == ForkUpdatePolicy.repository,
              dict["channel"] as? String == ForkUpdatePolicy.channel,
              let version = topVersion, ForkUpdatePolicy.supports(version),
              let rawPlatforms = dict["platforms"] as? [String: Any], !rawPlatforms.isEmpty else {
            throw NSError(domain: "TailRemoteUpdater", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "No eligible fork update manifest. Expected later0day/tailremote, fork channel, version 2.5.3 or newer; historical 2.5.2 packages are blocked."
            ])
        }
        if let releaseURL = dict["releaseUrl"] {
            guard let value = releaseURL as? String,
                  value == ForkUpdatePolicy.releaseURL(version: version)?.absoluteString else {
                throw URLError(.badServerResponse)
            }
        }
        var parsedPlatforms: [String: PlatformAsset] = [:]
        for (k, v) in rawPlatforms {
            guard let obj = v as? [String: Any], let asset = PlatformAsset(dictionary: obj),
                  ForkUpdatePolicy.validates(asset, platform: k, version: version) else {
                throw NSError(domain: "TailRemoteUpdater", code: 1, userInfo: [NSLocalizedDescriptionKey: "Fork update platform has a missing SHA-256 or an unapproved repository URL."])
            }
            parsedPlatforms[k] = asset
        }
        self.version = topVersion
        self.notes = dict["notes"] as? String
        self.notesI18n = dict["notesI18n"] as? [String: String]
        self.platforms = parsedPlatforms
        guard let currentAsset = assetForCurrentMac(),
              ForkUpdatePolicy.validates(currentAsset, platform: ForkUpdatePolicy.currentMacPlatform, version: version) else {
            throw NSError(domain: "TailRemoteUpdater", code: 1, userInfo: [NSLocalizedDescriptionKey: "The fork manifest has no package for this Mac."])
        }
    }

    func localizedNotes(for langCode: String) -> String {
        if let localized = notesI18n?[langCode], !localized.isEmpty {
            return localized
        }
        return notes ?? ""
    }

    func assetForCurrentMac() -> PlatformAsset? {
        #if arch(arm64)
        return platforms["macos-arm64"] ?? platforms["macos"]
        #else
        return platforms["macos-x86_64"] ?? platforms["macos"]
        #endif
    }
}

struct UpdateRelease: Equatable, Sendable {
    let version: String
    let notes: String
    let urls: [URL]
    let sha256: String
}

enum SemVer {
    static func parseStrict(_ raw: String) -> [Int]? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("v") || cleaned.hasPrefix("V") {
            cleaned.removeFirst()
        }
        if let suffixStart = cleaned.firstIndex(where: { $0 == "-" || $0 == "+" }) {
            cleaned = String(cleaned[..<suffixStart])
        }
        guard !cleaned.isEmpty else { return nil }
        let parts = cleaned.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }
        var numbers: [Int] = []
        numbers.reserveCapacity(parts.count)
        for part in parts {
            guard !part.isEmpty,
                  part.allSatisfy({ $0 >= "0" && $0 <= "9" }),
                  let value = Int(part), value >= 0 else {
                return nil
            }
            numbers.append(value)
        }
        return numbers
    }

    static func isNewer(_ remote: String, than local: String) -> Bool {
        guard let r = parseStrict(remote), let l = parseStrict(local) else { return false }
        let count = max(r.count, l.count)
        for i in 0..<count {
            let rv = i < r.count ? r[i] : 0
            let lv = i < l.count ? l[i] : 0
            if rv != lv { return rv > lv }
        }
        return false
    }
}

struct InstalledAppBundle: Equatable, Sendable {
    static let expectedBundleIdentifier = "com.reddawn.tailremote"
    static let expectedPackageType = "APPL"

    let bundleURL: URL
    let executableURL: URL
    let executableName: String
    let version: String

    static func currentProcessExecutableURL() -> URL? {
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        guard size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(size))
        guard _NSGetExecutablePath(&buffer, &size) == 0 else { return nil }
        let path = String(cString: buffer)
        guard !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
    }

    private static func realPath(_ path: String) -> String? {
        guard let resolved = Darwin.realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private static func lstatMode(_ path: String) -> mode_t? {
        var st = stat()
        guard Darwin.lstat(path, &st) == 0 else { return nil }
        return st.st_mode & S_IFMT
    }

    static func resolve(executableURL: URL?) -> InstalledAppBundle? {
        guard let executableURL,
              let realExec = realPath(executableURL.path),
              lstatMode(realExec) == S_IFREG else {
            return nil
        }
        let realExecURL = URL(fileURLWithPath: realExec)
        let macosDir = realExecURL.deletingLastPathComponent()
        let contentsDir = macosDir.deletingLastPathComponent()
        let appURL = contentsDir.deletingLastPathComponent()
        guard macosDir.lastPathComponent == "MacOS",
              contentsDir.lastPathComponent == "Contents" else {
            return nil
        }
        return validate(appBundleURL: appURL, expectedExecutableName: realExecURL.lastPathComponent)
    }

    static func validate(appBundleURL: URL, expectedExecutableName: String? = nil) -> InstalledAppBundle? {
        let appPath = appBundleURL.path
        guard appPath.hasPrefix("/"),
              appPath != "/",
              appBundleURL.pathExtension == "app",
              appBundleURL.lastPathComponent != ".app" else {
            return nil
        }
        let contentsURL = appBundleURL.appendingPathComponent("Contents", isDirectory: true)
        let macosURL = contentsURL.appendingPathComponent("MacOS", isDirectory: true)
        let plistURL = contentsURL.appendingPathComponent("Info.plist", isDirectory: false)
        guard lstatMode(appPath) == S_IFDIR,
              lstatMode(contentsURL.path) == S_IFDIR,
              lstatMode(macosURL.path) == S_IFDIR,
              lstatMode(plistURL.path) == S_IFREG else {
            return nil
        }
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            return nil
        }
        guard (plist["CFBundleIdentifier"] as? String) == expectedBundleIdentifier,
              (plist["CFBundlePackageType"] as? String) == expectedPackageType,
              let bundleExec = plist["CFBundleExecutable"] as? String,
              !bundleExec.isEmpty,
              !bundleExec.contains("/"),
              bundleExec != ".",
              bundleExec != ".." else {
            return nil
        }
        if let expectedExecutableName, bundleExec != expectedExecutableName {
            return nil
        }
        let execURL = macosURL.appendingPathComponent(bundleExec, isDirectory: false)
        guard lstatMode(execURL.path) == S_IFREG else { return nil }
        guard let rawVersion = (plist["CFBundleShortVersionString"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              SemVer.parseStrict(rawVersion) != nil else {
            return nil
        }
        return InstalledAppBundle(
            bundleURL: appBundleURL,
            executableURL: execURL,
            executableName: bundleExec,
            version: rawVersion
        )
    }
}
