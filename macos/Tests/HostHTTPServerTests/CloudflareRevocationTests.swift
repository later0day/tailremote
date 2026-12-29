import AppKit
import Darwin
import Foundation
import os
import XCTest
@testable import TailRemote

/// Production Worker/DO + real Swift WSS client + real MediaEngine registry,
/// TailRTCSession and input lifetime. Only SDP/capture negotiation is isolated
/// from user permissions. The viewer never closes its RTC to make these pass.
final class CloudflareRevocationTests: XCTestCase {
    @MainActor
    func testRequestCancellationAndTimeoutPreserveLeaseAndOtherViewers() async throws {
        for timeout in [false, true] {
            let f = try await fixture()
            let a = try await f.login(), b = try await f.login()
            let aid = try await f.offer(a.cookie), bid = try await f.offer(b.cookie)
            let originals = f.recorder.transports
            f.recorder.pauseNegotiation = true
            f.recorder.negotiationFinished = false
            if timeout { try await f.control("request-deadline?ms=150") }
            let pending = Task { try await f.request("api/relay/offer", method: "POST", body: f.offerBody, cookie: a.cookie) }
            try await f.eventually { f.recorder.continuation != nil && f.host.media.sessionCount == 3 }
            let cancelled = try XCTUnwrap(f.recorder.transports.last)
            let input = try XCTUnwrap(cancelled.inputSession)
            if !timeout { try await f.control("cancel-request?viewerId=" + a.id) }
            let result = try await pending.value
            XCTAssertEqual(result.0, timeout ? 504 : 499)
            XCTAssertNil(result.1["sdp"])
            // Do not release the noncooperative negotiation yet: cancellation
            // must already have destroyed only its own real transport/input.
            try await f.eventually { cancelled.rtc == nil && f.host.media.sessionCount == 2 }
            XCTAssertTrue(input.stopped)
            XCTAssertTrue(originals.allSatisfy { $0.rtc != nil })
            // Real WSS renewal after cancellation previously killed the socket.
            let status = try await f.request("api/relay/host-status", cookie: a.cookie)
            XCTAssertEqual(status.0, 200)
            try await f.control("lease?viewerId=" + a.id + "&ttlMs=60000")
            f.recorder.resume()
            try await f.eventually { f.recorder.negotiationFinished }
            f.recorder.pauseNegotiation = false
            _ = try await f.offer(a.cookie) // fences out a dropped/reconnecting WSS
            let state = await f.relay.state
            XCTAssertEqual(state.phase, .connected)
            XCTAssertEqual(f.host.media.sessionAccess(sessionID: aid, callerIP: "cf:" + a.id, direct: true), .allowed)
            XCTAssertEqual(f.host.media.sessionAccess(sessionID: bid, callerIP: "cf:" + b.id, direct: true), .allowed)
            XCTAssertEqual(f.host.media.sessionCount, 3)
            await f.stop()
        }
    }

    @MainActor
    func testNativeRouterReservesEightSessionsAndKeepsOtherOwner() async throws {
        let f = try await fixture()
        let lease = CloudflareViewerLease(expiresAt: Date().timeIntervalSince1970 * 1000 + 60_000, ttlMs: 60_000)
        XCTAssertTrue(f.host.media.installCloudLease(viewerId: "native-cap", lease: lease))
        for index in 0..<7 {
            let result = await CloudflareRelayRouter.handle(.init(rid: "cap-\(index)", viewerId: "native-cap",
                method: "POST", path: "/api/offer", body: f.offerBody, lease: lease), host: f.host)
            XCTAssertEqual(result.status, 200)
        }
        f.recorder.pauseNegotiation = true
        let pending = Task { await CloudflareRelayRouter.handle(.init(rid: "cap-pending", viewerId: "native-cap",
            method: "POST", path: "/api/offer", body: f.offerBody, lease: lease), host: f.host) }
        try await f.eventually { f.recorder.continuation != nil && f.host.media.sessionCount == 8 }
        let ninth = await CloudflareRelayRouter.handle(.init(rid: "cap-nine", viewerId: "native-cap",
            method: "POST", path: "/api/offer", body: f.offerBody, lease: lease), host: f.host)
        XCTAssertEqual(ninth.status, 429, "pending native transport occupies its slot")
        f.recorder.pauseNegotiation = false
        f.recorder.resume()
        let eighth = await pending.value
        XCTAssertEqual(eighth.status, 200)
        XCTAssertEqual(f.host.media.sessionCount, 8)
        XCTAssertEqual(f.recorder.transports.count, 8, "ninth offer never allocates a native RTC")
        let b = try await f.login()
        _ = try await f.offer(b.cookie)
        XCTAssertEqual(f.host.media.sessionCount, 9)
    }

    @MainActor
    func testClientOwnDeadlineCancelsRealRouterWithoutRevokingViewer() async throws {
        let f = try await fixture()
        let a = try await f.login(), b = try await f.login()
        _ = try await f.offer(a.cookie); _ = try await f.offer(b.cookie)
        f.recorder.pauseNegotiation = true
        f.recorder.negotiationFinished = false
        // Worker still waits 30s; only the genuine Swift deadline fires.
        try await f.control("host-deadline?ms=150")
        let pending = Task { try await f.request("api/relay/offer", method: "POST", body: f.offerBody, cookie: a.cookie) }
        try await f.eventually { f.recorder.continuation != nil && f.host.media.sessionCount == 3 }
        let cancelled = try XCTUnwrap(f.recorder.transports.last)
        try await f.eventually { cancelled.rtc == nil && f.host.media.sessionCount == 2 }
        try await f.control("lease?viewerId=" + a.id + "&ttlMs=60000")
        f.recorder.resume()
        let result = try await pending.value
        XCTAssertEqual(result.0, 504)
        XCTAssertNil(result.1["sdp"])
        f.recorder.pauseNegotiation = false
        _ = try await f.offer(a.cookie)
        _ = try await f.offer(b.cookie)
        let state = await f.relay.state
        XCTAssertEqual(state.phase, .connected)
        XCTAssertEqual(f.host.media.sessionCount, 4)
    }

    @MainActor
    private func fixture() async throws -> RevocationFixture {
        let fixture = try await RevocationFixture.start()
        addTeardownBlock { await fixture.stop() }
        return fixture
    }

    @MainActor
    func testLogoutClosesOnlyOwnerTransportAndDrainsInputBeforeAcknowledgement() async throws {
        let f = try await fixture()
        let a = try await f.login(), b = try await f.login()
        let aid = try await f.offer(a.cookie), bid = try await f.offer(b.cookie)
        let transport = try XCTUnwrap(f.recorder.transports.first)
        let input = try XCTUnwrap(transport.inputSession)
        XCTAssertEqual(f.host.media.sessionCount, 2)
        let out = try await f.request("api/relay/logout", method: "POST", body: [:], cookie: a.cookie)
        XCTAssertEqual(out.0, 200, "200 requires a matching Mac cleanup acknowledgement")
        XCTAssertNil(transport.rtc)
        XCTAssertNil(transport.inputSession)
        XCTAssertTrue(input.stopped)
        XCTAssertEqual(f.host.media.sessionAccess(sessionID: aid, callerIP: "cf:" + a.id, direct: true), .notFound)
        XCTAssertEqual(f.host.media.sessionAccess(sessionID: bid, callerIP: "cf:" + b.id, direct: true), .allowed)
        XCTAssertEqual(f.host.media.sessionCount, 1)
        let stale = try await f.request("api/relay/host-status", cookie: a.cookie)
        XCTAssertEqual(stale.0, 401)
    }

    @MainActor
    func testCookieTTLExpiryClosesOwnerWithoutViewerClosingRTC() async throws {
        let f = try await fixture()
        let a = try await f.login(), b = try await f.login()
        _ = try await f.offer(a.cookie); let bid = try await f.offer(b.cookie)
        let transport = try XCTUnwrap(f.recorder.transports.first)
        let input = try XCTUnwrap(transport.inputSession)
        try await f.control("expire?viewerId=" + a.id)
        XCTAssertNil(transport.rtc)
        XCTAssertTrue(input.stopped)
        XCTAssertEqual(f.host.media.sessionCount, 1)
        XCTAssertEqual(f.host.media.sessionAccess(sessionID: bid, callerIP: "cf:" + b.id, direct: true), .allowed)
        let stale = try await f.request("api/relay/host-status", cookie: a.cookie)
        XCTAssertEqual(stale.0, 401)
    }

    @MainActor
    func testLoginEvictionClosesEvictedViewerAndPreservesOtherViewer() async throws {
        let f = try await fixture()
        let a = try await f.login(), b = try await f.login()
        _ = try await f.offer(a.cookie); let bid = try await f.offer(b.cookie)
        let transport = try XCTUnwrap(f.recorder.transports.first)
        let input = try XCTUnwrap(transport.inputSession)
        _ = try await f.login() // cap is two; A is the oldest
        XCTAssertNil(transport.rtc)
        XCTAssertTrue(input.stopped)
        XCTAssertEqual(f.host.media.sessionCount, 1)
        XCTAssertEqual(f.host.media.sessionAccess(sessionID: bid, callerIP: "cf:" + b.id, direct: true), .allowed)
    }

    @MainActor
    func testLostRevocationOrRenewalCannotOutliveLocalLease() async throws {
        let f = try await fixture()
        let a = try await f.login(), b = try await f.login()
        _ = try await f.offer(a.cookie); let bid = try await f.offer(b.cookie)
        let transport = try XCTUnwrap(f.recorder.transports.first)
        let input = try XCTUnwrap(transport.inputSession)
        // Authenticated real WSS lease with a shortened test deadline. No
        // revoke frame or viewer RTC close occurs, and the host stays up.
        try await f.control("short-lease?viewerId=" + a.id + "&ttlMs=100")
        try await f.eventually { f.host.media.sessionCount == 1 }
        XCTAssertNil(transport.rtc)
        XCTAssertTrue(input.stopped)
        XCTAssertEqual(f.host.media.sessionAccess(sessionID: bid, callerIP: "cf:" + b.id, direct: true), .allowed)
        let state = await f.relay.state
        XCTAssertEqual(state.phase, .connected)
    }

    @MainActor
    func testCleanupFailureDoesNotAckAndDisconnectClosesAllCloudTransports() async throws {
        let f = try await fixture()
        let a = try await f.login()
        _ = try await f.offer(a.cookie)
        let transport = try XCTUnwrap(f.recorder.transports.first)
        let input = try XCTUnwrap(transport.inputSession)
        f.recorder.failRevocation = true
        let out = try await f.request("api/relay/logout", method: "POST", body: [:], cookie: a.cookie)
        XCTAssertEqual(out.0, 503, "unconfirmed cleanup must never report success")
        try await f.eventually { f.host.media.sessionCount == 0 }
        XCTAssertNil(transport.rtc)
        XCTAssertTrue(input.stopped)
    }

    @MainActor
    func testHostDisconnectClosesRegistryTransportAndInput() async throws {
        let f = try await fixture()
        let a = try await f.login()
        _ = try await f.offer(a.cookie)
        let transport = try XCTUnwrap(f.recorder.transports.first)
        let input = try XCTUnwrap(transport.inputSession)
        try await f.control("disconnect")
        try await f.eventually { f.host.media.sessionCount == 0 }
        XCTAssertNil(transport.rtc)
        XCTAssertTrue(input.stopped)
    }

    @MainActor
    func testLateNoncooperativeNegotiationCannotRestoreRevokedSessionOrReturnSDP() async throws {
        let f = try await fixture()
        let a = try await f.login()
        f.recorder.pauseNegotiation = true
        let pending = Task { try await f.request("api/relay/offer", method: "POST", body: f.offerBody, cookie: a.cookie) }
        try await f.eventually { f.recorder.continuation != nil && f.host.media.sessionCount == 1 }
        let transport = try XCTUnwrap(f.recorder.transports.first)
        let input = try XCTUnwrap(transport.inputSession)
        let out = try await f.request("api/relay/logout", method: "POST", body: [:], cookie: a.cookie)
        XCTAssertEqual(out.0, 200)
        XCTAssertEqual(f.host.media.sessionCount, 0)
        XCTAssertNil(transport.rtc)
        XCTAssertTrue(input.stopped)
        f.recorder.resume()
        let result = try await pending.value
        XCTAssertEqual(result.0, 401)
        XCTAssertNil(result.1["sdp"])
        try await f.eventually { f.recorder.negotiationFinished }
        XCTAssertEqual(f.host.media.sessionCount, 0)
    }
}

@MainActor
private final class RevocationRecorder {
    var transports: [TailRTCSession] = []
    var failRevocation = false
    var pauseNegotiation = false
    var negotiationFinished = false
    var continuation: CheckedContinuation<Void, Never>?
    func resume() { continuation?.resume(); continuation = nil }
}

@MainActor
private final class RevocationFixture {
    let scratch: URL
    let worker: Process
    private let workerExit: RevocationWorkerExit
    private let workerInput: FileHandle
    let http: URLSession
    let base: URL
    let controlBase: URL
    let host: HostController
    let relay: CloudflareRelayClient
    let recorder: RevocationRecorder
    private var stopTask: Task<Void, Never>?
    let offerBody: [String: Any] = ["sdp": "isolated-negotiation", "displayID": "fixture", "fps": 30, "audio": false]

    private init(scratch: URL, worker: Process, workerExit: RevocationWorkerExit, workerInput: FileHandle, http: URLSession, base: URL, controlBase: URL,
                 host: HostController, relay: CloudflareRelayClient, recorder: RevocationRecorder) {
        self.scratch = scratch; self.worker = worker; self.workerExit = workerExit; self.workerInput = workerInput; self.http = http; self.base = base
        self.controlBase = controlBase; self.host = host; self.relay = relay; self.recorder = recorder
    }

    static func start() async throws -> RevocationFixture {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("TailRemote-revoke-\(UUID())")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let readyFile = scratch.appendingPathComponent("ready.json")
        let logFile = scratch.appendingPathComponent("workerd.log")
        FileManager.default.createFile(atPath: logFile.path, contents: nil)
        let log = try FileHandle(forWritingTo: logFile)
        let worker = Process()
        let workerExit = RevocationWorkerExit()
        worker.terminationHandler = { process in workerExit.finished(status: process.terminationStatus) }
        let workerInput = Pipe()
        worker.standardInput = workerInput
        worker.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        worker.arguments = ["node", root.appendingPathComponent("workers/test/serve.mjs").path]
        worker.currentDirectoryURL = root
        var env = ProcessInfo.processInfo.environment
        env["CF_TEST_READY_PATH"] = readyFile.path; env["CF_TEST_CONTROL"] = "1"
        env["CF_TEST_SHUTDOWN_STDIN"] = "1"
        worker.environment = env; worker.standardOutput = log; worker.standardError = log
        try worker.run()
        let deadline = Date().addingTimeInterval(10)
        while !FileManager.default.fileExists(atPath: readyFile.path), Date() < deadline, worker.isRunning {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        guard FileManager.default.fileExists(atPath: readyFile.path) else {
            _ = await stopWorker(worker, input: workerInput.fileHandleForWriting, exit: workerExit)
            throw MediaError("workerd fixture failed to start")
        }
        try log.close()
        let ready = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: readyFile)) as? [String: String])
        let base = try XCTUnwrap(ready["url"].flatMap(URL.init(string:)))
        let control = try XCTUnwrap(ready["controlURL"].flatMap(URL.init(string:)))
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]; config.httpShouldSetCookies = false
        let http = URLSession(configuration: config)
        let recorder = RevocationRecorder()
        let media = MediaEngine(backend: TailRTCBackend(useSystemAudioCapture: false), offerNegotiator: { transport, _, _ in
            recorder.transports.append(transport)
            if recorder.pauseNegotiation { await withCheckedContinuation { recorder.continuation = $0 } }
            recorder.negotiationFinished = true
            return MediaTransportAnswerResult(sdp: "must-not-escape-after-revoke", captureLimits:
                .init(blockSize: 16, maxBlocksPerFrame: 8192, maxBlocksPerSecond: 245760))
        }, activityHandler: { _ in })
        let displays = PlatformDisplays(settingsURL: scratch.appendingPathComponent("displays.json"))
        displays.displayResolver = { $0 == "fixture" ? 42 : nil }
        let directSettings = scratch.appendingPathComponent("direct.json")
        try SettingsStore.saveDirectNetwork(.init(enabled: false), to: directSettings)
        let pasteboard = NSPasteboard(name: .init("TailRemote-revocation-\(UUID())"))
        let host = HostController(displays: displays, media: media, cloudflareSettingsURL: scratch.appendingPathComponent("settings.json"),
                                  transfer: PlatformTransfer(pasteboard: pasteboard), directSettingsURL: directSettings)
        host.wakeDisplay = {}
        _ = host.media
        media.onSessionCountChanged = nil
        media.onAllSessionsClosed = nil
        host.cloudflareIPv6Provider = { ["2600:1700:1c00:8f00::42"] }
        let relay = CloudflareRelayClient(config: .init(enabled: true, workerURL: base.absoluteString),
            secret: String(repeating: "a", count: 64),
            handler: { await CloudflareRelayRouter.handle($0, host: host) }, statusProvider: { [:] }, session: http,
            onDisconnect: { await MainActor.run { media.endCloudViewers() } },
            onViewerLease: { id, lease in await MainActor.run { media.installCloudLease(viewerId: id, lease: lease) } },
            onViewerRevoke: { id in await MainActor.run {
                recorder.failRevocation ? false : media.revokeCloudViewer(id)
            } })
        let fixture = RevocationFixture(scratch: scratch, worker: worker, workerExit: workerExit,
                                        workerInput: workerInput.fileHandleForWriting, http: http, base: base, controlBase: control,
                                        host: host, relay: relay, recorder: recorder)
        await relay.start()
        try await fixture.eventually { await relay.state.phase == .connected }
        return fixture
    }

    func eventually(_ predicate: () async throws -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if try await predicate() { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("required revocation transition did not happen")
        throw MediaError("revocation transition timed out")
    }

    func request(_ path: String, method: String = "GET", body: [String: Any]? = nil,
                 cookie: String? = nil) async throws -> (Int, [String: Any], HTTPURLResponse) {
        var req = URLRequest(url: base.appendingPathComponent(path), timeoutInterval: 15)
        req.httpMethod = method
        if let cookie { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await http.data(for: req)
        let httpResponse = try XCTUnwrap(response as? HTTPURLResponse)
        return (httpResponse.statusCode, (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:], httpResponse)
    }

    func login() async throws -> (cookie: String, id: String) {
        let result = try await request("api/relay/login", method: "POST", body: ["password": String(repeating: "b", count: 64)])
        XCTAssertEqual(result.0, 200)
        let cookie = try XCTUnwrap(result.2.value(forHTTPHeaderField: "Set-Cookie"))
        return (String(cookie.split(separator: ";")[0]), try XCTUnwrap(result.1["viewerId"] as? String))
    }

    func offer(_ cookie: String) async throws -> String {
        let result = try await request("api/relay/offer", method: "POST", body: offerBody, cookie: cookie)
        XCTAssertEqual(result.0, 200)
        return try XCTUnwrap(result.1["sessionID"] as? String)
    }

    func control(_ path: String) async throws {
        let url = try XCTUnwrap(URL(string: path, relativeTo: controlBase))
        let (_, response) = try await http.data(from: url)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    }

    func stop() async {
        if let stopTask { await stopTask.value; return }
        let task = Task { await self.stopOnce() }
        stopTask = task
        await task.value
    }

    private static func stopWorker(_ worker: Process, input: FileHandle, exit: RevocationWorkerExit) async -> Bool {
        do { try input.close() }
        catch { XCTFail("could not close owned workerd stdin: \(error)") }
        let termDeadline = DispatchTime.now() + 2
        while !exit.hasExited && DispatchTime.now() < termDeadline {
            do { try await Task.sleep(for: .milliseconds(10)) }
            catch { break }
        }
        if !exit.hasExited {
            XCTFail("owned workerd fixture did not finish stdin shutdown within 2 seconds")
            _ = Darwin.kill(worker.processIdentifier, SIGTERM)
            let signalDeadline = DispatchTime.now() + 2
            while !exit.hasExited && DispatchTime.now() < signalDeadline {
                do { try await Task.sleep(for: .milliseconds(10)) }
                catch { break }
            }
        }
        if !exit.hasExited {
            _ = Darwin.kill(worker.processIdentifier, SIGKILL)
            let killDeadline = DispatchTime.now() + 1
            while !exit.hasExited && DispatchTime.now() < killDeadline {
                do { try await Task.sleep(for: .milliseconds(10)) }
                catch { break }
            }
        }
        guard exit.hasExited else {
            XCTFail("owned workerd fixture remained alive after SIGKILL")
            return false
        }
        XCTAssertEqual(exit.exitStatus, 0, "owned worker must complete disposal and exit cleanly")
        return true
    }

    private func stopOnce() async {
        recorder.resume()
        await relay.stop()
        host.media.endCloudViewers()
        await host.waitForCancelledDisplayRestore()
        host.transfer.pasteboard.releaseGlobally()
        http.invalidateAndCancel()
        // Yield the MainActor so Foundation can deliver child completion.
        // Repeated stop calls share the same cleanup; none block waitUntilExit.
        if await Self.stopWorker(worker, input: workerInput, exit: workerExit) { try? FileManager.default.removeItem(at: scratch) }
    }
}

/// Observe termination before run/first await; do not depend on a MainActor
/// waitUntilExit run loop or on polling Foundation's isRunning cache.
private final class RevocationWorkerExit: @unchecked Sendable {
    private let status = OSAllocatedUnfairLock<Int32?>(initialState: nil)
    var hasExited: Bool { status.withLock { $0 != nil } }
    var exitStatus: Int32? { status.withLock { $0 } }
    func finished(status: Int32) { self.status.withLock { $0 = status } }
}
