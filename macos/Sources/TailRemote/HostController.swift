import AppKit
import IOKit

@MainActor
final class HostController {
    static var localDeviceID: String? { SettingsStore.localDeviceID }
    static let localDeviceType: String = {
        let battery = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if battery != IO_OBJECT_NULL {
            IOObjectRelease(battery)
            return "laptop"
        }
        return "desktop"
    }()
    let displays: PlatformDisplays
    let transfer: PlatformTransfer
    let dropProbe = DropTargetProbe()
    var nativeFileDrag = NativeFileDrag()

    private let providedMedia: MediaEngine?
    private let directSettingsURL: URL

    init(displays: PlatformDisplays? = nil, media: MediaEngine? = nil, cloudflareSettingsURL: URL = SettingsStore.defaultURL,
         transfer: PlatformTransfer? = nil, directSettingsURL: URL = SettingsStore.defaultURL) {
        self.displays = displays ?? PlatformDisplays()
        self.transfer = transfer ?? PlatformTransfer()
        self.directSettingsURL = directSettingsURL
        self.directConfig = SettingsStore.loadDirectNetwork(from: directSettingsURL)
        self.providedMedia = media
        self.cloudflareSettingsURL = cloudflareSettingsURL
        self.cloudflareConfig = CloudflareRelayConfig.load(from: cloudflareSettingsURL)
    }
    lazy var pasteAtAction: @MainActor (_ normX: Double, _ normY: Double, _ displayID: CGDirectDisplayID) async -> Bool = { [weak self] normX, normY, displayID in
        guard let self else { return false }
        return await self.dropProbe.pasteAt(normX: normX, normY: normY, displayID: displayID)
    }
    lazy var dropTargetAction: @MainActor (Double, Double, CGDirectDisplayID) async -> DropTargetResult =
        dropProbe.probe(normX:normY:displayID:)
    var deviceName: String { Host.current().localizedName ?? "Mac" }
    var access: TSAccess?
    var peersDiscoverer: (@Sendable ([TSAccess.Node], Bool) async throws -> [[String: Any]])?
    var networkError: String?
    var displayError: String?
    var wakeDisplay: () -> Void = { PlatformPower.wakeDisplay() }
    var directHostIPResolver: @Sendable (String?, String?) -> String? = {
        DirectNetwork.resolveHostIP(hostHeader: $0, clientIP: $1)
    }
    var directConfig: DirectNetworkConfig
    private var directListening = false
    var directError: String?

    // Cloudflare Direct relay (default off; docs/CLOUDFLARE-DIRECT.md).
    private let cloudflareSettingsURL: URL
    var cloudflareConfig: CloudflareRelayConfig
    var cloudflareError: String?
    private var cloudflareRelay: CloudflareRelayClient?
    private(set) var cloudflareRevision: UInt64 = 0
    /// Public IPv6 GUA candidate source for cloud offers. Production always
    /// `CloudflareHostCandidates.publicIPv6`; tests may substitute a
    /// deterministic source (empty → no-GUA failure) so behavior does not
    /// depend on the machine's live network.
    var cloudflareIPv6Provider: @Sendable () -> [String] = { CloudflareHostCandidates.publicIPv6() }
    var onDirectConfigChanged: ((DirectNetworkConfig, @escaping @MainActor (Error?) -> Void) -> Void)?
    private var directUpdating = false
    private var directWaiters: [@MainActor () -> Void] = []
    var restoreTask: Task<Void, Never>?
    private var restoreTaskID: UInt64 = 0
    var displayRestoreDelay: Duration = .seconds(3)
    lazy var media: MediaEngine = {
        let engine = providedMedia ?? MediaEngine()
        engine.onAllSessionsClosed = { [weak self] in
            self?.scheduleDisplayRestore()
        }
        engine.onSessionCountChanged = { [weak self] count in
            if count > 0 { self?.cancelDisplayRestore() }
            self?.transfer.setWatching(count > 0)
        }
        transfer.onClipboardEvent = { [weak engine] frame in
            engine?.broadcastBinary(frame)
        }
        AppUpdater.shared.onStateChanged = { [weak engine] update in
            if let frame = BinaryControlFrame.encodeHostUpdate(from: update) {
                engine?.broadcastBinary(frame)
            }
        }
        return engine
    }()

    private func cancelDisplayRestore() {
        restoreTask?.cancel()
    }

    func waitForCancelledDisplayRestore() async {
        while let task = restoreTask {
            task.cancel()
            await task.value
        }
    }

    func scheduleDisplayRestore() {
        let previous = restoreTask
        previous?.cancel()
        restoreTaskID &+= 1
        let id = restoreTaskID
        let delay = displayRestoreDelay
        restoreTask = Task { @MainActor [weak self] in
            defer {
                if self?.restoreTaskID == id { self?.restoreTask = nil }
            }
            if let previous { await previous.value }
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled, self.restoreTaskID == id, self.media.sessionCount == 0 else { return }
            await self.displays.restoreMatchedModes()
        }
    }

    @inline(never)
    private func buildNextDirectConfig(enabled: Bool?, port: UInt16?, rotateToken: Bool) throws -> DirectNetworkConfig {
        var next = directConfig
        if let enabled { next.enabled = enabled }
        if let port {
            guard DirectNetworkConfig.isValidPort(port) else {
                throw PlatformError("Direct port must be between 1024 and 65535 (excluding 7443 and 17581).", status: 400)
            }
            next.port = port
        }
        if rotateToken || (next.enabled && next.token.isEmpty) {
            next.token = DirectNetworkConfig.generateToken()
        }
        return next
    }

    func updateDirect(
        enabled: Bool? = nil,
        port: UInt16? = nil,
        rotateToken: Bool = false,
        completion: @escaping @MainActor (Result<DirectNetworkConfig, Error>) -> Void
    ) {
        if directUpdating {
            directWaiters.append { [weak self] in
                guard let self else {
                    completion(.failure(PlatformError("Host unavailable.", status: 500)))
                    return
                }
                self.runUpdateDirect(enabled: enabled, port: port, rotateToken: rotateToken, completion: completion)
            }
            return
        }
        directUpdating = true
        runUpdateDirect(enabled: enabled, port: port, rotateToken: rotateToken, completion: completion)
    }

    private func finishDirectUpdate() {
        if directWaiters.isEmpty {
            directUpdating = false
        } else {
            let next = directWaiters.removeFirst()
            next()
        }
    }

    private func runUpdateDirect(
        enabled: Bool?,
        port: UInt16?,
        rotateToken: Bool,
        completion: @escaping @MainActor (Result<DirectNetworkConfig, Error>) -> Void
    ) {
        let next: DirectNetworkConfig
        do {
            next = try buildNextDirectConfig(enabled: enabled, port: port, rotateToken: rotateToken)
        } catch {
            directError = error.localizedDescription
            finishDirectUpdate()
            completion(.failure(error))
            return
        }
        let applySave: @MainActor (Error?) -> Void = { [weak self] changeError in
            guard let self else {
                completion(.failure(changeError ?? PlatformError("Host unavailable.", status: 500)))
                return
            }
            if let changeError {
                self.directError = changeError.localizedDescription
                self.finishDirectUpdate()
                completion(.failure(changeError))
                return
            }
            do {
                try SettingsStore.saveDirectNetwork(next, to: self.directSettingsURL)
                if !next.enabled || next.token != self.directConfig.token {
                    self.media.endDirectViewers()
                }
                self.directListening = next.enabled
                self.directConfig = next
                self.directError = nil
                self.finishDirectUpdate()
                completion(.success(next))
            } catch {
                let saveError = error
                let rollbackDone: @MainActor (Error?) -> Void = { [weak self] _ in
                    self?.directError = saveError.localizedDescription
                    self?.finishDirectUpdate()
                    completion(.failure(saveError))
                }
                if let onChanged = self.onDirectConfigChanged {
                    onChanged(self.directConfig, rollbackDone)
                } else {
                    rollbackDone(nil)
                }
            }
        }
        if let onChanged = onDirectConfigChanged {
            onChanged(next, applySave)
        } else {
            applySave(nil)
        }
    }

    func directStatusPayload(includeToken: Bool) -> [String: Any] {
        let ifaces = DirectNetwork.interfaces()
        let addresses = ifaces.map { iface -> [String: Any] in
            var row: [String: Any] = [
                "interface": iface.name,
                "address": iface.address,
                "label": iface.label,
                "url": DirectNetwork.baseURL(ip: iface.address, port: directConfig.port)
            ]
            if includeToken && !directConfig.token.isEmpty {
                row["shareUrl"] = DirectNetwork.shareURL(ip: iface.address, port: directConfig.port, token: directConfig.token)
                row["qrUrl"] = DirectNetwork.qrURL(ip: iface.address, port: directConfig.port, token: directConfig.token)
            }
            return row
        }
        var payload: [String: Any] = [
            "enabled": directConfig.enabled,
            "listening": directListening,
            "port": Int(directConfig.port),
            "addresses": addresses
        ]
        if let directError { payload["error"] = directError }
        if includeToken && !directConfig.token.isEmpty {
            payload["token"] = directConfig.token
            payload["urls"] = ifaces.map { DirectNetwork.shareURL(ip: $0.address, port: directConfig.port, token: directConfig.token) }
        }
        return payload
    }

    func isSameDeviceRequest(_ req: HostRequest) -> Bool {
        if req.local { return true }
        if req.direct { return false }
        return req.clientIP.map { access?.addresses.contains($0) == true } == true
    }

    func handle(_ req: HostRequest) async -> HostResponse {
        do {
            if req.cloudViewer != nil {
                guard !req.local, !req.direct,
                      CloudflareRelayRouter.isWhitelisted(method: req.method, path: req.path) else {
                    throw PlatformError("This endpoint is not available over the Cloudflare relay.", status: 403)
                }
            }
            if let syncPayload = try handleSyncRoute(req) {
                return try .json(syncPayload)
            }
            let response: Any
            switch (req.method, req.path) {
            case ("GET", "/api/status"):
                AppUpdater.shared.checkIfStale()
                let system = await PlatformStatusCache.shared.snapshot()
                let sessions = await media.sessionSummaries()
                response = await buildStatusPayload(req, sessions: sessions, system: system)
            case ("GET", "/api/peers"):
                guard !req.direct else { throw PlatformError("Tailnet access required.", status: 403) }
                guard let access, access.online else {
                    response = [[String: Any]]()
                    break
                }
                let forceRefresh = req.query["refresh"] == "1"
                if let peersDiscoverer {
                    response = try await peersDiscoverer(access.peers, forceRefresh)
                } else {
                    response = try await PeerDiscovery.discoverJSONPayload(
                        nodes: access.peers,
                        forceRefresh: forceRefresh
                    )
                }
            case ("POST", "/api/wake"):
                response = try await handleWake(req)
            case ("POST", "/api/update/check"):
                guard req.local else { throw PlatformError("Local access required.", status: 403) }
                let checkError: String? = await withCheckedContinuation { cont in
                    AppUpdater.shared.checkForUpdates(manual: true, showAlerts: false) { cont.resume(returning: $0) }
                }
                var payload: [String: Any] = ["ok": checkError == nil, "update": AppUpdater.shared.remoteStatusPayload()]
                if let checkError { payload["error"] = checkError }
                response = payload
            case ("POST", "/api/direct"):
                let parsed = try parseDirectPost(req)
                _ = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<DirectNetworkConfig, Error>) in
                    updateDirect(enabled: parsed.enabled, port: parsed.port, rotateToken: parsed.rotateToken) { cont.resume(with: $0) }
                }
                response = directStatusPayload(includeToken: true)
            case ("POST", "/api/cloudflare"):
                // Local-only configuration surface for the Cloudflare
                // relay; the worker channel has no write access to it.
                guard req.local else { throw PlatformError("Local access required.", status: 403) }
                let body = try JSONObject.decode(req.body)
                let enabled = try JSONObject.optBool(body, "enabled")
                let workerURL = try JSONObject.optString(body, "workerURL")
                try await updateCloudflare(enabled: enabled, workerURL: workerURL)
                response = await cloudflareStatusPayload()
            case ("POST", "/api/offer"):
                AppUpdater.shared.checkIfStale()
                response = try await handleOffer(req)
            case ("POST", let p) where p.hasPrefix("/api/sessions/"):
                response = try await handleSessionPost(req)
            case ("GET", let p) where p.hasPrefix("/api/sessions/") && p.hasSuffix("/stats"):
                let path = p.split(separator: "/")
                guard path.count == 4 else {
                    throw PlatformError("Session closed.", status: 404)
                }
                let sessionID = String(path[2])
                try authorizeSessionAccess(req, sessionID: sessionID)
                guard let stats = await media.stats(sessionID: sessionID) else {
                    throw PlatformError("Session closed.", status: 404)
                }
                response = stats
            case ("GET", "/api/drop-target"), ("POST", "/api/drop-target"):
                response = try await handleDropTarget(req)
            case ("POST", "/api/clipboard"):
                response = try await handleClipboardPost(req)
            case ("POST", "/api/displays"):
                response = try await handleDisplaysPost(req)
            case ("DELETE", let p) where p.hasPrefix("/api/displays/"):
                response = try await handleDisplayDelete(req)
            case ("POST", let p) where p.hasPrefix("/api/displays/") && p.hasSuffix("/mode"):
                response = try await handleDisplayModePost(req)
            default:
                throw PlatformError("Unknown endpoint.", status: 404)
            }
            return try .json(response)
        } catch is ReverseControlActive {
            return .error("Another device is already controlling this host.", status: 409, code: "reverse-control")
        } catch let error as PlatformError {
            return .error(error.localizedDescription, status: error.status)
        } catch {
            return .error(error.localizedDescription, status: 500)
        }
    }

    /// Cloud relay status for local surfaces (CLI / local /api/status):
    /// worker URL, connection phase, and error only — no secret material.
    func cloudflareStatusPayload() async -> [String: Any] {
        let state = await cloudflareConnectionState
        var payload: [String: Any] = [
            "enabled": cloudflareConfig.enabled,
            "workerURL": cloudflareConfig.workerURL,
            "state": state.phaseName
        ]
        if let error = cloudflareError ?? state.lastError {
            payload["error"] = error
        }
        return payload
    }

    // MARK: - Cloudflare Direct relay lifecycle

    /// Cloud hello/status snapshot whitelist (docs §6). No URLs, no
    /// tokens, no local-only fields.
    func cloudflareStatusSnapshot() -> [String: Any] {
        let permissions = PlatformPermissions.status()
        var payload: [String: Any] = [
            "name": deviceName,
            "platform": "macos",
            "screenRecording": permissions["screen"] ?? false,
            "accessibility": permissions["control"] ?? false,
            "viewing": media.sessionCount > 0,
            "displays": displays.list(),
            "codecs": media.supportedCodecs
        ]
        if let deviceId = Self.localDeviceID {
            payload["deviceId"] = deviceId
        }
        if let lastError = media.lastSessionError {
            payload["lastSessionError"] = String(lastError.prefix(200))
        }
        return payload
    }

    /// Live relay connection state (idle/connecting/connected/backingOff
    /// plus last error; never credentials).
    var cloudflareConnectionState: CloudflareRelayClient.ConnectionState {
        get async {
            await cloudflareRelay?.state ?? .idle
        }
    }

    /// Whether the relay currently has a live worker connection.
    var cloudflareConnected: Bool {
        get async {
            await cloudflareConnectionState.phase == .connected
        }
    }

    /// Updates the Cloudflare Direct config and (re)starts or stops the
    /// relay. The host secret is read from the private key store, never
    /// from the config. Invalid settings fail the local HTTP request.
    func updateCloudflare(
        enabled: Bool? = nil,
        workerURL: String? = nil
    ) async throws {
        var next = cloudflareConfig
        if let enabled { next.enabled = enabled }
        if let workerURL { next.workerURL = workerURL.trimmingCharacters(in: .whitespacesAndNewlines) }
        if !next.workerURL.isEmpty, next.websocketURL() == nil {
            cloudflareError = "A valid Cloudflare worker URL (https://…) is required."
            throw PlatformError(cloudflareError ?? "Invalid Cloudflare configuration.", status: 400)
        }
        if next.enabled {
            if next.workerURL.isEmpty || next.websocketURL() == nil {
                cloudflareError = "A valid Cloudflare worker URL (https://…) is required."
                throw PlatformError(cloudflareError ?? "Invalid Cloudflare configuration.", status: 400)
            }
            guard CloudflareHostCandidates.supported else {
                cloudflareError = "No public IPv6 host-candidate support is available in this build."
                throw PlatformError(cloudflareError ?? "Unsupported build.", status: 501)
            }
            let keyURL = cloudflareSettingsURL.deletingLastPathComponent().appendingPathComponent("cloudflare.key")
            guard let secret = CloudflareKeyStore.readSecret(from: keyURL) else {
                cloudflareError = "The host secret is missing or invalid. Run `tailremote cloudflare on --worker <url>` and provide the secret on stdin."
                throw PlatformError(cloudflareError ?? "Missing host secret.", status: 400)
            }
            do {
                try CloudflareRelayConfig.save(next, to: cloudflareSettingsURL)
            } catch {
                cloudflareError = error.localizedDescription
                throw error
            }
            cloudflareConfig = next
            cloudflareRevision &+= 1
            let revision = cloudflareRevision
            await restartCloudflareRelay(secret: secret, revision: revision)
            guard revision == cloudflareRevision else { return }
        } else {
            do { try CloudflareRelayConfig.save(next, to: cloudflareSettingsURL) } catch {
                cloudflareError = error.localizedDescription
                throw error
            }
            cloudflareConfig = next
            cloudflareRevision &+= 1
            await stopCloudflareRelay()
        }
        cloudflareError = nil
    }

    /// Applies the persisted config at application launch: starts the relay
    /// only when enabled and fully configured (offline default: not
    /// started, no LAN listener implied, no Tailscale login required).
    func startCloudflareIfConfigured() async {
        guard cloudflareConfig.enabled else { return }
        do { try await updateCloudflare() }
        catch { /* cloudflareError is exposed on the local status surface. */ }
    }

    private func restartCloudflareRelay(secret: String, revision: UInt64) async {
        await stopCloudflareRelay()
        guard revision == cloudflareRevision,
              cloudflareConfig.enabled, cloudflareConfig.websocketURL() != nil else { return }
        let config = cloudflareConfig
        let statusProvider: CloudflareRelayClient.StatusProvider = { [weak self] in
            guard let self else { return [:] }
            return await MainActor.run { self.cloudflareStatusSnapshot() }
        }
        let relay = CloudflareRelayClient(
            config: config,
            secret: secret,
            handler: { [weak self] request in
                guard let self else {
                    return CloudflareRelayResponse(status: 500, error: "Host unavailable.")
                }
                return await CloudflareRelayRouter.handle(request, host: self)
            },
            statusProvider: statusProvider,
            onDisconnect: { [weak self] in
                guard let self else { return }
                await MainActor.run {
                    if self.cloudflareRevision == revision { self.media.endCloudViewers() }
                }
            },
            onViewerLease: { [weak self] viewerId, lease in
                guard let self else { return false }
                return await MainActor.run {
                    self.cloudflareRevision == revision && self.media.installCloudLease(viewerId: viewerId, lease: lease)
                }
            },
            onViewerRevoke: { [weak self] viewerId in
                guard let self else { return false }
                return await MainActor.run {
                    self.cloudflareRevision == revision && self.media.revokeCloudViewer(viewerId)
                }
            }
        )
        cloudflareRelay = relay
        await relay.start()
    }

    private func stopCloudflareRelay() async {
        media.endCloudViewers()
        let relay = cloudflareRelay
        cloudflareRelay = nil
        cloudflareError = nil
        await relay?.stop()
    }

    /// Termination hook: stops the relay immediately (no reconnect).
    func stopCloudflareRelayPublic() async {
        cloudflareRevision &+= 1
        await stopCloudflareRelay()
    }

    func wakeablePeersPayload(localLANs: [LANInterface], wolCacheURL: URL = SettingsStore.defaultURL) -> [[String: Any]] {
        guard !localLANs.isEmpty else { return [] }
        let cached = WakeOnLAN.loadCachedPeers(from: wolCacheURL)
        guard !cached.isEmpty else { return [] }
        let peersByID = Dictionary(uniqueKeysWithValues: (access?.peers ?? []).map { ($0.ID, $0) })
        return cached.values
            .compactMap { entry -> [String: Any]? in
                let node = peersByID[entry.id]
                guard node?.Online != true else { return nil }
                var matchedTarget: LANInterface?
                var matchedLocal: LANInterface?
                for iface in entry.lan {
                    if let local = WakeOnLAN.findMatchingLAN(interfaces: localLANs, subnet: iface.subnet, ip: iface.ip) {
                        matchedTarget = iface
                        matchedLocal = local
                        break
                    }
                }
                guard let matched = matchedTarget, let local = matchedLocal else { return nil }
                let broadcast = local.broadcast.isEmpty ? matched.broadcast : local.broadcast
                var item: [String: Any] = [
                    "id": entry.id,
                    "name": entry.name,
                    "mac": matched.mac,
                    "broadcast": broadcast,
                    "subnet": matched.subnet
                ]
                if let dt = entry.deviceType, !dt.isEmpty { item["deviceType"] = dt }
                if let rawLastSeen = node?.LastSeen, PeerDiscovery.parseRFC3339(rawLastSeen) != nil {
                    item["lastSeen"] = rawLastSeen
                }
                return item
            }
            .insertionSorted {
                let lhs = ($0["name"] as? String) ?? ""
                let rhs = ($1["name"] as? String) ?? ""
                return lhs.localizedStandardCompare(rhs) == .orderedAscending
            }
    }
}
