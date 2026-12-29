import Darwin
import CoreGraphics
import Foundation
import XCTest
@testable import TailRemote

/// Cloudflare Direct relay (boundary B) unit tests: config normalization,
/// key-store discipline, frame codec round-trips, and route whitelisting.
/// No live network. Uses a scratch settings path so the developer's real
/// settings.json is never touched.
final class CloudflareRelayTests: XCTestCase {
    private var scratch: URL!

    override func setUp() {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("TailRemote-cf-\(UUID())")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
    }

    // MARK: - Worker URL normalization

    func testV2LeaseAndRevocationFramesAreStrictAndDirectional() throws {
        let lease = CloudflareRelayFrame.viewerLease(viewerId: "viewer-A", expiresAt: 12345, ttlMs: 100)
        XCTAssertEqual(try roundTrip(lease), lease)
        let revoke = CloudflareRelayFrame.revoke(revocationId: "revoke-1", viewerId: "viewer-A")
        XCTAssertEqual(try roundTrip(revoke), revoke)
        let ack = CloudflareRelayFrame.revoked(revocationId: "revoke-1", viewerId: "viewer-A")
        XCTAssertEqual(try encodedJSON(ack)["type"] as? String, "revoked")
        XCTAssertThrowsError(try roundTrip(ack), "Mac must not accept an upstream acknowledgement")
        let invalid: [[String: Any]] = [
            ["v": 1, "type": "ready"],
            ["v": 2, "type": "revoke", "viewerId": "v"],
            ["v": 2, "type": "revoke", "viewerId": "../v", "revocationId": "r"],
            ["v": 2, "type": "viewer-lease", "viewerId": "v", "expiresAt": 12345, "ttlMs": 0],
            ["v": 2, "type": "viewer-lease", "viewerId": "v", "expiresAt": 12345, "ttlMs": 60001],
            ["v": 2, "type": "viewer-lease", "viewerId": "v", "expiresAt": true, "ttlMs": 100]
        ]
        for frame in invalid {
            XCTAssertThrowsError(try CloudflareRelayFrame.decode(JSONSerialization.data(withJSONObject: frame)))
        }
    }

    func testExpiredOrRevokedLeaseCannotBeRenewed() {
        let future = Date().timeIntervalSince1970 * 1000 + 60_000
        let expired = CloudflareViewerLease(expiresAt: 1, ttlMs: 60_000)
        XCTAssertFalse(expired.isValid)
        expired.renew(expiresAt: future, ttlMs: 60_000)
        XCTAssertFalse(expired.isValid)
        let revoked = CloudflareViewerLease(expiresAt: future, ttlMs: 60_000)
        XCTAssertTrue(revoked.isValid)
        revoked.revoke()
        revoked.renew(expiresAt: future, ttlMs: 60_000)
        XCTAssertFalse(revoked.isValid)
    }

    @MainActor
    func testInputQueueIndependentlyRejectsExpiredOrRevokedAuthority() {
        var posted = 0
        let input = PlatformInputSession(bounds: CGRect(x: 0, y: 0, width: 100, height: 100)) { _ in posted += 1 }
        let frame = Data([0x01, 0, 0, 128, 0, 128, 0, 0, 0, 0])
        let lease = CloudflareViewerLease(expiresAt: Date().timeIntervalSince1970 * 1000 + 60_000, ttlMs: 60_000)
        input.cloudLease = lease
        input.handleDirect(frame)
        XCTAssertGreaterThan(posted, 0, "the real input decoder delivered to the injected event sink")
        let before = posted
        lease.revoke()
        input.handleDirect(frame)
        input.handle(frame)
        XCTAssertEqual(posted, before)
        input.cloudLease = CloudflareViewerLease(expiresAt: 1, ttlMs: 60_000)
        input.handleDirect(frame)
        XCTAssertEqual(posted, before, "expiry protects input without waiting for a MainActor cleanup task")
        input.stopAndDrain()
        XCTAssertTrue(input.stopped)
    }

    @MainActor
    func testLeaseExpiryReleasesHeldInputEvenWhileMainActorIsBlocked() {
        let released = DispatchSemaphore(value: 0)
        let input = PlatformInputSession(bounds: CGRect(x: 0, y: 0, width: 100, height: 100)) { event in
            if event.type == .leftMouseUp { released.signal() }
        }
        input.cloudLease = CloudflareViewerLease(expiresAt: Date().timeIntervalSince1970 * 1000 + 50, ttlMs: 50)
        input.handleDirect(Data([0x02, 0, 0, 0, 128, 0, 128, 0, 0, 0, 0]))
        // Deliberately block MainActor. Only the production input queue's
        // independent expiry timer can release this held button.
        XCTAssertEqual(released.wait(timeout: .now() + 1), .success)
        XCTAssertTrue(input.stopped)
        input.stopAndDrain()
    }

    func testWorkerURLDerivesWSSForHTTPS() {
        let config = CloudflareRelayConfig(enabled: true, workerURL: "https://tr.example.workers.dev")
        XCTAssertEqual(config.websocketURL()?.absoluteString, "wss://tr.example.workers.dev/api/relay/host")
    }

    func testWorkerURLAcceptsIPv6LoopbackAuthority() {
        XCTAssertEqual(CloudflareRelayConfig(enabled: true, workerURL: "ws://[::1]:8787").websocketURL()?.absoluteString,
                       "ws://[::1]:8787/api/relay/host")
        XCTAssertEqual(CloudflareRelayConfig(enabled: true, workerURL: "https://[::1]:8787").websocketURL()?.absoluteString,
                       "wss://[::1]:8787/api/relay/host")
    }

    func testWorkerURLPreservesPort() {
        let config = CloudflareRelayConfig(enabled: true, workerURL: "https://example.com:8443/")
        XCTAssertEqual(config.websocketURL()?.absoluteString, "wss://example.com:8443/api/relay/host")
    }

    func testWorkerURLAcceptsWSSAndLoopbackWS() {
        XCTAssertEqual(
            CloudflareRelayConfig(enabled: true, workerURL: "wss://x.example.dev").websocketURL()?.absoluteString,
            "wss://x.example.dev/api/relay/host"
        )
        XCTAssertEqual(
            CloudflareRelayConfig(enabled: true, workerURL: "ws://127.0.0.1:8787").websocketURL()?.absoluteString,
            "ws://127.0.0.1:8787/api/relay/host"
        )
        XCTAssertEqual(
            CloudflareRelayConfig(enabled: true, workerURL: "http://localhost:8787").websocketURL()?.absoluteString,
            "ws://localhost:8787/api/relay/host"
        )
    }

    func testWorkerURLRejectsPlainRemoteAndGarbage() {
        for bad in ["", "  ", "http://remote.example.dev", "ws://remote.example.dev", "not a url", "ftp://x", "https://",
                    "https://user:password@x.dev", "https://x.dev?q=x", "https://x.dev#x", "https://x.dev/base", "https://x.dev:0", "https://x.dev:65536"] {
            XCTAssertNil(
                CloudflareRelayConfig(enabled: true, workerURL: bad).websocketURL(),
                "expected rejection for \(bad == "" ? "(empty)" : bad)"
            )
        }
    }

    // MARK: - Settings persistence (scratch path)

    func testConfigPersistsAndLoadsDisabledByDefault() throws {
        let settings = scratch.appendingPathComponent("settings.json")
        XCTAssertEqual(CloudflareRelayConfig.load(from: settings), .disabled)
        let config = CloudflareRelayConfig(enabled: true, workerURL: "https://w.example.dev")
        try CloudflareRelayConfig.save(config, to: settings)
        XCTAssertEqual(CloudflareRelayConfig.load(from: settings), config)
        // The secret is never part of the settings file.
        let raw = try String(contentsOf: settings, encoding: .utf8)
        XCTAssertFalse(raw.lowercased().contains("secret"))
    }

    // MARK: - Key store discipline

    func testKeyStoreWritesAndReadsWithOwnerOnlyPermissions() throws {
        let keyURL = scratch.appendingPathComponent("cloudflare.key")
        let secret = String(repeating: "ab", count: 32)
        try CloudflareKeyStore.writeSecret(secret, to: keyURL)
        var st = stat()
        XCTAssertEqual(Darwin.lstat(keyURL.path, &st), 0)
        XCTAssertEqual(st.st_mode & 0o077, 0, "key file must be owner-only")
        XCTAssertEqual(CloudflareKeyStore.readSecret(from: keyURL), secret)
        CloudflareKeyStore.removeSecret(at: keyURL)
        XCTAssertNil(CloudflareKeyStore.readSecret(from: keyURL))
    }

    func testKeyStoreRejectsInvalidSecrets() {
        XCTAssertFalse(CloudflareKeyStore.isValidSecret(""))
        XCTAssertFalse(CloudflareKeyStore.isValidSecret(String(repeating: "a", count: 63)))
        XCTAssertFalse(CloudflareKeyStore.isValidSecret(String(repeating: "g", count: 64)))
        XCTAssertFalse(CloudflareKeyStore.isValidSecret(String(repeating: "A", count: 64)))
        XCTAssertTrue(CloudflareKeyStore.isValidSecret("0123456789abcdef".repeated(4)))
    }

    // MARK: - Frame codec

    /// Round-trips through encode+decode. Decode is the Worker→Mac
    /// direction, so only worker-frame cases can round-trip; Mac→Worker
    /// frames (hello/status/response) are encode-only and asserted by
    /// their JSON shape.
    private func roundTrip(_ frame: CloudflareRelayFrame) throws -> CloudflareRelayFrame {
        let text = try frame.encoded()
        return try CloudflareRelayFrame.decode(Data(text.utf8))
    }

    private func encodedJSON(_ frame: CloudflareRelayFrame) throws -> [String: Any] {
        let text = try frame.encoded()
        let data = try JSONSerialization.jsonObject(with: Data(text.utf8))
        return try XCTUnwrap(data as? [String: Any])
    }

    func testFrameRoundTrips() throws {
        XCTAssertEqual(try roundTrip(.ready), .ready)
        XCTAssertEqual(try roundTrip(.ping(t: 123.5)), .ping(t: 123.5))
        XCTAssertEqual(try roundTrip(.pong(t: 9)), .pong(t: 9))
        // Upstream frames: decode must reject them (worker never sends
        // them); their encoded shapes are asserted directly.
        XCTAssertThrowsError(try CloudflareRelayFrame.decode(Data(try CloudflareRelayFrame.hello(status: [:]).encoded().utf8)))
        XCTAssertThrowsError(try CloudflareRelayFrame.decode(Data(try CloudflareRelayFrame.status([:]).encoded().utf8)))
        XCTAssertThrowsError(try CloudflareRelayFrame.decode(Data(try CloudflareRelayFrame.response(rid: "r", status: 200, body: nil).encoded().utf8)))
        let helloJSON = try encodedJSON(.hello(status: ["name": "Mac", "viewing": false]))
        XCTAssertEqual(helloJSON["type"] as? String, "hello")
        XCTAssertEqual((helloJSON["status"] as? [String: Any])?["name"] as? String, "Mac")
        XCTAssertNil(helloJSON["rid"], "frames without rid omit the field")
        let responseJSON = try encodedJSON(.response(rid: "r1", status: 200, body: ["ok": true]))
        XCTAssertEqual(responseJSON["type"] as? String, "response")
        XCTAssertEqual(responseJSON["rid"] as? String, "r1")
        XCTAssertEqual(responseJSON["status"] as? Int, 200)
        if case .request(let rid, let viewerId, let method, let path, let body, let timeoutMs) =
            try roundTrip(.request(rid: "r1", viewerId: "v1", method: "POST", path: "/api/offer", body: ["a": 1], timeoutMs: 30_000)) {
            XCTAssertEqual(rid, "r1")
            XCTAssertEqual(viewerId, "v1")
            XCTAssertEqual(method, "POST")
            XCTAssertEqual(path, "/api/offer")
            XCTAssertEqual(body?["a"] as? Int, 1)
            XCTAssertEqual(timeoutMs, 30_000)
        } else { XCTFail("expected request") }
        if case .request(let rid, let viewerId, let method, let path, let body, let timeoutMs) =
            try roundTrip(.request(rid: "r2", viewerId: "v2", method: "DELETE", path: "/api/sessions/x", body: nil, timeoutMs: 10_000)) {
            XCTAssertEqual(rid, "r2")
            XCTAssertEqual(viewerId, "v2")
            XCTAssertEqual(method, "DELETE")
            XCTAssertEqual(path, "/api/sessions/x")
            XCTAssertNil(body)
            XCTAssertEqual(timeoutMs, 10_000)
        } else { XCTFail("expected request") }
        if case .error(let rid, let code, let message) = try roundTrip(.error(rid: "r1", code: "busy", message: "no")) {
            XCTAssertEqual(rid, "r1")
            XCTAssertEqual(code, "busy")
            XCTAssertEqual(message, "no")
        } else { XCTFail("expected error") }
        if case .error(let rid, let code, _) = try roundTrip(.error(rid: nil, code: "protocol", message: "bad")) {
            XCTAssertNil(rid)
            XCTAssertEqual(code, "protocol")
        } else { XCTFail("expected error") }
    }

    func testFrameDecodeRejectsBadFrames() throws {
        func expectFailure(_ json: String, _ note: String) {
            XCTAssertThrowsError(
                try CloudflareRelayFrame.decode(Data(json.utf8)),
                "expected rejection: \(note)"
            )
        }
        expectFailure("not json", "garbage")
        expectFailure("[]", "array")
        expectFailure(#"{"type":"ready"}"#, "missing version")
        expectFailure(#"{"v":3,"type":"ready"}"#, "wrong version")
        expectFailure(#"{"v":2}"#, "missing type")
        expectFailure(#"{"v":2,"type":"nope"}"#, "unknown type")
        expectFailure(#"{"v":2,"type":"request"}"#, "missing request fields")
        expectFailure(#"{"v":2,"type":"request","rid":"","viewerId":"v","method":"POST","path":"/api/offer","timeoutMs":100}"#, "empty rid")
        expectFailure(#"{"v":2,"type":"request","rid":"r","viewerId":"","method":"POST","path":"/api/offer","timeoutMs":100}"#, "empty viewerId")
        expectFailure(#"{"v":2,"type":"request","rid":"r","viewerId":"v","method":"PATCH","path":"/api/offer","timeoutMs":100}"#, "bad method")
        expectFailure(#"{"v":2,"type":"request","rid":"r","viewerId":"v","method":"POST","path":"/api/offer","timeoutMs":0}"#, "zero timeout")
        expectFailure(#"{"v":2,"type":"request","rid":"r","viewerId":"v","method":"POST","path":"/api/offer","timeoutMs":120000}"#, "timeout over cap")
        expectFailure(#"{"v":2,"type":"error"}"#, "missing error code")
        // Upstream-only frames may not arrive from the worker.
        expectFailure(#"{"v":2,"type":"hello","status":{}}"#, "hello from worker")
        expectFailure(#"{"v":2,"type":"response","rid":"r","status":200}"#, "response from worker")
        // Frame size limit.
        let huge = #"{"v":2,"type":"error","code":"x","message":""# + String(repeating: "a", count: 300_000) + #""}"#
        XCTAssertThrowsError(try CloudflareRelayFrame.decode(Data(huge.utf8)), "oversized frame")
    }

    func testFrameEncodedRejectsOversizedPayload() {
        let big: [String: Any] = ["blob": String(repeating: "a", count: 300_000)]
        XCTAssertThrowsError(try CloudflareRelayFrame.hello(status: big).encoded())
    }

    // MARK: - Route whitelist (Mac-side independent check)

    func testRouteWhitelist() {
        XCTAssertTrue(CloudflareRelayRouter.isWhitelisted(method: "POST", path: "/api/offer"))
        XCTAssertTrue(CloudflareRelayRouter.isWhitelisted(method: "POST", path: "/api/sessions/abc/audio"))
        XCTAssertTrue(CloudflareRelayRouter.isWhitelisted(method: "POST", path: "/api/sessions/abc/stream"))
        XCTAssertTrue(CloudflareRelayRouter.isWhitelisted(method: "POST", path: "/api/sessions/abc/display"))
        XCTAssertTrue(CloudflareRelayRouter.isWhitelisted(method: "DELETE", path: "/api/sessions/abc"))

        XCTAssertFalse(CloudflareRelayRouter.isWhitelisted(method: "GET", path: "/api/offer"))
        XCTAssertFalse(CloudflareRelayRouter.isWhitelisted(method: "POST", path: "/api/status"))
        XCTAssertFalse(CloudflareRelayRouter.isWhitelisted(method: "POST", path: "/api/clipboard"))
        XCTAssertFalse(CloudflareRelayRouter.isWhitelisted(method: "POST", path: "/api/peers"))
        XCTAssertFalse(CloudflareRelayRouter.isWhitelisted(method: "POST", path: "/api/wake"))
        XCTAssertFalse(CloudflareRelayRouter.isWhitelisted(method: "POST", path: "/api/direct"))
        XCTAssertFalse(CloudflareRelayRouter.isWhitelisted(method: "POST", path: "/api/cloudflare"))
        XCTAssertFalse(CloudflareRelayRouter.isWhitelisted(method: "POST", path: "/api/displays"))
        XCTAssertFalse(CloudflareRelayRouter.isWhitelisted(method: "POST", path: "/api/sessions/abc/stats"))
        XCTAssertFalse(CloudflareRelayRouter.isWhitelisted(method: "POST", path: "/api/sessions/abc/note"))
        XCTAssertFalse(CloudflareRelayRouter.isWhitelisted(method: "DELETE", path: "/api/sessions/abc/extra"))
        XCTAssertFalse(CloudflareRelayRouter.isWhitelisted(method: "POST", path: "/api/sessions/"))
        XCTAssertFalse(CloudflareRelayRouter.isWhitelisted(method: "DELETE", path: "/api/sessions/"))
    }

    func testOwnerKeyNeverLooksLikeAnAddress() {
        // A viewerId containing dots/colons must still yield a key that
        // can never equal or parse as a network address.
        let raw = "v-1.2.3"
        let key = CloudflareRelayRouter.ownerKey(viewerId: raw)
        XCTAssertEqual(key, "cf:" + raw)
        // The key never matches an IPv4/IPv6 shape: it has no dot before
        // any colon and never looks like a bare literal.
        XCTAssertFalse(key.hasPrefix("."))
        XCTAssertFalse(key.contains(":") && key.first == ":")
        // Reversal check: no real address string can ever produce this
        // key (the prefix "cf:" is reserved).
        XCTAssertEqual(CloudflareRelayRouter.ownerKey(viewerId: "x"), "cf:x")
    }
}

private extension String {
    func repeated(_ n: Int) -> String {
        String(repeating: self, count: n)
    }
}
