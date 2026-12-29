import Darwin
import Foundation
import XCTest
@testable import TailRemote

/// Real URLSessionWebSocketTask client ↔ production Worker/DO in workerd.
/// Only the host request handler is isolated from screen/audio permissions.
final class CloudflareWorkerdTests: XCTestCase {
    func testBrowserFixtureLifecycle() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let regression = Process()
        regression.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        regression.arguments = ["python3", "-m", "unittest", "-v", "tests/macos/test_cloud_browser_lifecycle.py"]
        regression.currentDirectoryURL = root
        let regressionExit = observeFixtureExit(regression)
        try regression.run()
        addTeardownBlock { await finishFixtureProcess(regression, exit: regressionExit) }
        try await eventually("Browser fixture lifecycle regression timed out", timeout: 40) { !regression.isRunning }
        XCTAssertEqual(regression.terminationStatus, 0, "Browser fixture lifecycle regression failed")
    }

    func testSwiftClientCookieAPICorrelationTimeoutAndDisconnect() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("TailRemote-workerd-\(UUID())")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let readyFile = scratch.appendingPathComponent("ready.json")
        let logFile = scratch.appendingPathComponent("workerd.log")
        FileManager.default.createFile(atPath: logFile.path, contents: nil)
        let log = try FileHandle(forWritingTo: logFile)
        addTeardownBlock {
            try log.close()
            try FileManager.default.removeItem(at: scratch)
        }
        let worker = Process()
        worker.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        worker.arguments = ["node", root.appendingPathComponent("workers/test/serve.mjs").path]
        worker.currentDirectoryURL = root
        var environment = ProcessInfo.processInfo.environment
        environment["CF_TEST_READY_PATH"] = readyFile.path
        environment["WRANGLER_SEND_METRICS"] = "false"
        environment["CF_TEST_SHUTDOWN_STDIN"] = "1"
        worker.environment = environment
        worker.standardOutput = log
        worker.standardError = log
        let workerInput = Pipe()
        worker.standardInput = workerInput
        let workerExit = observeFixtureExit(worker)
        try worker.run()
        addTeardownBlock {
            await finishFixtureProcess(worker, exit: workerExit, input: workerInput.fileHandleForWriting)
        }
        try await eventually("workerd fixture did not become ready (run bun install in workers/)") {
            worker.isRunning && FileManager.default.fileExists(atPath: readyFile.path)
        }
        let ready = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: readyFile)) as? [String: String])
        let base = try XCTUnwrap(ready["url"].flatMap(URL.init(string:)))
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        let http = URLSession(configuration: config)
        defer { http.invalidateAndCancel() }
        let handler = WorkerdHandler()
        let relay = CloudflareRelayClient(
            config: .init(enabled: true, workerURL: base.absoluteString),
            secret: String(repeating: "a", count: 64),
            handler: { try await handler.handle($0) },
            statusProvider: { ["name": "isolated-swift-host", "platform": "macos",
                "displays": [["id": "fixture", "name": "Fixture", "primary": true,
                    "width": 1280, "height": 720, "pixelWidth": 1280, "pixelHeight": 720, "refreshRate": 60]],
                "codecs": ["H264"], "viewing": false, "screenRecording": true, "accessibility": true,
                "direct": ["token": "must-never-reach-viewer"]] },
            session: http,
            onViewerLease: { _, _ in true }, onViewerRevoke: { _ in true })
        addTeardownBlock { await relay.stop() }
        await relay.start()
        try await eventually("Swift client did not receive ready") {
            await relay.state.phase == .connected
        }

        func request(_ path: String, _ method: String = "GET", _ body: [String: Any]? = nil,
                     cookie: String? = nil) async throws -> (Int, [String: Any], HTTPURLResponse) {
            var req = URLRequest(url: base.appendingPathComponent(path), timeoutInterval: 40)
            req.httpMethod = method
            if let body {
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            if let cookie { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
            let (data, response) = try await http.data(for: req)
            let responseHTTP = try XCTUnwrap(response as? HTTPURLResponse)
            let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            return (responseHTTP.statusCode, object, responseHTTP)
        }
        func login() async throws -> String {
            let (status, _, response) = try await request("api/relay/login", "POST", ["password": String(repeating: "b", count: 64)])
            XCTAssertEqual(status, 200)
            let header = try XCTUnwrap(response.value(forHTTPHeaderField: "Set-Cookie"))
            XCTAssertTrue(header.contains("HttpOnly") && header.contains("Secure") && header.contains("SameSite=Strict"))
            return String(header.split(separator: ";")[0])
        }
        let wrongRole = try await request("api/relay/login", "POST", ["password": String(repeating: "a", count: 64)])
        XCTAssertEqual(wrongRole.0, 401)
        let cookie = try await login()
        let status = try await request("api/relay/host-status", cookie: cookie)
        XCTAssertEqual(status.0, 200)
        XCTAssertEqual(status.1["hostOnline"] as? Bool, true)
        XCTAssertEqual(status.1["name"] as? String, "isolated-swift-host")
        XCTAssertNil(status.1["direct"])

        async let first = request("api/relay/offer", "POST", ["sdp": "one"], cookie: cookie)
        async let second = request("api/relay/offer", "POST", ["sdp": "two"], cookie: cookie)
        let (one, two) = try await (first, second)
        XCTAssertEqual(one.0, 200); XCTAssertEqual(two.0, 200)
        XCTAssertEqual(one.1["echo"] as? String, "one")
        XCTAssertEqual(two.1["echo"] as? String, "two")
        XCTAssertNotEqual(one.1["rid"] as? String, two.1["rid"] as? String)
        let id = try XCTUnwrap(one.1["sessionID"] as? String)
        let secondID = try XCTUnwrap(two.1["sessionID"] as? String)
        for action in ["audio", "stream", "display"] {
            let result = try await request("api/relay/sessions/\(id)/\(action)", "POST", [:], cookie: cookie)
            XCTAssertEqual(result.0, 200)
            XCTAssertEqual(result.1["path"] as? String, "/api/sessions/\(id)/\(action)")
        }
        let failure = try await request("api/relay/offer", "POST", ["sdp": "reject"], cookie: cookie)
        XCTAssertEqual(failure.0, 422)
        let otherCookie = try await login()
        let forbidden = try await request("api/relay/sessions/\(id)/stream", "POST", [:], cookie: otherCookie)
        XCTAssertEqual(forbidden.0, 403)
        let slow = try await request("api/relay/sessions/\(id)/stream", "POST", ["slow": true], cookie: cookie)
        XCTAssertEqual(slow.0, 504)
        try await eventually("Timed-out native handler was not cancelled") { await handler.cancelled > 0 }
        let deleted = try await request("api/relay/sessions/\(id)", "DELETE", cookie: cookie)
        XCTAssertEqual(deleted.0, 200)
        XCTAssertEqual(deleted.1["method"] as? String, "DELETE")

        // Stop cancels a second in-flight handler; Worker revokes both cookies.
        async let pending = request("api/relay/sessions/\(secondID)/stream", "POST", ["slow": true], cookie: cookie)
        try await eventually("Disconnect request was not dispatched") { await handler.slowStarted == 2 }
        await relay.stop()
        let disconnected = try await pending
        XCTAssertTrue([401, 502, 503].contains(disconnected.0))
        try await eventually("Disconnect did not revoke the viewer cookie") {
            try await request("api/relay/host-status", cookie: cookie).0 == 401
        }
        try await eventually("Disconnect did not cancel native work") { await handler.cancelled == 2 }
        let state = await relay.state
        XCTAssertEqual(state.phase, .idle)
        let inFlight = await handler.inFlightCount()
        XCTAssertEqual(inFlight, 0)

        // Restart the same real client, then exercise the actual web page,
        // browser Cookie jar and JS API adapter against this same workerd.
        await relay.start()
        try await eventually("Client did not reconnect after stop/start") {
            await relay.state.phase == .connected
        }
        let browser = Process()
        browser.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        browser.arguments = ["python3", root.appendingPathComponent("tests/cloud-browser-smoke.py").path, base.absoluteString]
        browser.environment = environment
        let browserExit = observeFixtureExit(browser)
        try browser.run()
        addTeardownBlock { await finishFixtureProcess(browser, exit: browserExit) }
        // The browser runs in its own process; keep the Swift actor executor
        // free to serve API requests while it drives the page.
        try await eventually("Browser integration timed out", timeout: 40) { !browser.isRunning }
        XCTAssertEqual(browser.terminationStatus, 0, "Browser → Worker → Swift integration failed")
        let browserOffers = await handler.browserOffers
        XCTAssertGreaterThan(browserOffers, 0, "real page must pass its permission gate and send an actual browser SDP offer")
        await relay.stop()
    }
}

private actor WorkerdHandler {
    var browserOffers = 0
    var cancelled = 0
    var slowStarted = 0
    private var active = 0
    func inFlightCount() -> Int { active }
    func handle(_ request: CloudflareRelayRequest) async throws -> CloudflareRelayResponse {
        active += 1
        defer { active -= 1 }
        if request.body?["slow"] as? Bool == true {
            slowStarted += 1
            do { try await Task.sleep(nanoseconds: 60_000_000_000) }
            catch { cancelled += 1; throw error }
        }
        if request.body?["sdp"] as? String == "reject" {
            return .init(status: 422, error: "Isolated offer rejected.")
        }
        if request.path == "/api/offer" {
            if (request.body?["sdp"] as? String)?.hasPrefix("v=0") == true { browserOffers += 1 }
            return .init(status: 200, body: ["sessionID": "fixture-\(request.rid)", "sdp": "isolated-answer",
                "echo": request.body?["sdp"] ?? "", "rid": request.rid])
        }
        return .init(status: 200, body: ["path": request.path, "method": request.method])
    }
}

func eventually(_ message: String, timeout: TimeInterval = 10,
                _ condition: () async throws -> Bool) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if try await condition() { return }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    XCTFail(message)
    throw TimeoutError(message)
}

// Observe before run/first await, including a child that exits immediately.
// Cleanup never blocks the executor in Process.waitUntilExit().
private func observeFixtureExit(_ process: Process) -> Locked<Int32?> {
    let exit = Locked<Int32?>(nil)
    process.terminationHandler = { exit.value = $0.terminationStatus }
    return exit
}

private func finishFixtureProcess(_ process: Process, exit: Locked<Int32?>, input: FileHandle? = nil) async {
    if let input {
        do { try input.close() }
        catch { XCTFail("Could not close owned fixture stdin: \(error)") }
    }
    func wait(_ seconds: Int) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while exit.value == nil && ContinuousClock.now < deadline {
            do { try await Task.sleep(for: .milliseconds(10)) }
            catch { return false }
        }
        return exit.value != nil
    }
    if !(await wait(2)) {
        XCTFail("Owned fixture did not finish within its cleanup deadline")
        _ = Darwin.kill(process.processIdentifier, SIGTERM)
        if !(await wait(2)) {
            _ = Darwin.kill(process.processIdentifier, SIGKILL)
            if !(await wait(1)) { XCTFail("Owned fixture remained alive after SIGKILL") }
        }
    }
    XCTAssertEqual(exit.value, 0, "Owned fixture must complete disposal and exit cleanly")
}
