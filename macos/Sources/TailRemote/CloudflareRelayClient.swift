import Foundation

/// Outbound WSS client for the Cloudflare Direct relay.
///
/// One persistent connection per configured worker, `Authorization: Bearer
/// <host secret>` on the upgrade request (validated by the Worker before
/// the upgrade; the secret never travels in frames, URLs, or logs).
/// Reconnects with exponential backoff while enabled; stopping the mode
/// cancels immediately. In-flight request handlers are cancelled when the
/// socket drops.
///
/// Transport is `URLSessionWebSocketTask` with default (system) TLS
/// validation; certificate checks are never disabled. `ws://` is only
/// accepted for loopback development workers (validated by
/// CloudflareRelayConfig.websocketURL()).
actor CloudflareRelayClient {
    typealias RequestHandler = @Sendable (CloudflareRelayRequest) async throws -> CloudflareRelayResponse
    typealias StatusProvider = @Sendable () async -> [String: Any]

    struct ConnectionState: Sendable, Equatable {
        var phase: Phase
        enum Phase: Equatable {
            case idle
            case connecting
            case connected
            case backingOff
        }
        var lastError: String?

        static let idle = ConnectionState(phase: .idle, lastError: nil)

        var phaseName: String {
            switch phase {
            case .idle: return "idle"
            case .connecting: return "connecting"
            case .connected: return "connected"
            case .backingOff: return "reconnecting"
            }
        }
    }

    // Contract constants (docs/CLOUDFLARE-DIRECT.md §4).
    static let heartbeatInterval: TimeInterval = 20
    static let peerSilenceLimit: TimeInterval = 60
    static let defaultRequestTimeoutMs = 10_000
    static let offerTimeoutMs = 30_000
    static let maxRequestTimeoutMs = CloudflareRelayFrame.maxRequestTimeoutMs
    static let maxInFlight = 8
    static let maxBackoff: TimeInterval = 60

    private let config: CloudflareRelayConfig
    private let secret: String
    private let session: URLSession
    private let handler: RequestHandler
    private let statusProvider: StatusProvider
    private let onDisconnect: @Sendable () async -> Void
    private let onViewerLease: @Sendable (String, CloudflareViewerLease) async -> Bool
    private let onViewerRevoke: @Sendable (String) async -> Bool
    private var viewerLeases: [String: CloudflareViewerLease] = [:]
    private var leaseTimers: [String: Task<Void, Never>] = [:]
    private var revokedViewers: Set<String> = []
    private var requestViewers: [String: String] = [:]

    private var socket: URLSessionWebSocketTask?
    private var runTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    /// Per-connection epoch. Incremented on every stop() and on every new
    /// connection attempt, so a stale socket's tasks can never touch the
    /// new connection's rid table or state.
    private var generation: UInt64 = 0
    private var inFlight: [String: Task<Void, Never>] = [:]
    var activeRequestCount: Int { inFlight.count }
    private var stopped = true
    /// Last time any frame arrived from the worker (ping/pong/any).
    private var lastPeerActivity: Date?
    private(set) var state = ConnectionState.idle

    init(
        config: CloudflareRelayConfig,
        secret: String,
        handler: @escaping RequestHandler,
        statusProvider: @escaping StatusProvider,
        session: URLSession = .shared,
        onDisconnect: @escaping @Sendable () async -> Void = {},
        onViewerLease: @escaping @Sendable (String, CloudflareViewerLease) async -> Bool,
        onViewerRevoke: @escaping @Sendable (String) async -> Bool
    ) {
        self.config = config
        self.secret = secret
        self.handler = handler
        self.statusProvider = statusProvider
        self.session = session
        self.onDisconnect = onDisconnect
        self.onViewerLease = onViewerLease
        self.onViewerRevoke = onViewerRevoke
    }

    // MARK: - Lifecycle

    /// Starts the connect/heartbeat/reconnect loop on a background task.
    /// Safe to call repeatedly; a running loop is not restarted.
    func start() async {
        guard config.enabled,
              let url = config.websocketURL() else { return }
        guard runTask == nil else { return }
        stopped = false
        runTask = Task { [weak self] in
            await self?.runLoop(url: url)
        }
    }

    /// Stops immediately: cancels the socket, the loop, heartbeats, and all
    /// in-flight request handlers. No reconnect is scheduled.
    func stop() async {
        invalidateViewerLeases()
        generation &+= 1
        stopped = true
        runTask?.cancel()
        runTask = nil
        heartbeatTask?.cancel()
        heartbeatTask = nil
        statusTask?.cancel()
        statusTask = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        for (_, work) in inFlight { work.cancel() }
        inFlight.removeAll()
        lastPeerActivity = nil
        state = .idle
        await onDisconnect()
    }

    /// Drives connect → hello → ready → serve, with backoff on failure.
    private func runLoop(url: URL) async {
        var attempt = 0
        while !Task.isCancelled, !stopped {
            // Fresh epoch per connection: old-socket tasks are fenced out.
            generation &+= 1
            let gen = generation
            state = ConnectionState(phase: .connecting, lastError: state.lastError)
            do {
                try await connectAndHello(url: url, gen: gen)
                guard gen == generation, !stopped, !Task.isCancelled else { return }
                attempt = 0
                // `connected` only after the worker confirmed with `ready`.
                state = ConnectionState(phase: .connected, lastError: nil)
                await serveLoop(gen: gen)
                // serveLoop returns when the socket ends.
                if !stopped, gen == generation {
                    state = ConnectionState(phase: .backingOff, lastError: state.lastError)
                }
            } catch {
                guard gen == generation, !stopped else { return }
                let message = Self.describe(error)
                state = ConnectionState(phase: .backingOff, lastError: message)
            }
            // Exit paths all cancel in-flight work for the dead connection.
            invalidateViewerLeases()
            await cancelInFlight(for: gen)
            guard !stopped, gen == generation else { return }
            socket?.cancel(with: .goingAway, reason: nil)
            socket = nil
            await onDisconnect()
            guard !stopped, gen == generation else { return }
            let delay = Self.backoffDelay(attempt: attempt)
            attempt += 1
            do {
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            } catch {
                return // cancelled by stop()
            }
        }
    }

    static func backoffDelay(attempt: Int) -> TimeInterval {
        let base = 1.0 * pow(2, Double(min(attempt, 30)))
        return min(base, maxBackoff)
    }

    /// Upgrade → send hello → bounded wait for the worker's `ready`.
    /// The worker (per contract) replies `ready` only after a valid hello;
    /// the Mac must send hello first, never wait before speaking.
    private func connectAndHello(url: URL, gen: UInt64) async throws {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        let task = session.webSocketTask(with: request)
        task.maximumMessageSize = CloudflareRelayFrame.maxFrameBytes
        socket = task
        task.resume()
        lastPeerActivity = Date()

        // hello immediately after the upgrade (no secret material inside).
        let status = await statusProvider()
        guard gen == generation, !stopped else { throw CancellationError() }
        let hello = try CloudflareRelayFrame.hello(status: status).encoded()
        try await withTimeout(seconds: 15) {
            try await withTaskCancellationHandler {
                try await task.send(.string(hello))
            } onCancel: { task.cancel(with: .goingAway, reason: nil) }
        }

        // Bounded wait for `ready`; anything else is a protocol failure.
        try await withTimeout(seconds: 15) { [weak task] in
            while true {
                guard let task else { throw CancellationError() }
                let message = try await withTaskCancellationHandler {
                    try await task.receive()
                } onCancel: { task.cancel(with: .goingAway, reason: nil) }
                let data: Data
                switch message {
                case .string(let text): data = Data(text.utf8)
                case .data(let raw): data = raw
                @unknown default: continue
                }
                let frame: CloudflareRelayFrame
                do {
                    frame = try CloudflareRelayFrame.decode(data)
                } catch {
                    throw CloudflareRelayError.protocol("Malformed frame before ready.")
                }
                if case .ready = frame { return }
                // ping before ready: answer it and keep waiting.
                if case .ping(let t) = frame {
                    if let pong = try? CloudflareRelayFrame.pong(t: t).encoded() {
                        try? await task.send(.string(pong))
                    }
                    continue
                }
                throw CloudflareRelayError.protocol("Expected ready, got \(frame.type).")
            }
        }
    }

    /// Reads frames, answers pings, dispatches requests, and runs the
    /// heartbeat + periodic status + peer-silence watchdog. Returns when
    /// the socket ends or is cancelled (every path cancels in-flight).
    private func serveLoop(gen: UInt64) async {
        guard let task = socket else { return }
        startHeartbeat(gen: gen)
        startStatusTimer(gen: gen)
        defer {
            if gen == generation {
                heartbeatTask?.cancel(); heartbeatTask = nil
                statusTask?.cancel(); statusTask = nil
            }
        }
        do {
            while !Task.isCancelled, !stopped, gen == generation {
                let message = try await task.receive()
                guard gen == generation, !stopped else { return }
                lastPeerActivity = Date()
                let data: Data
                switch message {
                case .string(let text): data = Data(text.utf8)
                case .data(let raw): data = raw
                @unknown default: continue
                }
                do {
                    let frame = try CloudflareRelayFrame.decode(data)
                    await handleFrame(frame, task: task, gen: gen)
                } catch let error as CloudflareRelayError {
                    // Protocol violation: report, drop the connection.
                    state = ConnectionState(phase: .connected, lastError: "\(error)")
                    if case .protocol(let message) = error {
                        if let text = try? CloudflareRelayFrame.error(
                            rid: nil, code: "protocol", message: message
                        ).encoded() {
                            try? await task.send(.string(text))
                        }
                    }
                    task.cancel(with: .protocolError, reason: nil)
                    return
                }
            }
        } catch {
            guard gen == generation, !stopped else { return }
            state = ConnectionState(phase: .connected, lastError: Self.describe(error))
        }
        // Watchdog: no peer frame for 60s → drop and reconnect.
        if gen == generation, !stopped,
           let last = lastPeerActivity,
           Date().timeIntervalSince(last) > Self.peerSilenceLimit {
            state = ConnectionState(phase: .connected, lastError: "No worker traffic for \(Int(Self.peerSilenceLimit))s.")
            task.cancel(with: .goingAway, reason: nil)
        }
    }

    private var statusTask: Task<Void, Never>?

    /// Periodic status snapshots keep the worker's host-status fresh.
    private func startStatusTimer(gen: UInt64) {
        statusTask?.cancel()
        statusTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let keepGoing = await self.sendStatusIfAlive(gen: gen)
                guard keepGoing else { return }
                do {
                    try await Task.sleep(nanoseconds: 30_000_000_000)
                } catch { return }
            }
        }
    }

    private func sendStatusIfAlive(gen: UInt64) async -> Bool {
        guard !stopped, gen == generation, let task = socket else { return false }
        let status = await statusProvider()
        guard !stopped, gen == generation else { return false }
        if let text = try? CloudflareRelayFrame.status(status).encoded() {
            try? await task.send(.string(text))
        }
        return !stopped && gen == generation
    }

    private func startHeartbeat(gen: UInt64) {
        heartbeatTask?.cancel()
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, await self.isAlive(gen: gen) else { return }
                await self.sendPing(gen: gen)
                // Also enforce the peer-silence limit from the sender side.
                if await self.peerIsSilent() {
                    await self.dropForSilence(gen: gen)
                    return
                }
                do {
                    try await Task.sleep(nanoseconds: UInt64(Self.heartbeatInterval * 1_000_000_000))
                } catch { return }
            }
        }
    }

    private func peerIsSilent() -> Bool {
        guard let last = lastPeerActivity else { return true }
        return Date().timeIntervalSince(last) > Self.peerSilenceLimit
    }

    private func dropForSilence(gen: UInt64) async {
        guard gen == generation, !stopped else { return }
        state = ConnectionState(phase: .connected, lastError: "No worker traffic for \(Int(Self.peerSilenceLimit))s.")
        socket?.cancel(with: .goingAway, reason: nil)
    }

    private func isAlive(gen: UInt64) -> Bool {
        !stopped && gen == generation && socket != nil
    }

    private func sendPing(gen: UInt64) async {
        guard gen == generation, !stopped, let task = socket else { return }
        let t = Date().timeIntervalSince1970 * 1000
        if let text = try? CloudflareRelayFrame.ping(t: t).encoded() {
            try? await task.send(.string(text))
        }
    }

    // MARK: - Frame handling

    private func handleFrame(_ frame: CloudflareRelayFrame, task: URLSessionWebSocketTask, gen: UInt64) async {
        switch frame {
        case .ready:
            break
        case .ping(let t):
            if let text = try? CloudflareRelayFrame.pong(t: t).encoded() {
                try? await task.send(.string(text))
            }
        case .pong:
            break
        case .error(let rid, let code, _):
            if let rid, code == "timeout" { inFlight[rid]?.cancel() }
        case .viewerLease(let viewerId, let expiresAt, let ttlMs):
            guard gen == generation, !stopped, !revokedViewers.contains(viewerId),
                  viewerLeases[viewerId] != nil || viewerLeases.count < 2 else {
                task.cancel(with: .policyViolation, reason: nil)
                return
            }
            let lease = viewerLeases[viewerId] ?? CloudflareViewerLease(expiresAt: expiresAt, ttlMs: ttlMs)
            lease.renew(expiresAt: expiresAt, ttlMs: ttlMs)
            viewerLeases[viewerId] = lease
            guard lease.isValid, await onViewerLease(viewerId, lease), gen == generation, !stopped else {
                lease.revoke()
                _ = await onViewerRevoke(viewerId)
                task.cancel(with: .policyViolation, reason: nil)
                return
            }
            leaseTimers[viewerId]?.cancel()
            leaseTimers[viewerId] = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: UInt64(lease.remaining * 1_000_000_000)) }
                catch { return }
                await self?.expireViewer(viewerId, lease: lease, gen: gen)
            }
        case .revoke(let id, let viewerId):
            let confirmed = await revokeViewer(viewerId)
            guard confirmed, gen == generation, !stopped, revokedViewers.count <= 256 else {
                task.cancel(with: .policyViolation, reason: nil)
                return
            }
            if let text = try? CloudflareRelayFrame.revoked(revocationId: id, viewerId: viewerId).encoded() {
                do { try await task.send(.string(text)) }
                catch { task.cancel(with: .goingAway, reason: nil) }
            }
        case .request(let rid, let viewerId, _, _, _, _):
            guard let lease = viewerLeases[viewerId], lease.isValid, !revokedViewers.contains(viewerId) else {
                if let text = try? CloudflareRelayFrame.response(rid: rid, status: 401,
                    body: ["error": "Viewer authorization expired."]).encoded() { try? await task.send(.string(text)) }
                return
            }
            guard gen == generation, !stopped else { return }
            guard inFlight[rid] == nil, inFlight.count < Self.maxInFlight else {
                if let text = try? CloudflareRelayFrame.error(
                    rid: rid, code: "busy", message: "Too many in-flight requests."
                ).encoded() {
                    try? await task.send(.string(text))
                }
                return
            }
            let handler = self.handler
            let socketTask = task
            let timeoutMs = frameTimeoutMs(frame)
            let work: Task<Void, Never> = Task { [weak self] in
                await self?.runRequest(
                    rid: rid, frame: frame, timeoutMs: timeoutMs,
                    handler: handler, task: socketTask, gen: gen)
            }
            guard gen == generation, !stopped else {
                work.cancel()
                return
            }
            requestViewers[rid] = viewerId
            inFlight[rid] = work
        case .hello, .status, .response, .revoked:
            break // cannot arrive from the Worker; decode already rejects
        }
    }

    /// Honor the sender's deadline, bounded by the route's maximum.
    private func frameTimeoutMs(_ frame: CloudflareRelayFrame) -> Int {
        if case .request(_, _, _, let path, _, let rawTimeout) = frame {
            return min(max(rawTimeout, 1), path == "/api/offer" ? Self.offerTimeoutMs : Self.defaultRequestTimeoutMs)
        }
        return Self.defaultRequestTimeoutMs
    }

    private func runRequest(
        rid: String,
        frame: CloudflareRelayFrame,
        timeoutMs: Int,
        handler: @escaping RequestHandler,
        task: URLSessionWebSocketTask,
        gen: UInt64
    ) async {
        defer { removeInFlight(rid, gen: gen) }
        guard case .request(_, let viewerId, let method, let path, let body, _) = frame else { return }
        guard let lease = viewerLeases[viewerId], lease.isValid, !Task.isCancelled else { return }
        let request = CloudflareRelayRequest(rid: rid, viewerId: viewerId, method: method, path: path, body: body, lease: lease)
        let response: CloudflareRelayResponse
        do {
            response = try await withTimeoutThrowing(
                milliseconds: timeoutMs,
                deadlineMessage: "Request timed out."
            ) {
                try await handler(request)
            }
        } catch is CancellationError {
            return // in-flight cancelled by disconnect or stop; no response
        } catch is TimeoutError {
            response = CloudflareRelayResponse(status: 504, error: "The request timed out.")
        } catch {
            response = CloudflareRelayResponse(status: 500, error: "Host request failed.")
        }
        // Epoch fence: a stale connection's task must not answer on the
        // new connection or delete a new rid's entry.
        guard gen == generation, !stopped, socket != nil, !Task.isCancelled,
              lease.isValid, viewerLeases[viewerId] === lease else { return }
        let responseFrame = CloudflareRelayFrame.response(
            rid: rid,
            status: response.status,
            body: response.body ?? (response.error.map { ["error": $0] })
        )
        let text = (try? responseFrame.encoded()) ?? (try? CloudflareRelayFrame.response(
            rid: rid, status: 502, body: ["error": "Host response exceeds the relay limit."]
        ).encoded())
        if let text {
            try? await task.send(.string(text))
        }
    }

    private func removeInFlight(_ rid: String, gen: UInt64) {
        guard gen == generation, inFlight[rid] != nil else { return }
        inFlight[rid] = nil
        requestViewers[rid] = nil
    }

    /// Cancels in-flight handlers for the given (dead) connection epoch.
    private func cancelInFlight(for gen: UInt64) async {
        guard gen == generation else { return }
        let doomed = inFlight
        for (_, work) in doomed { work.cancel() }
        // Epoch check keeps a restarted connection's table intact.
        if gen == generation {
            inFlight.removeAll()
            requestViewers.removeAll()
        }
    }

    private func invalidateViewerLeases() {
        for lease in viewerLeases.values { lease.revoke() }
        for timer in leaseTimers.values { timer.cancel() }
        viewerLeases.removeAll()
        leaseTimers.removeAll()
        revokedViewers.removeAll()
        requestViewers.removeAll()
    }

    private func revokeViewer(_ viewerId: String) async -> Bool {
        revokedViewers.insert(viewerId)
        if revokedViewers.count > 256 { socket?.cancel(with: .policyViolation, reason: nil) }
        viewerLeases.removeValue(forKey: viewerId)?.revoke()
        leaseTimers.removeValue(forKey: viewerId)?.cancel()
        for rid in requestViewers.keys.filter({ requestViewers[$0] == viewerId }) {
            inFlight.removeValue(forKey: rid)?.cancel()
            requestViewers[rid] = nil
        }
        return await onViewerRevoke(viewerId)
    }

    private func expireViewer(_ viewerId: String, lease: CloudflareViewerLease, gen: UInt64) async {
        guard gen == generation, viewerLeases[viewerId] === lease, !lease.isValid else { return }
        _ = await revokeViewer(viewerId)
        // The expired identity is tombstoned for this connection. Other
        // viewers keep their own independent leases and media sessions.
    }

    /// Maps transport errors to a compact, user-safe description. Never
    /// includes the request URL (which embeds only the worker host, but the
    /// error text may be persisted in state output) or any credentials.
    static func describe(_ error: Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cannotConnectToHost:
                return "Could not connect to the Cloudflare worker."
            case .notConnectedToInternet, .networkConnectionLost:
                return "Network connection lost."
            case .timedOut:
                return "Connection timed out."
            case .badServerResponse:
                return "The Cloudflare worker rejected the connection."
            case .cancelled:
                return "Connection cancelled."
            default:
                return "Connection error (\(urlError.code.rawValue))."
            }
        }
        if let relayError = error as? CloudflareRelayError {
            if case .protocol(let message) = relayError {
                return "Relay protocol error: \(message)"
            }
        }
        return "Relay connection error."
    }
}

// MARK: - Timeout helpers

private func withTimeout<T: Sendable>(
    seconds: TimeInterval,
    _ body: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withTimeoutThrowing(milliseconds: Int(seconds * 1000), deadlineMessage: "Timed out.") { try await body() }
}

func withTimeoutThrowing<T: Sendable>(
    milliseconds: Int,
    deadlineMessage: String,
    _ body: @escaping @Sendable () async throws -> T
) async throws -> T {
    let outcome: TimeoutOutcome<T> = await withTaskGroup(of: TimeoutOutcome<T>.self) { group in
        group.addTask {
            do { return .value(try await body()) }
            catch { return .failed(error) }
        }
        group.addTask {
            do { try await Task.sleep(nanoseconds: UInt64(milliseconds) * 1_000_000) }
            catch { return .failed(CancellationError()) }
            return .deadline
        }
        defer { group.cancelAll() }
        return (await group.next()) ?? .deadline
    }
    switch outcome {
    case .value(let value):
        return value
    case .failed(let error):
        throw error
    case .deadline:
        throw TimeoutError(deadlineMessage)
    }
}

private enum TimeoutOutcome<T> {
    case value(T)
    case failed(any Error)
    case deadline
}

struct TimeoutError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { self.description = message }
}
