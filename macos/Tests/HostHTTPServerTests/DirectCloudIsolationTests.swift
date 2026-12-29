import AppKit
import Foundation
import XCTest
@testable import TailRemote

@MainActor
private final class ModeTransports {
    var nextRole = ""
    var sessions: [String: TailRTCSession] = [:]
    var inputs: [String: PlatformInputSession] = [:]
    var flags: [String: (direct: Bool, cloud: Bool)] = [:]
    var closed: [String] {
        sessions.keys.sorted().filter { key in
            let session = sessions[key]!
            return session.encodeLock.withLock { session.isClosed }
        }
    }
}

@MainActor
private final class ModeFixture {
    let directory: URL
    let pasteboard: NSPasteboard
    let recorder: ModeTransports
    let engine: MediaEngine
    let host: HostController
    var ids: [String] = []
    private var stopped = false

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("TailRemote-modes-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let settings = directory.appendingPathComponent("direct.json")
        try SettingsStore.saveDirectNetwork(.init(enabled: true, port: 7444, token: "TEST12"), to: settings)
        pasteboard = NSPasteboard(name: .init("TailRemote-modes-\(UUID())"))
        let recorder = ModeTransports()
        self.recorder = recorder
        engine = MediaEngine(backend: TailRTCBackend(useSystemAudioCapture: false), offerNegotiator: { transport, options, _ in
            recorder.sessions[recorder.nextRole] = transport
            recorder.inputs[recorder.nextRole] = transport.inputSession
            recorder.flags[recorder.nextRole] = (options.direct, options.cloudDirect)
            // Use the established negotiation seam without starting capture or ICE.
            return .init(sdp: "isolated-answer", captureLimits:
                .init(blockSize: 16, maxBlocksPerFrame: 8192, maxBlocksPerSecond: 245760))
        }, activityHandler: { _ in })
        let displays = PlatformDisplays(settingsURL: directory.appendingPathComponent("displays.json"))
        displays.displayResolver = { $0 == "fixture" ? 42 : nil }
        host = HostController(displays: displays, media: engine,
                              cloudflareSettingsURL: directory.appendingPathComponent("cloud.json"),
                              transfer: PlatformTransfer(pasteboard: pasteboard), directSettingsURL: settings)
        host.wakeDisplay = {}
        host.directHostIPResolver = { _, _ in "127.0.0.1" }
        host.cloudflareIPv6Provider = { ["2001:db8::1"] }
        host.onDirectConfigChanged = { _, done in done(nil) } // no real LAN listener
        _ = host.media
        engine.onSessionCountChanged = nil // no clipboard watcher
        engine.onAllSessionsClosed = nil // no display restoration
    }

    private var offerBody: [String: Any] {
        ["sdp": "isolated-offer", "displayID": "fixture", "fps": 30, "audio": false, "showCursor": false]
    }

    func addLAN() async throws -> String {
        recorder.nextRole = "lan"
        var body = offerBody
        // Body fields cannot mint the trusted relay identity or cloud lease.
        body["cloudViewer"] = "viewer"
        body["cloudSessionID"] = "claimed-session"
        body["ownerClientIP"] = "cf:viewer"
        body["cloudLease"] = "claimed-lease"
        let value = try await host.handleOffer(HostRequest(method: "POST", path: "/api/offer",
            body: JSONSerialization.data(withJSONObject: body), local: false, direct: true,
            directToken: "TEST12", clientIP: "192.0.2.10", hostHeader: "127.0.0.1:7444"))
        let id = try XCTUnwrap((value as? [String: Any])?["sessionID"] as? String)
        ids.append(id)
        return id
    }

    func cloudRequest(_ viewer: String) throws -> HostRequest {
        try HostRequest(method: "POST", path: "/api/offer", body: JSONSerialization.data(withJSONObject: offerBody),
                        local: false, direct: false, directToken: nil, clientIP: nil, hostHeader: nil,
                        cloudViewer: viewer, cloudSessionID: UUID().uuidString)
    }

    func addCloud(_ viewer: String = "viewer", role: String = "cloud", ttl: Int = 60_000) async throws -> (String, CloudflareViewerLease) {
        let lease = CloudflareViewerLease(expiresAt: Date().timeIntervalSince1970 * 1000 + Double(ttl), ttlMs: ttl)
        XCTAssertTrue(engine.installCloudLease(viewerId: viewer, lease: lease))
        recorder.nextRole = role
        let value = try await host.handleOffer(cloudRequest(viewer))
        let id = try XCTUnwrap((value as? [String: Any])?["sessionID"] as? String)
        ids.append(id)
        return (id, lease)
    }

    func addTailnet() async throws -> String {
        recorder.nextRole = "tailnet"
        let answer = try await engine.answer(sdp: "isolated-offer", displayID: 42, fps: 30, codec: nil,
            audio: false, hostIPs: ["127.0.0.1"], viewer: nil, direct: false,
            ownerClientIP: "100.64.1.10", switchDirection: false)
        ids.append(answer.sessionID)
        return answer.sessionID
    }

    func updateLAN(enabled: Bool = true, rotate: Bool = false) async throws -> DirectNetworkConfig {
        try await withCheckedThrowingContinuation { continuation in
            host.updateDirect(enabled: enabled, rotateToken: rotate) { continuation.resume(with: $0) }
        }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        for id in ids { engine.close(sessionID: id) }
        engine.endCloudViewers()
        host.transfer.setWatching(false)
        host.onDirectConfigChanged = nil
        AppUpdater.shared.onStateChanged = nil
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: directory)
    }
}

@MainActor
final class DirectCloudIsolationTests: XCTestCase {
    func testLANDisableAndTokenRotationPreserveCloudAndTailnet() async throws {
        for rotate in [false, true] {
            let f = try ModeFixture()
            defer { f.stop() }
            let lan = try await f.addLAN()
            let (cloud, lease) = try await f.addCloud()
            let tailnet = try await f.addTailnet()
            XCTAssertEqual(f.engine.sessionCount, 3)
            XCTAssertEqual(f.recorder.closed, [])
            XCTAssertEqual(f.recorder.flags["lan"]?.direct, true)
            XCTAssertEqual(f.recorder.flags["lan"]?.cloud, false, "self-reported JSON fields are not relay authority")
            XCTAssertEqual(f.recorder.flags["cloud"]?.direct, true)
            XCTAssertEqual(f.recorder.flags["cloud"]?.cloud, true)
            XCTAssertEqual(f.recorder.flags["tailnet"]?.direct, false)
            _ = try await f.updateLAN() // unchanged configuration control
            XCTAssertEqual(f.engine.sessionCount, 3)
            XCTAssertEqual(f.recorder.closed, [])
            let next = try await f.updateLAN(enabled: rotate, rotate: rotate)
            XCTAssertEqual(next.enabled, rotate)
            XCTAssertEqual(next.token != "TEST12", rotate)
            XCTAssertEqual(f.recorder.closed, ["lan"])
            XCTAssertEqual(f.engine.sessionCount, 2)
            XCTAssertEqual(f.engine.sessionAccess(sessionID: lan, callerIP: "192.0.2.10", direct: true), .notFound)
            XCTAssertEqual(f.engine.sessionAccess(sessionID: cloud, callerIP: "cf:viewer", direct: true), .allowed)
            XCTAssertEqual(f.engine.sessionAccess(sessionID: tailnet, callerIP: "100.64.1.10", direct: false), .allowed)
            XCTAssertTrue(f.recorder.inputs["lan"]!.stopped)
            XCTAssertFalse(f.recorder.inputs["cloud"]!.stopped)
            XCTAssertFalse(f.recorder.inputs["tailnet"]!.stopped)
            XCTAssertTrue(lease.isValid)
            XCTAssertTrue(f.engine.hasCloudLease(viewerId: "viewer", lease: lease))
            try f.host.authorizeSessionAccess(f.cloudRequest("viewer"), sessionID: cloud)
            print("DIRECT_CLOUD action=\(rotate ? "rotate" : "disable") closed=lan retained=cloud,tailnet cloudDirect=true leaseValid=true")
            f.stop()
            XCTAssertEqual(f.engine.sessionCount, 0)
            XCTAssertEqual(f.recorder.closed, ["cloud", "lan", "tailnet"])
        }
    }

    func testCloudRevocationAndCloudDisableStillCloseOnlyCloudOwners() async throws {
        let f = try ModeFixture()
        defer { f.stop() }
        _ = try await f.addLAN()
        let (a, leaseA) = try await f.addCloud("a", role: "cloud-a")
        let (b, leaseB) = try await f.addCloud("b", role: "cloud-b")
        let tailnet = try await f.addTailnet()
        _ = try await f.updateLAN(enabled: false)
        XCTAssertEqual(f.recorder.closed, ["lan"])
        XCTAssertTrue(f.engine.revokeCloudViewer("a", matching: leaseA))
        XCTAssertEqual(f.recorder.closed, ["cloud-a", "lan"])
        XCTAssertFalse(leaseA.isValid)
        XCTAssertTrue(leaseB.isValid)
        XCTAssertEqual(f.engine.sessionAccess(sessionID: a, callerIP: "cf:a", direct: true), .notFound)
        XCTAssertEqual(f.engine.sessionAccess(sessionID: b, callerIP: "cf:b", direct: true), .allowed)
        try await f.host.updateCloudflare(enabled: false) // no relay started, no key read
        XCTAssertEqual(f.recorder.closed, ["cloud-a", "cloud-b", "lan"])
        XCTAssertFalse(leaseB.isValid)
        XCTAssertEqual(f.engine.sessionCount, 1)
        XCTAssertEqual(f.engine.sessionAccess(sessionID: tailnet, callerIP: "100.64.1.10", direct: false), .allowed)
    }

    func testExpiredCloudLeaseCannotCreateSessionAndRevocationDrainsItsTransport() async throws {
        let f = try ModeFixture()
        defer { f.stop() }
        let (id, lease) = try await f.addCloud(ttl: 150)
        let end = DispatchTime.now() + 2
        while !f.recorder.inputs["cloud"]!.stopped && DispatchTime.now() < end {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(lease.isValid)
        XCTAssertTrue(f.recorder.inputs["cloud"]!.stopped)
        do {
            _ = try await f.host.handleOffer(f.cloudRequest("viewer"))
            XCTFail("expired relay authority must not create another media session")
        } catch let error as PlatformError { XCTAssertEqual(error.status, 401) }
        XCTAssertEqual(f.engine.sessionCount, 1)
        XCTAssertTrue(f.engine.revokeCloudViewer("viewer", matching: lease))
        XCTAssertEqual(f.recorder.closed, ["cloud"])
        XCTAssertEqual(f.engine.sessionCount, 0)
        XCTAssertEqual(f.engine.sessionAccess(sessionID: id, callerIP: "cf:viewer", direct: true), .notFound)
    }
}
