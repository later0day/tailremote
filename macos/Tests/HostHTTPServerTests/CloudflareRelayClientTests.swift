import AppKit
import CryptoKit
import Darwin
import Foundation
import Network
import XCTest
@testable import TailRemote

/// Integration tests for the Cloudflare relay client against a local
/// loopback WebSocket role-play server (Network.framework): upgrade auth,
/// hello→ready handshake order, frame dispatch, Mac-side whitelist, viewer
/// session ownership through real registered sessions, deterministic
/// no-GUA offer failure, request timeout, and in-flight cancellation on
/// disconnect. Also "offline default: not started".
///
/// Every peer interaction completes against an XCTest expectation; server
/// errors fail the test (never swallowed); no assertion depends on an
/// untriggered code path.
///
/// All traffic is loopback `ws://127.0.0.1:<port>` — the only plain-ws
/// transport CloudflareRelayConfig permits.
final class CloudflareRelayClientTests: XCTestCase {
    private var server: LocalWSSServer!
    private var port: UInt16 = 0
    private var relays: [CloudflareRelayClient] = []
    private var scratch: URL!

    override func setUp() async throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("TailRemote-cf-client-\(UUID())")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        server = LocalWSSServer()
        // Server-side errors must fail the test, never vanish.
        server.onServerError = { message in
            XCTFail(message)
        }
        try await server.start()
        port = server.port
    }

    override func tearDown() async throws {
        for relay in relays { await relay.stop() }
        await server.stop()
        try? FileManager.default.removeItem(at: scratch)
    }

    private func makeConfig() -> CloudflareRelayConfig {
        CloudflareRelayConfig(enabled: true, workerURL: "ws://127.0.0.1:\(port)")
    }

    private func makeRelay(
        config: CloudflareRelayConfig, secret: String,
        handler: @escaping CloudflareRelayClient.RequestHandler,
        statusProvider: @escaping CloudflareRelayClient.StatusProvider
    ) -> CloudflareRelayClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        let session = URLSession(configuration: configuration)
        let relay = CloudflareRelayClient(config: config, secret: secret,
            handler: handler, statusProvider: statusProvider, session: session,
            onViewerLease: { _, _ in true }, onViewerRevoke: { _ in true })
        relays.append(relay)
        return relay
    }

    @MainActor
    private func isolatedHost(noCandidates: Bool = false) -> HostController {
        let displays = PlatformDisplays(settingsURL: scratch.appendingPathComponent("displays.json"))
        displays.displayResolver = { $0 == "fixture" ? 42 : nil }
        let media = MediaEngine(backend: TailRTCBackend(useSystemAudioCapture: false),
            offerNegotiator: { transport, options, _ in
                // Exercise the real registry and ownership path; screen/audio
                // capture and SDP negotiation are outside this fixture.
                XCTAssertTrue(options.direct)
                XCTAssertTrue(options.cloudDirect)
                if noCandidates {
                    XCTAssertTrue(options.hostIPs.isEmpty)
                    transport.cloudSTUNResolver = { [] }
                    return try await transport.negotiateOffer(options, onNegotiated: nil)
                }
                XCTAssertEqual(options.hostIPs, ["2600:1700:1c00:8f00::42"])
                await Task.yield()
                return MediaTransportAnswerResult(sdp: "isolated-answer",
                    captureLimits: .init(blockSize: 16, maxBlocksPerFrame: 8192, maxBlocksPerSecond: 245760))
            }, activityHandler: { _ in })
        let pasteboard = NSPasteboard(name: .init("TailRemote-cf-client-test-\(UUID())"))
        let host = HostController(displays: displays, media: media,
            cloudflareSettingsURL: scratch.appendingPathComponent("settings.json"),
            transfer: PlatformTransfer(pasteboard: pasteboard), directSettingsURL: SettingsStore.defaultURL)
        host.wakeDisplay = {}
        _ = host.media
        media.onSessionCountChanged = nil
        media.onAllSessionsClosed = nil
        addTeardownBlock {
            await MainActor.run {
                host.media.endDirectViewers()
                host.media.endCloudViewers()
                host.transfer.setWatching(false)
                pasteboard.releaseGlobally()
            }
            await host.waitForCancelledDisplayRestore()
        }
        return host
    }

    // MARK: - Upgrade auth + handshake order

    func testClientSendsHelloFirstThenAwaitsReady() async throws {
        // Contract: the Mac must send `hello` immediately after upgrade and
        // only enter `connected` after the worker's `ready`. The server
        // records the frame order; any deviation fails the expectation.
        let relay = makeRelay(
            config: makeConfig(),
            secret: "a".repeated(64),
            handler: { _ in CloudflareRelayResponse(status: 200, body: [:]) },
            statusProvider: { ["name": "Mac"] }
        )
        let helloSeen = expectation(description: "server received hello before ready")
        let pingSeen = expectation(description: "client heartbeat arrived after connected")
        let serving = try await server.expectHandshake(secret: "a".repeated(64)) { peer in
            // First inbound frame must be hello (the worker, by contract,
            // waits for hello before answering ready — this test is that
            // contract from the Mac side).
            let first = try await peer.receiveFrame()
            XCTAssertEqual(first["type"] as? String, "hello", "first frame from Mac must be hello")
            XCTAssertEqual(first["v"] as? Int, 2)
            XCTAssertNotNil(first["status"] as? [String: Any])
            helloSeen.fulfill()
            try await peer.sendFrame(["v": 2, "type": "ready"])
            // Connected phase: expect a heartbeat ping within the 20s
            // interval. Receiving it proves the client stayed connected.
            let second = try await peer.receiveFrame(matching: "ping")
            XCTAssertEqual(second["type"] as? String, "ping", "heartbeat ping expected after ready")
            pingSeen.fulfill()
            let state = await relay.state
            XCTAssertEqual(state.phase, .connected)
        }
        await relay.start()
        await fulfillment(of: [helloSeen, pingSeen], timeout: 10)
        // Only after ready may the state be connected.
        let state = await relay.state
        XCTAssertNotEqual(state.phase, .idle, "client ran the handshake")
        try await serving.value
        await relay.stop()
    }

    func testWorkerNeverSendsReadyAndClientStaysUnconnected() async throws {
        // If the worker never answers ready, the client must not report
        // connected; the bounded wait fails and the loop backs off.
        let relay = makeRelay(
            config: makeConfig(),
            secret: "b".repeated(64),
            handler: { _ in CloudflareRelayResponse(status: 200, body: [:]) },
            statusProvider: { [:] }
        )
        let serving = try await server.expectHandshake(secret: "b".repeated(64)) { peer in
            // Consume hello, never send ready, then drop the socket.
            _ = try await peer.receiveFrame()
            try await Task.sleep(nanoseconds: 200_000_000)
            peer.close()
        }
        await relay.start()
        // 15s ready-wait bounded → allow the failure to register.
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let state = await relay.state
        XCTAssertNotEqual(state.phase, .connected, "client must not be connected without ready")
        try await serving.value
        await relay.stop()
    }

    func testClientRejectsHandshakeWhenServerDeniesUpgrade() async throws {
        server.denyUpgrades = true
        let relay = makeRelay(
            config: makeConfig(),
            secret: "c".repeated(64),
            handler: { _ in CloudflareRelayResponse(status: 200, body: [:]) },
            statusProvider: { [:] }
        )
        let serving = try await server.expectHandshake(secret: "c".repeated(64)) { _ in
            XCTFail("Denied upgrade must not produce a WebSocket peer")
        }
        await relay.start()
        try await serving.value
        try await Task.sleep(nanoseconds: 50_000_000)
        let state = await relay.state
        XCTAssertNotEqual(state.phase, .connected, "401 upgrade must never become connected")
        try await serving.value
        await relay.stop()
    }

    func testWrongBearerSecretIsRejectedAtUpgrade() async throws {
        let relay = makeRelay(
            config: makeConfig(),
            secret: "d".repeated(64),
            handler: { _ in CloudflareRelayResponse(status: 200, body: [:]) },
            statusProvider: { [:] }
        )
        let serving = try await server.expectHandshake(secret: "a".repeated(64)) { peer in
            _ = try await peer.receiveFrame()
            peer.close()
        }
        await relay.start()
        try await Task.sleep(nanoseconds: 600_000_000)
        let state = await relay.state
        XCTAssertNotEqual(state.phase, .connected, "wrong secret must fail the upgrade")
        try await serving.value
        await relay.stop()
    }

    // MARK: - Request dispatch + whitelist

    func testRelayRoutesWhitelistedOfferAndReturnsResponse() async throws {
        let offerBody: [String: Any] = ["sdp": "v=0", "displayID": "main", "fps": 30, "audio": false]
        let answerSeen = expectation(description: "response frame with session id")
        let relay = makeRelay(
            config: makeConfig(),
            secret: "e".repeated(64),
            handler: { request in
                XCTAssertEqual(request.method, "POST")
                XCTAssertEqual(request.path, "/api/offer")
                XCTAssertEqual(request.viewerId, "viewer-1")
                return CloudflareRelayResponse(status: 200, body: ["sessionID": "s1", "sdp": "answer"])
            },
            statusProvider: { [:] }
        )
        let serving = try await server.expectHandshake(secret: "e".repeated(64)) { peer in
            _ = try await peer.receiveFrame() // hello
            try await peer.sendFrame(["v": 2, "type": "ready"])
            try await peer.sendFrame([
                "v": 2, "type": "request", "rid": "rid-1", "viewerId": "viewer-1",
                "method": "POST", "path": "/api/offer", "body": offerBody, "timeoutMs": 5000
            ])
            let response = try await peer.receiveFrame()
            XCTAssertEqual(response["type"] as? String, "response")
            XCTAssertEqual(response["rid"] as? String, "rid-1")
            XCTAssertEqual(response["status"] as? Int, 200)
            let body = try XCTUnwrap(response["body"] as? [String: Any])
            XCTAssertEqual(body["sessionID"] as? String, "s1")
            answerSeen.fulfill()
            peer.close()
        }
        await relay.start()
        await fulfillment(of: [answerSeen], timeout: 10)
        try await serving.value
        await relay.stop()
    }

    @MainActor
    func testRelayEnforcesMacSideWhitelistForHostRoutes() async throws {
        // End-to-end through CloudflareRelayRouter against a real
        // HostController: non-whitelisted paths 404 without touching host
        // routes. Deterministic IPv6 injection (empty) keeps the host
        // network-independent.
        let host = isolatedHost()
        host.cloudflareIPv6Provider = { [] }
        let allRejected = expectation(description: "all non-whitelisted paths answered 404")
        let relay = makeRelay(
            config: makeConfig(),
            secret: "f".repeated(64),
            handler: { request in
                await CloudflareRelayRouter.handle(request, host: host)
            },
            statusProvider: { [:] }
        )
        let badPaths = ["/api/status", "/api/clipboard", "/api/peers", "/api/sessions/x/unknown"]
        let rejectedCount = LockedCounter()
        let serving = try await server.expectHandshake(secret: "f".repeated(64)) { peer in
            _ = try await peer.receiveFrame() // hello
            try await peer.sendFrame(["v": 2, "type": "ready"])
            for (index, path) in badPaths.enumerated() {
                try await peer.sendFrame([
                    "v": 2, "type": "request", "rid": "r\(index)", "viewerId": "v",
                    "method": "POST", "path": path, "timeoutMs": 3000
                ])
            }
            for _ in badPaths {
                let response = try await peer.receiveFrame()
                XCTAssertEqual(response["type"] as? String, "response")
                XCTAssertEqual(response["status"] as? Int, 404, "non-whitelisted path must 404")
                rejectedCount.increment()
            }
            if rejectedCount.value == badPaths.count { allRejected.fulfill() }
            peer.close()
        }
        await relay.start()
        await fulfillment(of: [allRejected], timeout: 10)
        try await serving.value
        await relay.stop()
    }

    @MainActor
    private func grant(_ host: HostController, _ viewerId: String) -> CloudflareViewerLease {
        let lease = CloudflareViewerLease(expiresAt: Date().timeIntervalSince1970 * 1000 + 60_000, ttlMs: 60_000)
        XCTAssertTrue(host.media.installCloudLease(viewerId: viewerId, lease: lease))
        return lease
    }

    // MARK: - Deterministic no-GUA failure

    @MainActor
    func testCloudflareOfferFailsCleanlyWithoutIPv6OrIPv4Mapping() async throws {
        // Both sources are injected unavailable, but execute real negotiation
        // and registry cleanup. IPv6 absence alone no longer rejects an offer.
        let host = isolatedHost(noCandidates: true)
        host.cloudflareIPv6Provider = { [] }
        let lease = grant(host, "viewer-A")
        let request = CloudflareRelayRequest(
            rid: "r9", viewerId: "viewer-A", method: "POST", path: "/api/offer",
            body: ["sdp": CloudSampleSDP.text, "displayID": "fixture", "fps": 30, "audio": false], lease: lease
        )
        let response = await CloudflareRelayRouter.handle(request, host: host)
        XCTAssertEqual(response.status, 503)
        XCTAssertEqual(response.error, "Direct connection unavailable: no usable public IPv6; IPv4 gathering failed (DNS resolution failed). No relay is configured.")
        XCTAssertNil(response.body?["sessionID"])
        XCTAssertEqual(host.media.sessionCount, 0, "no media session may be created without candidates")
        await host.stopCloudflareRelayPublic()
    }

    // MARK: - Real session ownership

    @MainActor
    func testViewerSessionOwnershipEnforcedThroughRealSessions() async throws {
        // Creates a real media session owned by viewer-A (cloud path,
        // synthetic-but-negotiable candidates), then verifies viewer-B is
        // forbidden (403) while viewer-A may operate (stream update ok).
        let host = isolatedHost()
        host.cloudflareIPv6Provider = { ["2600:1700:1c00:8f00::42"] }
        defer { host.media.endDirectViewers() }
        let displayID = "fixture"
        let payload: [String: Any] = [
            "sdp": CloudSampleSDP.text,
            "displayID": displayID,
            "fps": 60,
            "audio": false,
            "showCursor": false
        ]
        let leaseA = grant(host, "viewer-A")
        let createA = CloudflareRelayRequest(
            rid: "r-create", viewerId: "viewer-A", method: "POST",
            path: "/api/offer", body: payload, lease: leaseA
        )
        let responseA = await CloudflareRelayRouter.handle(createA, host: host)
        XCTAssertEqual(responseA.status, 200)
        let sessionID = try XCTUnwrap(responseA.body?["sessionID"] as? String)
        XCTAssertEqual(host.media.sessionCount, 1)

        // viewer-B tries to update A's session → 403 (identity travels on
        // the request; no ambient scope to cross).
        let streamBody = try JSONSerialization.data(withJSONObject: ["fps": 30])
        let reqB = HostRequest(
            method: "POST", path: "/api/sessions/\(sessionID)/stream",
            body: streamBody, local: false, direct: false, directToken: nil,
            clientIP: nil, hostHeader: nil, cloudViewer: "viewer-B"
        )
        let respB = await host.handle(reqB)
        XCTAssertEqual(respB.status, 403, "viewer-B must be forbidden from A's session")

        // viewer-A updates their own session → accepted.
        let reqA = HostRequest(
            method: "POST", path: "/api/sessions/\(sessionID)/stream",
            body: streamBody, local: false, direct: false, directToken: nil,
            clientIP: nil, hostHeader: nil, cloudViewer: "viewer-A"
        )
        XCTAssertNoThrow(try host.authorizeSessionAccess(reqA, sessionID: sessionID))
        let deleted = await CloudflareRelayRouter.handle(CloudflareRelayRequest(
            rid: "owner-delete", viewerId: "viewer-A", method: "DELETE",
            path: "/api/sessions/\(sessionID)", body: nil, lease: leaseA), host: host)
        XCTAssertEqual(deleted.status, 200)
        XCTAssertEqual(host.media.sessionCount, 0)
        await host.waitForCancelledDisplayRestore()
    }

    @MainActor
    func testConcurrentViewersDoNotBleedIdentity() async throws {
        // Identity is an explicit request field: run two offers
        // concurrently with an await barrier inside the media path and
        // verify each response is attributed to its own viewer's session.
        let host = isolatedHost()
        host.cloudflareIPv6Provider = { ["2600:1700:1c00:8f00::42"] }
        defer { host.media.endDirectViewers() }
        let displayID = "fixture"
        func offer(_ viewer: String) async -> CloudflareRelayResponse {
            let payload: [String: Any] = [
                "sdp": CloudSampleSDP.text, "displayID": displayID,
                "fps": 60, "audio": false, "showCursor": false
            ]
            return await CloudflareRelayRouter.handle(
                CloudflareRelayRequest(rid: "r-\(viewer)", viewerId: viewer, method: "POST", path: "/api/offer", body: payload, lease: grant(host, viewer)),
                host: host
            )
        }
        // Interleave: A starts, awaits internally (media negotiation has
        // real await points), B starts while A is in flight.
        async let a = offer("viewer-A")
        async let b = offer("viewer-B")
        let (respA, respB) = await (a, b)
        XCTAssertEqual(respA.status, 200)
        XCTAssertEqual(respB.status, 200)
        let idA = try XCTUnwrap(respA.body?["sessionID"] as? String)
        let idB = try XCTUnwrap(respB.body?["sessionID"] as? String)
        XCTAssertNotEqual(idA, idB, "concurrent viewers get distinct sessions")
        // B cannot touch A's session, A cannot touch B's — even though
        // both dispatches interleaved on the MainActor across awaits.
        let body = try JSONSerialization.data(withJSONObject: ["fps": 30])
        async let respBA = host.handle(HostRequest(
            method: "POST", path: "/api/sessions/\(idA)/stream", body: body,
            local: false, direct: false, directToken: nil, clientIP: nil,
            hostHeader: nil, cloudViewer: "viewer-B"))
        async let respAB = host.handle(HostRequest(
            method: "POST", path: "/api/sessions/\(idB)/stream", body: body,
            local: false, direct: false, directToken: nil, clientIP: nil,
            hostHeader: nil, cloudViewer: "viewer-A"))
        async let native = host.handle(HostRequest(
            method: "POST", path: "/api/sessions/\(idA)/stream", body: body,
            local: false, direct: true, directToken: nil, clientIP: "192.0.2.10",
            hostHeader: nil))
        let (ba, ab, ordinary) = await (respBA, respAB, native)
        XCTAssertEqual(ba.status, 403, "B must be fenced out of A's session")
        XCTAssertEqual(ab.status, 403, "A must be fenced out of B's session")
        XCTAssertEqual(ordinary.status, 403, "non-cloud identity cannot inherit a cloud viewer")
    }

    // MARK: - Timeout

    func testRequestHandlerTimeoutYields504() async throws {
        let timeoutSeen = expectation(description: "504 response for hung handler")
        let relay = makeRelay(
            config: makeConfig(),
            secret: "a".repeated(64),
            handler: { _ in
                // Simulate a hung host route: exceeds the frame timeout.
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                return CloudflareRelayResponse(status: 200, body: [:])
            },
            statusProvider: { [:] }
        )
        let serving = try await server.expectHandshake(secret: "a".repeated(64)) { peer in
            _ = try await peer.receiveFrame() // hello
            try await peer.sendFrame(["v": 2, "type": "ready"])
            try await peer.sendFrame([
                "v": 2, "type": "request", "rid": "slow", "viewerId": "v",
                "method": "POST", "path": "/api/offer", "timeoutMs": 300
            ])
            let response = try await peer.receiveFrame(timeoutMs: 10_000)
            XCTAssertEqual(response["type"] as? String, "response")
            XCTAssertEqual(response["rid"] as? String, "slow")
            XCTAssertEqual(response["status"] as? Int, 504)
            timeoutSeen.fulfill()
            peer.close()
        }
        await relay.start()
        await fulfillment(of: [timeoutSeen], timeout: 15)
        try await serving.value
        await relay.stop()
    }

    // MARK: - Disconnect cleanup

    func testInFlightHandlersCancelledOnDisconnect() async throws {
        final class CancellationProbe: @unchecked Sendable {
            var cancelled = false
            let lock = NSLock()
        }
        let probe = CancellationProbe()
        let handlerStarted = RelayGate()
        let cancelledSeen = expectation(description: "in-flight handler observed cancellation")
        let relay = makeRelay(
            config: makeConfig(),
            secret: "b".repeated(64),
            handler: { _ in
                await handlerStarted.open()
                do {
                    try await Task.sleep(nanoseconds: 60_000_000_000)
                    return CloudflareRelayResponse(status: 200, body: [:])
                } catch {
                    probe.lock.withLock { probe.cancelled = true }
                    cancelledSeen.fulfill()
                    return CloudflareRelayResponse(status: 500, error: "cancelled")
                }
            },
            statusProvider: { [:] }
        )
        let serving = try await server.expectHandshake(secret: "b".repeated(64)) { peer in
            _ = try await peer.receiveFrame() // hello
            try await peer.sendFrame(["v": 2, "type": "ready"])
            try await peer.sendFrame([
                "v": 2, "type": "request", "rid": "stuck", "viewerId": "v",
                "method": "POST", "path": "/api/offer", "timeoutMs": 30_000
            ])
            await handlerStarted.wait()
            peer.close()
        }
        await relay.start()
        await fulfillment(of: [cancelledSeen], timeout: 10)
        let cancelled = probe.lock.withLock { probe.cancelled }
        XCTAssertTrue(cancelled, "in-flight handler must observe cancellation")
        try await serving.value
        await relay.stop()
    }

    func testClientEnforcesEightInFlightAndReleasesEveryHandler() async throws {
        let cancelled = expectation(description: "all eight handlers cancelled")
        cancelled.expectedFulfillmentCount = 8
        let started = LockedCounter()
        let relay = makeRelay(config: makeConfig(), secret: "a".repeated(64), handler: { _ in
            started.increment()
            do { try await Task.sleep(nanoseconds: 60_000_000_000) }
            catch { cancelled.fulfill(); throw error }
            return .init(status: 200)
        }, statusProvider: { [:] })
        let serving = try await server.expectHandshake(secret: "a".repeated(64)) { peer in
            _ = try await peer.receiveFrame()
            try await peer.sendFrame(["v": 2, "type": "ready"])
            for index in 0..<9 {
                try await peer.sendFrame(["v": 2, "type": "request", "rid": "cap-\(index)",
                    "viewerId": "v", "method": "POST", "path": "/api/offer", "timeoutMs": 30_000])
            }
            let busy = try await peer.receiveFrame(matching: "error")
            XCTAssertEqual(busy["rid"] as? String, "cap-8")
            XCTAssertEqual(busy["code"] as? String, "busy")
            try await eventually("Eight handlers were not dispatched") { started.value == 8 }
            peer.close()
        }
        await relay.start()
        try await serving.value
        await fulfillment(of: [cancelled], timeout: 5)
        await relay.stop()
        let remaining = await relay.activeRequestCount
        XCTAssertEqual(remaining, 0)
        XCTAssertEqual(started.value, 8)
    }

    func testOldCancelledHandlerCannotRemoveOrAnswerNewConnectionRequest() async throws {
        let oldBlocked = expectation(description: "old handler blocked after cancellation")
        let oldStarted = expectation(description: "old handler started")
        let newStarted = expectation(description: "new handler started")
        let oldGate = RelayGate()
        let newGate = RelayGate()
        let oldPeerGate = RelayGate()
        let oldFinished = LockedCounter()
        let relay = makeRelay(config: makeConfig(), secret: "a".repeated(64), handler: { request in
            if request.body?["old"] as? Bool == true {
                oldStarted.fulfill()
                do { try await Task.sleep(nanoseconds: 60_000_000_000) }
                catch { oldBlocked.fulfill() }
                // Intentionally late cleanup from the cancelled epoch.
                await oldGate.wait()
                oldFinished.increment()
                return .init(status: 200, body: ["epoch": "old"])
            }
            newStarted.fulfill()
            await newGate.wait()
            return .init(status: 200, body: ["epoch": "new"])
        }, statusProvider: { [:] })
        let first = try await server.expectHandshake(secret: "a".repeated(64)) { peer in
            _ = try await peer.receiveFrame()
            try await peer.sendFrame(["v": 2, "type": "ready"])
            try await peer.sendFrame(["v": 2, "type": "request", "rid": "reused", "viewerId": "v",
                "method": "POST", "path": "/api/offer", "timeoutMs": 30_000, "body": ["old": true]])
            await oldPeerGate.wait()
        }
        await relay.start()
        await fulfillment(of: [oldStarted], timeout: 5)
        await relay.stop()
        await fulfillment(of: [oldBlocked], timeout: 5)
        await oldPeerGate.open()
        try await first.value
        let second = try await server.expectHandshake(secret: "a".repeated(64)) { peer in
            _ = try await peer.receiveFrame()
            try await peer.sendFrame(["v": 2, "type": "ready"])
            try await peer.sendFrame(["v": 2, "type": "request", "rid": "reused", "viewerId": "v",
                "method": "POST", "path": "/api/offer", "timeoutMs": 30_000])
            let response = try await peer.receiveFrame(matching: "response")
            XCTAssertEqual(response["rid"] as? String, "reused")
            XCTAssertEqual((response["body"] as? [String: Any])?["epoch"] as? String, "new")
        }
        await relay.start()
        await fulfillment(of: [newStarted], timeout: 5)
        await oldGate.open()
        try await eventually("Old handler did not finish its late callback") { oldFinished.value == 1 }
        let active = await relay.activeRequestCount
        XCTAssertEqual(active, 1, "old epoch must not remove the new rid")
        await newGate.open()
        try await second.value
        await relay.stop()
    }

    @MainActor
    func testLocalConfigurationErrorsAreHTTPFailuresAndDoNotPersist() async throws {
        let host = isolatedHost()
        for url in ["not a url", "https://user:password@example.com", "https://example.com"] {
            let response = await host.handle(HostRequest(method: "POST", path: "/api/cloudflare",
                body: try JSONSerialization.data(withJSONObject: ["enabled": true, "workerURL": url]),
                local: true, direct: false, directToken: nil, clientIP: "127.0.0.1", hostHeader: nil))
            XCTAssertEqual(response.status, 400)
            XCTAssertEqual(host.cloudflareConfig, .disabled)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.appendingPathComponent("settings.json").path))
        let denied = await host.handle(HostRequest(method: "POST", path: "/api/cloudflare", body: Data("{}".utf8),
            local: false, direct: false, directToken: nil, clientIP: "192.0.2.1", hostHeader: nil))
        XCTAssertEqual(denied.status, 403)
    }

    // MARK: - Offline default + payload hygiene

    @MainActor
    func testRelayDoesNotStartWhenDisabledOrUnconfigured() async throws {
        let host = isolatedHost()
        host.cloudflareConfig = .disabled
        await host.startCloudflareIfConfigured()
        let state = await host.cloudflareConnectionState
        XCTAssertEqual(state.phase, .idle, "disabled mode must not start the relay")

        do {
            try await host.updateCloudflare(enabled: true, workerURL: "not a url")
            XCTFail("Invalid configuration must throw")
        } catch { }
        let stateBad = await host.cloudflareConnectionState
        XCTAssertEqual(stateBad.phase, .idle, "invalid config must not start the relay")
        XCTAssertNotNil(host.cloudflareError)

        await host.stopCloudflareRelayPublic()
    }

    @MainActor
    func testRelayStatusPayloadHasNoSecrets() async throws {
        let host = isolatedHost()
        host.cloudflareConfig = CloudflareRelayConfig(enabled: true, workerURL: "https://w.example.dev")
        let payload = await host.cloudflareStatusPayload()
        let serialized = String(data: try JSONSerialization.data(withJSONObject: payload), encoding: .utf8) ?? ""
        XCTAssertFalse(serialized.lowercased().contains("secret"))
        XCTAssertFalse(serialized.lowercased().contains("authorization"))
        XCTAssertEqual(payload["workerURL"] as? String, "https://w.example.dev")
        let snapshot = host.cloudflareStatusSnapshot()
        XCTAssertNil(snapshot["url"])
        XCTAssertNil(snapshot["direct"])
        XCTAssertNil(snapshot["lan"])
        await host.stopCloudflareRelayPublic()
    }
}

// MARK: - Helpers

final class LockedCounter: @unchecked Sendable {
    private var value_ = 0
    private let lock = NSLock()
    var value: Int {
        lock.lock(); defer { lock.unlock() }
        return value_
    }
    func increment() {
        lock.lock(); value_ += 1; lock.unlock()
    }
}

private extension String {
    func repeated(_ n: Int) -> String {
        String(repeating: self, count: n)
    }
}

/// A minimal but complete browser-style offer SDP for creating real media
/// sessions in tests (same shape as SessionOwnershipTests' sample).
enum CloudSampleSDP {
    static let text = [
        "v=0",
        "o=- 123456789 2 IN IP4 127.0.0.1",
        "s=-",
        "t=0 0",
        "a=group:BUNDLE 0 1",
        "m=video 9 UDP/TLS/RTP/SAVPF 102",
        "c=IN IP4 0.0.0.0",
        "a=rtcp:9 IN IP4 0.0.0.0",
        "a=candidate:1 1 udp 2122260223 127.0.0.1 54321 typ host generation 0",
        "a=ice-ufrag:remufrag",
        "a=ice-pwd:remotepassword1234567890",
        "a=fingerprint:sha-256 11:22:33:44:55:66:77:88:99:AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99:AA:BB:CC:DD:EE:FF:00",
        "a=setup:actpass",
        "a=mid:0",
        "a=recvonly",
        "a=rtcp-mux",
        "a=rtpmap:102 H264/90000",
        "a=fmtp:102 level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f",
        "m=application 9 UDP/DTLS/SCTP webrtc-datachannel",
        "c=IN IP4 0.0.0.0",
        "a=mid:1",
        "a=sctp-port:5000",
        ""
    ].joined(separator: "\r\n")
}

// MARK: - Loopback WebSocket server (test-only)

/// A minimal RFC6455 server on 127.0.0.1. Upgrade carries an optional
/// Bearer-secret check (reject → HTTP 401 before upgrade); frames after
/// that are JSON text frames. `expectHandshake` accepts one connection
/// asynchronously; server-side errors are surfaced to the owning test via
/// `recordFailure`.
final class LocalWSSServer: @unchecked Sendable {
    private var listener: NWListener?
    private var connections: [NWConnection] = []
    private let lock = NSLock()
    private(set) var port: UInt16 = 0
    var denyUpgrades = false
    /// Set by expectHandshake to fail the test when the server side errors.
    var onServerError: (@Sendable (String) -> Void)?

    func start() async throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: params, on: .any)
        self.listener = listener
        let readySignal = ReadySignal()
        listener.newConnectionHandler = { [weak self] connection in
            self?.register(connection)
        }
        listener.stateUpdateHandler = { state in
            if case .ready = state {
                readySignal.signal()
            }
        }
        listener.start(queue: .global(qos: .userInitiated))
        try await readySignal.wait(timeout: 5)
        port = listener.port?.rawValue ?? 0
    }

    func stop() async {
        listener?.cancel()
        lock.lock()
        let conns = connections
        connections.removeAll()
        lock.unlock()
        for conn in conns { conn.cancel() }
    }

    /// Accepts one connection asynchronously (waits for the client's TCP
    /// connect to arrive, bounded), performs the Bearer-secret handshake,
    /// then runs the peer body. Server-side errors fail the test.
    func expectHandshake(
        secret: String,
        run body: @escaping @Sendable (WSSPeer) async throws -> Void
    ) async throws -> Task<Void, Error> {
        let deny = denyUpgrades
        let fail: @Sendable (String) -> Void = { [weak self] message in
            self?.onServerError?(message)
        }
        return Task { [weak self] in
            guard let self else { throw CancellationError() }
            guard let accepted = await self.awaitConnection() else {
                throw CocoaError(.userActivityConnectionUnavailable)
            }
            do {
                let peer = try await Self.handshake(
                    connection: accepted, expectedSecret: secret, deny: deny)
                if let peer { try await body(peer) }
            } catch {
                fail("test server error: \(error)")
                throw error
            }
            accepted.cancel()
        }
    }

    private func awaitConnection() async -> NWConnection? {
        for _ in 0..<500 {
            lock.lock()
            if !connections.isEmpty {
                let connection = connections.removeFirst()
                lock.unlock()
                return connection
            }
            lock.unlock()
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return nil
    }

    private func register(_ connection: NWConnection) {
        lock.lock()
        connections.append(connection)
        lock.unlock()
        connection.start(queue: .global(qos: .userInitiated))
    }

    private struct HTTPRequestInfo {
        var path: String
        var headers: [String: String]
    }

    private static func handshake(
        connection: NWConnection,
        expectedSecret: String,
        deny: Bool
    ) async throws -> WSSPeer? {
        let request = try await receiveHTTPRequest(connection)
        guard request.path == "/api/relay/host" else {
            try await sendHTTP(connection, status: 404)
            throw CocoaError(.fileNoSuchFile)
        }
        let auth = request.headers["authorization"] ?? ""
        guard auth == "Bearer \(expectedSecret)" else {
            try await sendHTTP(connection, status: 401)
            return nil
        }
        if deny {
            try await sendHTTP(connection, status: 401)
            return nil
        }
        try await sendHTTPAccept(connection, key: request.headers["sec-websocket-key"] ?? "")
        return WSSPeer(connection: connection)
    }

    // MARK: HTTP/wire primitives on NWConnection

    private static func send(_ connection: NWConnection, _ data: Data) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            })
        }
    }

    private static func receiveHTTPRequest(_ connection: NWConnection) async throws -> HTTPRequestInfo {
        var buffer = Data()
        while true {
            let chunk = try await connection.receiveOnce()
            if chunk.isEmpty && buffer.isEmpty {
                throw CocoaError(.fileReadCorruptFile)
            }
            buffer.append(chunk)
            if let range = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<range.lowerBound], as: UTF8.self)
                let lines = head.components(separatedBy: "\r\n")
                let requestLine = lines.first ?? ""
                let parts = requestLine.split(separator: " ")
                var headers: [String: String] = [:]
                for line in lines.dropFirst() {
                    if let colon = line.firstIndex(of: ":") {
                        headers[String(line[..<colon]).lowercased()] =
                            line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    }
                }
                return HTTPRequestInfo(
                    path: parts.count > 1 ? String(parts[1]) : "/",
                    headers: headers
                )
            }
        }
    }

    private static func sendHTTP(_ connection: NWConnection, status: Int) async throws {
        let response = "HTTP/1.1 \(status) x\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        try await send(connection, Data(response.utf8))
    }

    /// RFC 6455 accept key: SHA-1(key + magic GUID), base64 (standard
    /// CryptoKit Insecure.SHA1).
    private static func sendHTTPAccept(_ connection: NWConnection, key: String) async throws {
        let magic = key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        let digest = Insecure.SHA1.hash(data: Data(magic.utf8))
        let acceptKey = Data(digest).base64EncodedString()
        let response = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(acceptKey)\r\n\r\n"
        try await send(connection, Data(response.utf8))
    }
}

private final class ReadySignal: @unchecked Sendable {
    private let semaphore = DispatchSemaphore(value: 0)
    func signal() { semaphore.signal() }
    func wait(timeout seconds: Int) async throws {
        let result = semaphore.wait(timeout: .now() + .seconds(seconds))
        if result == .timedOut {
            throw CocoaError(.userActivityConnectionUnavailable)
        }
    }
}

// MARK: - WSS Peer (server side of the test socket)

/// Server-side peer for one accepted WebSocket connection: JSON text
/// frames only (the protocol carries only those).
final class WSSPeer: @unchecked Sendable {
    private let connection: NWConnection
    private var receiveBuffer = Data()

    init(connection: NWConnection) {
        self.connection = connection
    }

    func receiveFrame(timeoutMs: Int = 5_000, matching type: String? = nil) async throws -> [String: Any] {
        try await withTimeoutThrowing(milliseconds: timeoutMs, deadlineMessage: "Peer frame timeout") {
            try await withTaskCancellationHandler {
                while true {
                    let data = try await self.receiveMessage()
                    let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                    if let type {
                        if dict["type"] as? String == type { return dict }
                    } else if !["ping", "pong", "status"].contains(dict["type"] as? String ?? "") {
                        return dict
                    }
                }
            } onCancel: { self.connection.cancel() }
        }
    }

    func sendFrame(_ dict: [String: Any]) async throws {
        if dict["type"] as? String == "request", let viewerId = dict["viewerId"] as? String {
            try await sendFrame(["v": 2, "type": "viewer-lease", "viewerId": viewerId,
                "expiresAt": Date().timeIntervalSince1970 * 1000 + 60_000, "ttlMs": 60_000])
        }
        let payload = try JSONSerialization.data(withJSONObject: dict)
        var frame: [UInt8] = []
        frame.append(0x81) // FIN + text
        let length = payload.count
        if length < 126 {
            frame.append(UInt8(length))
        } else if length <= 0xFFFF {
            frame.append(126)
            frame.append(UInt8(length >> 8))
            frame.append(UInt8(length & 0xFF))
        } else {
            frame.append(127)
            for shift in stride(from: 56, through: 0, by: -8) {
                frame.append(UInt8((length >> shift) & 0xFF))
            }
        }
        frame.append(contentsOf: payload)
        try await connection.send(Data(frame))
    }

    func close() {
        connection.cancel()
    }

    private func receiveMessage() async throws -> Data {
        while true {
            if let frame = try parseFrame() { return frame }
            let chunk = try await connection.receiveOnce()
            receiveBuffer.append(chunk)
        }
    }

    private func parseFrame() throws -> Data? {
        let buffer = receiveBuffer
        guard buffer.count >= 2 else { return nil }
        let bytes = [UInt8](buffer)
        let opcode = bytes[0] & 0x0F
        let masked = (bytes[1] & 0x80) != 0
        var length = Int(bytes[1] & 0x7F)
        var offset = 2
        if length == 126 {
            guard buffer.count >= 4 else { return nil }
            length = Int(bytes[2]) << 8 | Int(bytes[3])
            offset = 4
        } else if length == 127 {
            guard buffer.count >= 10 else { return nil }
            length = 0
            for i in 2..<10 { length = length << 8 | Int(bytes[i]) }
            offset = 10
        }
        let maskLength = masked ? 4 : 0
        guard buffer.count >= offset + maskLength + length else { return nil }
        var mask: [UInt8] = []
        if masked {
            mask = Array(bytes[offset..<(offset + 4)])
        }
        var payload = Array(bytes[(offset + maskLength)..<(offset + maskLength + length)])
        if masked {
            for i in 0..<payload.count {
                payload[i] ^= mask[i % 4]
            }
        }
        receiveBuffer = Data(bytes[(offset + maskLength + length)...])
        if opcode == 0x8 {
            throw CocoaError(.fileNoSuchFile) // close frame
        }
        if opcode == 0x9 || opcode == 0xA {
            return nil // control frames: skip, keep reading
        }
        return Data(payload)
    }
}

private extension NWConnection {
    func receiveOnce() async throws -> Data {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            receive(minimumIncompleteLength: 1, maximumLength: 512 * 1024) { data, _, complete, error in
                if let error {
                    cont.resume(throwing: error)
                } else if complete && (data?.isEmpty ?? true) {
                    cont.resume(throwing: CocoaError(.fileReadCorruptFile))
                } else {
                    cont.resume(returning: data ?? Data())
                }
            }
        }
    }

    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            send(content: data, completion: .contentProcessed { error in
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            })
        }
    }
}

/// A deterministic async gate; the epoch test deliberately waits despite cancellation.
private actor RelayGate {
    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if opened { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func open() {
        opened = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}
