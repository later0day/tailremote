import Darwin
import Foundation
import Security
import XCTest
@testable import TailRemote

final class PrivilegedInputDaemonTests: XCTestCase {
    func testIsAuthorizedPeerUID() {
        XCTAssertTrue(PrivilegedInputDaemon.isAuthorizedPeerUID(501, consoleUID: 501, hasConsoleUser: true))
        XCTAssertFalse(PrivilegedInputDaemon.isAuthorizedPeerUID(502, consoleUID: 501, hasConsoleUser: true))
        XCTAssertTrue(PrivilegedInputDaemon.isAuthorizedPeerUID(0, consoleUID: 501, hasConsoleUser: true))
        XCTAssertTrue(PrivilegedInputDaemon.isAuthorizedPeerUID(0, consoleUID: 0, hasConsoleUser: false))
        XCTAssertFalse(PrivilegedInputDaemon.isAuthorizedPeerUID(501, consoleUID: 0, hasConsoleUser: false))
        XCTAssertFalse(PrivilegedInputDaemon.isAuthorizedPeerUID(501, consoleUID: 501, hasConsoleUser: false))
    }

    private static func makeKeyDown(_ code: String, mods: UInt8 = 0) -> Data {
        let bytes = Array(code.utf8)
        return Data([0x05, mods, 0x00, UInt8(bytes.count)] + bytes)
    }

    private static func makeText(_ text: String) -> Data {
        let bytes = Array(text.utf8)
        var data = Data([0x07])
        var lenLE = UInt16(bytes.count).littleEndian
        withUnsafeBytes(of: &lenLE) { data.append(contentsOf: $0) }
        data.append(contentsOf: bytes)
        return data
    }

    func testBuildForwardLineRoundTripsValidBinaryPayload() throws {
        let payload = Self.makeKeyDown("KeyA", mods: 2)
        let line = try XCTUnwrap(PrivilegedInputClient.buildForwardLine(
            sessionID: "session-1",
            display: 42,
            data: payload
        ))

        XCTAssertTrue(line.hasSuffix("\n"))
        let body = String(line.dropLast())
        XCTAssertFalse(body.contains("\n"))
        XCTAssertFalse(body.contains("\r"))

        let outer = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        XCTAssertEqual(outer["session"] as? String, "session-1")
        XCTAssertEqual((outer["display"] as? NSNumber)?.uint32Value, 42)
        XCTAssertNil(outer["payload"])
        let b64 = try XCTUnwrap(outer["payloadB64"] as? String)
        XCTAssertEqual(Data(base64Encoded: b64), payload)
    }

    func testBuildForwardLineRejectsJSONAndMalformedBinary() {
        XCTAssertNil(PrivilegedInputClient.buildForwardLine(
            sessionID: "s1",
            display: 1,
            data: Data(#"{"type":"key","action":"down","code":"KeyA"}"#.utf8)
        ))
        XCTAssertNil(PrivilegedInputClient.buildForwardLine(
            sessionID: "s1",
            display: 1,
            data: Data("{\"type\":\"key\"}\n{\"session\":\"victim\",\"action\":\"release\"}".utf8)
        ))
        XCTAssertNil(PrivilegedInputClient.buildForwardLine(
            sessionID: "s1",
            display: 1,
            data: Data([0x05, 0x00, 0x00, 0x04, 0x4B])
        ))
        XCTAssertNil(PrivilegedInputClient.buildForwardLine(
            sessionID: "s1",
            display: 1,
            data: Data()
        ))
    }

    func testBuildForwardLineEscapesNewlinesInSessionIDAndForwardsBinaryText() throws {
        let payload = Self.makeText("line1\nline2\rline3")
        let line = try XCTUnwrap(PrivilegedInputClient.buildForwardLine(
            sessionID: "s1\"\n{\"action\":\"release\"}",
            display: 7,
            data: payload
        ))

        XCTAssertTrue(line.hasSuffix("\n"))
        let body = String(line.dropLast())
        XCTAssertFalse(body.contains("\n"))
        XCTAssertFalse(body.contains("\r"))

        let outer = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        XCTAssertEqual(outer["session"] as? String, "s1\"\n{\"action\":\"release\"}")
        let b64 = try XCTUnwrap(outer["payloadB64"] as? String)
        XCTAssertEqual(Data(base64Encoded: b64), payload)
    }

    func testProcessClientStreamRejectsDispatchReleasesHeldAndClosesAfterConsoleUserSwitch() throws {
        var fds: [Int32] = [-1, -1]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds), 0)
        let serverFD = fds[0]
        let clientFD = fds[1]
        defer { Darwin.close(clientFD) }

        let stateLock = NSLock()
        var activeConsoleUID: uid_t = 501
        var dispatchedPayloads: [Data] = []
        var releaseAllCount = 0

        let firstDispatched = expectation(description: "first frame dispatched")
        let streamClosed = expectation(description: "client stream closed after user switch")

        DispatchQueue.global(qos: .userInitiated).async {
            PrivilegedInputDaemon.processClientStream(
                fd: serverFD,
                peerUID: 501,
                isAuthorized: { peerUID in
                    let currentConsoleUID = stateLock.withLock { activeConsoleUID }
                    return PrivilegedInputDaemon.isAuthorizedPeerUID(
                        peerUID,
                        consoleUID: currentConsoleUID,
                        hasConsoleUser: true
                    )
                },
                onRelease: { _ in },
                onDispatch: { _, _, payload in
                    stateLock.withLock {
                        dispatchedPayloads.append(payload)
                    }
                    firstDispatched.fulfill()
                },
                onReleaseAll: {
                    stateLock.withLock {
                        releaseAllCount += 1
                    }
                }
            )
            streamClosed.fulfill()
        }

        let firstLine = try XCTUnwrap(PrivilegedInputClient.buildForwardLine(
            sessionID: "s1",
            display: 1,
            data: Self.makeKeyDown("KeyA")
        ))
        let firstBytes = Array(firstLine.utf8)
        XCTAssertEqual(Darwin.write(clientFD, firstBytes, firstBytes.count), firstBytes.count)
        wait(for: [firstDispatched], timeout: 2.0)

        stateLock.withLock {
            activeConsoleUID = 502
        }

        let secondLine = try XCTUnwrap(PrivilegedInputClient.buildForwardLine(
            sessionID: "s1",
            display: 1,
            data: Self.makeKeyDown("KeyB")
        ))
        let secondBytes = Array(secondLine.utf8)
        XCTAssertEqual(Darwin.write(clientFD, secondBytes, secondBytes.count), secondBytes.count)
        wait(for: [streamClosed], timeout: 2.0)

        let (dispatchedCount, releases) = stateLock.withLock { (dispatchedPayloads.count, releaseAllCount) }
        XCTAssertEqual(dispatchedCount, 1)
        XCTAssertEqual(releases, 1)

        var eofByte: UInt8 = 0
        XCTAssertEqual(Darwin.read(clientFD, &eofByte, 1), 0)
    }

    func testIdleClientRevokedReleasesHeldAndDisconnectsWithoutNewBytes() throws {
        var fds: [Int32] = [-1, -1]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds), 0)
        let serverFD = fds[0]
        let clientFD = fds[1]
        defer { Darwin.close(clientFD) }

        let registry = PrivilegedInputDaemon.ActiveClientRegistry()
        let stateLock = NSLock()
        var activeConsoleUID: uid_t = 501
        var dispatchedCount = 0
        var releaseAllCount = 0

        let firstDispatched = expectation(description: "initial key-down dispatched")
        let streamClosed = expectation(description: "idle client disconnected on revocation")

        DispatchQueue.global(qos: .userInitiated).async {
            PrivilegedInputDaemon.processClientStream(
                fd: serverFD,
                peerUID: 501,
                registry: registry,
                isAuthorized: { peerUID in
                    let currentConsoleUID = stateLock.withLock { activeConsoleUID }
                    return PrivilegedInputDaemon.isAuthorizedPeerUID(
                        peerUID,
                        consoleUID: currentConsoleUID,
                        hasConsoleUser: true
                    )
                },
                onRelease: { _ in },
                onDispatch: { _, _, _ in
                    stateLock.withLock {
                        dispatchedCount += 1
                    }
                    firstDispatched.fulfill()
                },
                onReleaseAll: {
                    stateLock.withLock {
                        releaseAllCount += 1
                    }
                }
            )
            streamClosed.fulfill()
        }

        let keyDownLine = try XCTUnwrap(PrivilegedInputClient.buildForwardLine(
            sessionID: "s1",
            display: 1,
            data: Self.makeKeyDown("ShiftLeft")
        ))
        let bytes = Array(keyDownLine.utf8)
        XCTAssertEqual(Darwin.write(clientFD, bytes, bytes.count), bytes.count)
        wait(for: [firstDispatched], timeout: 2.0)

        stateLock.withLock {
            activeConsoleUID = 502
        }
        let revoked = registry.revokeUnauthorized { peerUID in
            PrivilegedInputDaemon.isAuthorizedPeerUID(peerUID, consoleUID: 502, hasConsoleUser: true)
        }
        XCTAssertEqual(revoked, [serverFD])

        wait(for: [streamClosed], timeout: 2.0)

        let (dispatched, releases) = stateLock.withLock { (dispatchedCount, releaseAllCount) }
        XCTAssertEqual(dispatched, 1)
        XCTAssertEqual(releases, 1)

        var eofByte: UInt8 = 0
        XCTAssertEqual(Darwin.read(clientFD, &eofByte, 1), 0)
    }

    func testIsBinaryReplacedDetectsAtomicReplaceUnchangedMissingAndSignatureGate() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("tr-daemon-id-\(UUID().uuidString)")
        let contentsDir = tempRoot.appendingPathComponent("TailRemote.app/Contents")
        let macosDir = contentsDir.appendingPathComponent("MacOS")
        let execURL = macosDir.appendingPathComponent("TailRemote")
        let plistURL = contentsDir.appendingPathComponent("Info.plist")
        try fm.createDirectory(at: macosDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        try Data("v1".utf8).write(to: execURL)
        let writePlist: (String) throws -> Void = { version in
            let data = try PropertyListSerialization.data(
                fromPropertyList: ["CFBundleShortVersionString": version],
                format: .xml,
                options: 0
            )
            try data.write(to: plistURL, options: .atomic)
        }
        try writePlist("2.4.0")

        let startup = try XCTUnwrap(PrivilegedInputDaemon.BinaryIdentity.capture(atPath: execURL.path))
        XCTAssertEqual(startup.bundleVersion, "2.4.0")

        var verifyCalls = 0
        XCTAssertFalse(PrivilegedInputDaemon.isBinaryReplaced(
            startup: startup,
            executablePath: execURL.path,
            verifySignature: { _ in
                verifyCalls += 1
                return true
            }
        ))
        XCTAssertEqual(verifyCalls, 0)

        let stagedURL = macosDir.appendingPathComponent("TailRemote.new")
        try Data("v2".utf8).write(to: stagedURL)
        XCTAssertEqual(rename(stagedURL.path, execURL.path), 0)

        XCTAssertTrue(PrivilegedInputDaemon.isBinaryReplaced(
            startup: startup,
            executablePath: execURL.path,
            verifySignature: { _ in true }
        ))
        XCTAssertFalse(PrivilegedInputDaemon.isBinaryReplaced(
            startup: startup,
            executablePath: execURL.path,
            verifySignature: { _ in false }
        ))

        let postReplace = try XCTUnwrap(PrivilegedInputDaemon.BinaryIdentity.capture(atPath: execURL.path))
        try writePlist("2.4.1")
        XCTAssertTrue(PrivilegedInputDaemon.isBinaryReplaced(
            startup: postReplace,
            executablePath: execURL.path,
            verifySignature: { _ in true }
        ))

        try fm.removeItem(at: execURL)
        XCTAssertFalse(PrivilegedInputDaemon.isBinaryReplaced(
            startup: startup,
            executablePath: execURL.path,
            verifySignature: { _ in true }
        ))
        XCTAssertNil(PrivilegedInputDaemon.BinaryIdentity.capture(atPath: ""))
    }

    private func bindUnixServer(at path: String) -> Int32 {
        unlink(path)
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return -1 }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        _ = withUnsafeMutablePointer(to: &addr.sun_path.0) { ptr in
            path.withCString { cstr in
                strncpy(ptr, cstr, maxLen - 1)
            }
        }
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, Darwin.listen(fd, 4) == 0 else {
            Darwin.close(fd)
            return -1
        }
        return fd
    }

    private func readOneLine(from fd: Int32) -> String? {
        var buffer = Data()
        var byte: UInt8 = 0
        while Darwin.read(fd, &byte, 1) == 1 {
            buffer.append(byte)
            if byte == 0x0A {
                return String(data: buffer, encoding: .utf8)
            }
        }
        return nil
    }

    func testAcknowledgedHelperTextCompletesDispatchBeforeReturning() throws {
        let path = "/tmp/tr-ack-\(UUID().uuidString.prefix(8)).sock"
        let server = bindUnixServer(at: path)
        XCTAssertGreaterThanOrEqual(server, 0)
        defer { Darwin.close(server); unlink(path) }
        let dispatched = expectation(description: "real helper stream dispatched text and returned ACK")
        let ended = expectation(description: "disposable client closed and helper drained")
        let lock = NSLock()
        var frames: [Data] = []
        DispatchQueue.global().async {
            let fd = Darwin.accept(server, nil, nil)
            guard fd >= 0 else { XCTFail("accept failed"); dispatched.fulfill(); ended.fulfill(); return }
            PrivilegedInputDaemon.processClientStream(fd: fd, peerUID: 501, isAuthorized: { _ in true },
                onRelease: { _ in }, onDispatch: { _, _, data in
                    lock.withLock { frames.append(data) }
                    dispatched.fulfill()
                }, onReleaseAll: { ended.fulfill() })
        }
        var client: PrivilegedInputClient? = PrivilegedInputClient(socketPath: path)
        let data = Self.makeText("中")
        XCTAssertTrue(client!.forward(sessionID: "own-test", display: 1, data: data, waitForAck: true))
        XCTAssertEqual(lock.withLock { frames }, [data], "not just sent: helper completed dispatch")
        wait(for: [dispatched], timeout: 1)
        client = nil
        wait(for: [ended], timeout: 1)
    }

    func testMissingHelperAckTimesOutWithoutReplayingText() throws {
        let path = "/tmp/tr-ack-\(UUID().uuidString.prefix(8)).sock"
        let server = bindUnixServer(at: path)
        XCTAssertGreaterThanOrEqual(server, 0)
        defer { Darwin.close(server); unlink(path) }
        let ended = expectation(description: "unacknowledged helper connection closes")
        let lock = NSLock()
        var lines = 0
        DispatchQueue.global().async {
            let fd = Darwin.accept(server, nil, nil)
            guard fd >= 0 else { XCTFail("accept failed"); ended.fulfill(); return }
            defer { Darwin.close(fd); ended.fulfill() }
            while self.readOneLine(from: fd) != nil { lock.withLock { lines += 1 } }
        }
        let client = PrivilegedInputClient(socketPath: path)
        let start = DispatchTime.now().uptimeNanoseconds
        XCTAssertFalse(client.forward(sessionID: "own-test", display: 1, data: Self.makeText("a"), waitForAck: true))
        XCTAssertLessThan(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9, 1.0)
        wait(for: [ended], timeout: 1)
        XCTAssertEqual(lock.withLock { lines }, 1, "no replay of possibly executed text")
    }

    func testCallerDisconnectDuringAcknowledgedDispatchDoesNotTerminateHelper() throws {
        var fds: [Int32] = [-1, -1]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds), 0)
        let line = try XCTUnwrap(PrivilegedInputClient.buildForwardLine(sessionID: "own-test", display: 1,
            data: Self.makeText("a"), acknowledge: true))
        let bytes = Array(line.utf8)
        XCTAssertEqual(Darwin.write(fds[1], bytes, bytes.count), bytes.count)
        var dispatches = 0, released = false
        PrivilegedInputDaemon.processClientStream(fd: fds[0], peerUID: 501, isAuthorized: { _ in true },
            onRelease: { _ in }, onDispatch: { _, _, _ in
                dispatches += 1
                Darwin.close(fds[1]) // caller revoked/timed out before the ACK
            }, onReleaseAll: { released = true })
        XCTAssertEqual(dispatches, 1)
        XCTAssertTrue(released, "EPIPE must leave through the helper cleanup path")
    }

    func testPartialHelperWritesAndAckShareOneBudget() throws {
        let path = "/tmp/tr-ack-\(UUID().uuidString.prefix(8)).sock"
        let server = bindUnixServer(at: path)
        XCTAssertGreaterThanOrEqual(server, 0)
        defer { Darwin.close(server); unlink(path) }
        let ended = expectation(description: "slow helper observes connection close")
        DispatchQueue.global().async {
            let fd = Darwin.accept(server, nil, nil)
            guard fd >= 0 else { XCTFail("accept failed"); ended.fulfill(); return }
            defer { Darwin.close(fd); ended.fulfill() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            // Backpressure is deliberate stimulus, not a wait for a guessed
            // state transition. Never ACK; the caller has one total budget.
            let until = DispatchTime.now().uptimeNanoseconds + 2_000_000_000
            while DispatchTime.now().uptimeNanoseconds < until {
                if Darwin.read(fd, &buffer, buffer.count) <= 0 { return }
                usleep(30_000)
            }
        }
        let client = PrivilegedInputClient(socketPath: path)
        let start = DispatchTime.now().uptimeNanoseconds
        XCTAssertFalse(client.forward(sessionID: "own-test", display: 1,
            data: Self.makeText("a" + String(repeating: "\u{0301}", count: 30_000)), waitForAck: true))
        XCTAssertLessThan(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9, 0.75)
        wait(for: [ended], timeout: 3)
    }

    func testProgressingHelperCannotExtendBlockingSendPastSharedBudget() throws {
        let path = "/tmp/tr-budget-\(UUID().uuidString.prefix(8)).sock"
        let server = bindUnixServer(at: path)
        XCTAssertGreaterThanOrEqual(server, 0)
        defer { Darwin.close(server); unlink(path) }
        let ended = expectation(description: "slow reader drains the closed transport")
        let lock = NSLock()
        var received = 0
        DispatchQueue.global().async {
            let fd = Darwin.accept(server, nil, nil)
            guard fd >= 0 else { XCTFail("accept failed"); ended.fulfill(); return }
            defer { Darwin.close(fd); ended.fulfill() }
            var noSignal: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
            guard self.readOneLine(from: fd) != nil else { return }
            var ack: UInt8 = 0x06
            guard Darwin.send(fd, &ack, 1, 0) == 1 else { return }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = Darwin.read(fd, &buffer, buffer.count)
                if count <= 0 { return }
                lock.withLock { received += count }
                // Frequent progress keeps a blocking Darwin send asleep even
                // though SO_SNDTIMEO is shorter than the whole transfer.
                usleep(50_000)
            }
        }
        let client = PrivilegedInputClient(socketPath: path)
        XCTAssertTrue(client.forward(sessionID: "warmup", display: 1, data: Self.makeText("a"), waitForAck: true))
        let payload = Self.makeText("a" + String(repeating: "\u{0301}", count: 30_000))
        var ioStart: UInt64 = 0
        XCTAssertFalse(client.forward(sessionID: "budget", display: 1, data: payload,
            willSend: { ioStart = DispatchTime.now().uptimeNanoseconds }, waitForAck: true))
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - ioStart) / 1e9
        print("HELPER_PROGRESS_BUDGET ioSeconds=\(elapsed)")
        XCTAssertLessThan(elapsed, 0.5, "250ms shared transport budget plus scheduling observation margin")
        wait(for: [ended], timeout: 3)
        XCTAssertGreaterThan(lock.withLock { received }, 4096, "exercise partial progress rather than only an idle ACK")
    }

    func testCancelledHelperAckClosesWithoutWaitingForBudgetOrReplaying() throws {
        let path = "/tmp/tr-cancel-\(UUID().uuidString.prefix(8)).sock"
        let server = bindUnixServer(at: path)
        XCTAssertGreaterThanOrEqual(server, 0)
        defer { Darwin.close(server); unlink(path) }
        let ended = expectation(description: "cancelled helper observes EOF")
        let returned = expectation(description: "cancelled forward returns")
        let entered = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var lines = 0
        DispatchQueue.global().async {
            let fd = Darwin.accept(server, nil, nil)
            guard fd >= 0 else { XCTFail("accept failed"); ended.fulfill(); return }
            defer { Darwin.close(fd); ended.fulfill() }
            while self.readOneLine(from: fd) != nil {
                lock.withLock { lines += 1 }
                entered.signal()
            }
        }
        let client = PrivilegedInputClient(socketPath: path)
        let task = Task.detached {
            XCTAssertFalse(client.forward(sessionID: "cancel", display: 1, data: Self.makeText("a"), waitForAck: true))
            returned.fulfill()
        }
        XCTAssertEqual(entered.wait(timeout: .now() + 2), .success)
        let cancelledAt = DispatchTime.now().uptimeNanoseconds
        task.cancel()
        wait(for: [returned], timeout: 1)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - cancelledAt) / 1e9
        print("HELPER_CANCEL_BUDGET cancellationSeconds=\(elapsed)")
        XCTAssertLessThan(elapsed, 0.2, "cancellation must interrupt the transport wait")
        wait(for: [ended], timeout: 1)
        XCTAssertEqual(lock.withLock { lines }, 1, "never replay an uncertain character")
    }

    func testPartialHelperWritesDeliverExactlyOneCompleteLineBeforeAck() async throws {
        let path = "/tmp/tr-partial-\(UUID().uuidString.prefix(8)).sock"
        let server = bindUnixServer(at: path)
        XCTAssertGreaterThanOrEqual(server, 0)
        defer { Darwin.close(server); unlink(path) }
        let payload = Self.makeText("a" + String(repeating: "\u{0301}", count: 30_000))
        let expected = try XCTUnwrap(PrivilegedInputClient.buildForwardLine(
            sessionID: "partial", display: 1, data: payload, acknowledge: true))
        let expectedWire = Data(expected.utf8)
        let prepared = DispatchSemaphore(value: 0)
        let reader = Task.detached { () throws -> (bytes: Data, capacity: Int32, queued: Int32,
            readyAt: UInt64, fullAt: UInt64, lineAt: UInt64, ackAt: UInt64, ackReturnedAt: UInt64) in
            func require(_ condition: Bool, _ phase: String) throws {
                guard condition else {
                    throw NSError(domain: "HelperPositiveFixture", code: Int(errno),
                        userInfo: [NSLocalizedDescriptionKey: phase])
                }
            }
            var incoming = pollfd(fd: server, events: Int16(POLLIN), revents: 0)
            try require(Darwin.poll(&incoming, 1, 1_000) == 1, "accept readiness")
            let fd = Darwin.accept(server, nil, nil)
            try require(fd >= 0, "accept")
            defer { Darwin.close(fd) }
            var noSignal: Int32 = 1
            try require(setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size)) == 0, "SO_NOSIGPIPE")
            var capacity: Int32 = 4096
            try require(setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &capacity, socklen_t(MemoryLayout<Int32>.size)) == 0, "SO_RCVBUF")
            var size = socklen_t(MemoryLayout<Int32>.size)
            try require(getsockopt(fd, SOL_SOCKET, SO_RCVBUF, &capacity, &size) == 0, "receive capacity")
            var lowWater = capacity
            try require(setsockopt(fd, SOL_SOCKET, SO_RCVLOWAT, &lowWater, socklen_t(MemoryLayout<Int32>.size)) == 0, "full-buffer readiness")
            var timeout = timeval(tv_sec: 1, tv_usec: 0)
            try require(setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0, "fixture read timeout")
            let readyAt = DispatchTime.now().uptimeNanoseconds
            prepared.signal()

            // Publish only after configuring this private socket. Observe a
            // full receive window before draining, rather than pacing reads
            // with scheduler-dependent sleeps inside the client's budget.
            incoming = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            try require(Darwin.poll(&incoming, 1, 1_000) == 1, "full-buffer wait")
            var queued: Int32 = 0
            try require(getsockopt(fd, SOL_SOCKET, SO_NREAD, &queued, &size) == 0, "queued bytes")
            try require(queued >= capacity && Int(queued) < expectedWire.count, "backpressure before a complete line")
            let fullAt = DispatchTime.now().uptimeNanoseconds
            lowWater = 1
            try require(setsockopt(fd, SOL_SOCKET, SO_RCVLOWAT, &lowWater, socklen_t(MemoryLayout<Int32>.size)) == 0, "drain remaining bytes")
            var bytes = Data()
            var chunk = [UInt8](repeating: 0, count: 4096)
            while bytes.last != 0x0A {
                let count = Darwin.read(fd, &chunk, chunk.count)
                try require(count > 0, "complete line before EOF")
                bytes.append(contentsOf: chunk.prefix(count))
            }
            let lineAt = DispatchTime.now().uptimeNanoseconds
            let object = (try? JSONSerialization.jsonObject(with: bytes)) as? NSDictionary
            let expectedFields = try JSONSerialization.jsonObject(with: expectedWire) as? NSDictionary
            try require(String(data: bytes, encoding: .utf8) != nil && object != nil && object == expectedFields
                && bytes.filter { $0 == 0x0A }.count == 1, "exact UTF-8 payload in one NDJSON line")
            var ack: UInt8 = 0x06
            let ackAt = DispatchTime.now().uptimeNanoseconds
            try require(Darwin.send(fd, &ack, 1, 0) == 1, "ACK after validating the complete line")
            let ackReturnedAt = DispatchTime.now().uptimeNanoseconds
            var extra: UInt8 = 0
            try require(Darwin.read(fd, &extra, 1) == 0, "no extra line after ACK")
            return (bytes, capacity, queued, readyAt, fullAt, lineAt, ackAt, ackReturnedAt)
        }
        var client: PrivilegedInputClient? = PrivilegedInputClient(socketPath: path)
        var wasPrepared = false
        var publishedAt: UInt64 = 0
        let start = DispatchTime.now().uptimeNanoseconds
        let forwarded = client!.forward(sessionID: "partial", display: 1, data: payload, willSend: {
            wasPrepared = prepared.wait(timeout: .now() + 1) == .success
            publishedAt = DispatchTime.now().uptimeNanoseconds
        }, waitForAck: true)
        let returnedAt = DispatchTime.now().uptimeNanoseconds
        client = nil
        let receipt = try await reader.value
        let trace: [String: Any] = ["start": start, "prepared": receipt.readyAt, "published": publishedAt,
            "full": receipt.fullAt, "completeLine": receipt.lineAt, "ackStarted": receipt.ackAt, "ackSent": receipt.ackReturnedAt,
            "clientReturned": returnedAt, "capacity": receipt.capacity, "queuedBeforeDrain": receipt.queued,
            "wireBytes": receipt.bytes.count, "payloadBytes": payload.count, "forwarded": forwarded]
        let traceJSON = try JSONSerialization.data(withJSONObject: trace, options: [.sortedKeys])
        print("HELPER_POSITIVE_READY " + String(decoding: traceJSON, as: UTF8.self))
        XCTAssertTrue(wasPrepared)
        XCTAssertTrue(forwarded)
        XCTAssertGreaterThanOrEqual(receipt.queued, receipt.capacity, "actual receive backpressure")
        XCTAssertLessThan(Int(receipt.queued), expectedWire.count, "observe a prefix before the complete line")
        let object = (try? JSONSerialization.jsonObject(with: receipt.bytes)) as? NSDictionary
        let expectedObject = try XCTUnwrap(JSONSerialization.jsonObject(with: expectedWire) as? NSDictionary)
        XCTAssertEqual(object, expectedObject, "partial writes must neither omit nor duplicate payload bytes")
        XCTAssertEqual(receipt.bytes.filter { $0 == 0x0A }.count, 1, "exactly one complete NDJSON line")
        let encodedPayload: String = try XCTUnwrap(object?.object(forKey: "payloadB64") as? String)
        XCTAssertEqual(Data(base64Encoded: encodedPayload), payload, "preserve the original UTF-8 combining sequence")
        XCTAssertLessThanOrEqual(receipt.ackAt, returnedAt, "forward really waits for the complete-line ACK")
    }

    func testLateHelperAckUsesRemainingBudgetAndCannotAcknowledgeNextForward() throws {
        let path = "/tmp/tr-late-\(UUID().uuidString.prefix(8)).sock"
        let server = bindUnixServer(at: path)
        XCTAssertGreaterThanOrEqual(server, 0)
        defer { Darwin.close(server); unlink(path) }
        let ended = expectation(description: "late and invalid ACK connections both close")
        DispatchQueue.global().async {
            defer { ended.fulfill() }
            for ack: UInt8 in [0x06, 0x15] {
                let fd = Darwin.accept(server, nil, nil)
                guard fd >= 0 else { XCTFail("accept failed"); return }
                var noSignal: Int32 = 1
                setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
                XCTAssertNotNil(self.readOneLine(from: fd))
                if ack == 0x06 { usleep(150_000) }
                var byte = ack
                _ = Darwin.send(fd, &byte, 1, 0)
                XCTAssertNil(self.readOneLine(from: fd), "failed ACK must close without replay")
                Darwin.close(fd)
            }
        }
        let client = PrivilegedInputClient(socketPath: path)
        let start = DispatchTime.now().uptimeNanoseconds
        XCTAssertFalse(client.forward(sessionID: "late", display: 1, data: Self.makeText("a"),
            willSend: { usleep(150_000) }, waitForAck: true), "ACK cannot receive a new 250ms after sending")
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
        XCTAssertGreaterThan(elapsed, 0.2)
        XCTAssertLessThan(elapsed, 0.5)
        XCTAssertFalse(client.forward(sessionID: "next", display: 1, data: Self.makeText("b"), waitForAck: true),
            "the late 0x06 must not acknowledge a new connection's rejected character")
        wait(for: [ended], timeout: 2)
    }

    func testCancelledPartialHelperWriteClosesIncompleteLineWithoutReplay() throws {
        let path = "/tmp/tr-write-\(UUID().uuidString.prefix(8)).sock"
        let server = bindUnixServer(at: path)
        XCTAssertGreaterThanOrEqual(server, 0)
        defer { Darwin.close(server); unlink(path) }
        let ended = expectation(description: "cancelled partial line drains to EOF")
        let returned = expectation(description: "cancelled partial writer returns")
        let hasBytes = DispatchSemaphore(value: 0)
        let drain = DispatchSemaphore(value: 0)
        let payload = Self.makeText("a" + String(repeating: "\u{0301}", count: 30_000))
        let expected = try XCTUnwrap(PrivilegedInputClient.buildForwardLine(
            sessionID: "cancel-write", display: 1, data: payload, acknowledge: true))
        DispatchQueue.global().async {
            let fd = Darwin.accept(server, nil, nil)
            guard fd >= 0 else { XCTFail("accept failed"); ended.fulfill(); return }
            defer { Darwin.close(fd); ended.fulfill() }
            var byte: UInt8 = 0
            XCTAssertEqual(Darwin.recv(fd, &byte, 1, MSG_PEEK), 1)
            hasBytes.signal()
            XCTAssertEqual(drain.wait(timeout: .now() + 2), .success)
            var bytes = Data()
            var chunk = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = Darwin.read(fd, &chunk, chunk.count)
                if count <= 0 { break }
                bytes.append(contentsOf: chunk.prefix(count))
            }
            XCTAssertFalse(bytes.isEmpty)
            XCTAssertLessThan(bytes.count, expected.utf8.count)
            XCTAssertFalse(bytes.contains(0x0A), "never finish or replay a cancelled character")
        }
        let client = PrivilegedInputClient(socketPath: path)
        let task = Task.detached {
            XCTAssertFalse(client.forward(sessionID: "cancel-write", display: 1, data: payload, waitForAck: true))
            returned.fulfill()
        }
        XCTAssertEqual(hasBytes.wait(timeout: .now() + 2), .success)
        let cancelledAt = DispatchTime.now().uptimeNanoseconds
        task.cancel()
        wait(for: [returned], timeout: 1)
        XCTAssertLessThan(Double(DispatchTime.now().uptimeNanoseconds - cancelledAt) / 1e9, 0.2)
        drain.signal()
        wait(for: [ended], timeout: 1)
    }

    func testInterruptedHelperAckWaitKeepsOriginalDeadline() throws {
        // Only this test process changes its handler; restore it after the
        // dedicated target thread has exited. No signals reach the real app.
        var action = sigaction()
        action.__sigaction_u.__sa_handler = { _ in }
        sigemptyset(&action.sa_mask)
        var previous = sigaction()
        XCTAssertEqual(sigaction(SIGUSR1, &action, &previous), 0)
        defer { _ = sigaction(SIGUSR1, &previous, nil) }
        let path = "/tmp/tr-eintr-\(UUID().uuidString.prefix(8)).sock"
        let server = bindUnixServer(at: path)
        XCTAssertGreaterThanOrEqual(server, 0)
        defer { Darwin.close(server); unlink(path) }
        let ended = expectation(description: "interrupted helper stream sees EOF")
        let returned = expectation(description: "interrupted ACK wait exhausts original deadline")
        let exited = expectation(description: "signal target thread exited")
        let received = DispatchSemaphore(value: 0)
        let mayExit = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var target: pthread_t?
        DispatchQueue.global().async {
            let fd = Darwin.accept(server, nil, nil)
            guard fd >= 0 else { XCTFail("accept failed"); ended.fulfill(); return }
            defer { Darwin.close(fd); ended.fulfill() }
            XCTAssertNotNil(self.readOneLine(from: fd))
            received.signal()
            XCTAssertNil(self.readOneLine(from: fd), "EINTR must not replay the line")
        }
        let client = PrivilegedInputClient(socketPath: path)
        Thread.detachNewThread {
            lock.withLock { target = pthread_self() }
            var mask = sigset_t()
            sigemptyset(&mask)
            sigaddset(&mask, SIGUSR1)
            var previousMask = sigset_t()
            pthread_sigmask(SIG_UNBLOCK, &mask, &previousMask)
            defer { pthread_sigmask(SIG_SETMASK, &previousMask, nil); exited.fulfill() }
            let start = DispatchTime.now().uptimeNanoseconds
            XCTAssertFalse(client.forward(sessionID: "eintr", display: 1, data: Self.makeText("a"), waitForAck: true))
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
            XCTAssertGreaterThan(elapsed, 0.2, "an interrupted wait retries until the same deadline")
            XCTAssertLessThan(elapsed, 0.5)
            returned.fulfill()
            _ = mayExit.wait(timeout: .now() + 2) // keep pthread_t valid even on an early failure
        }
        XCTAssertEqual(received.wait(timeout: .now() + 2), .success)
        if let thread = lock.withLock({ target }) {
            for _ in 0..<8 {
                XCTAssertEqual(pthread_kill(thread, SIGUSR1), 0)
                usleep(15_000)
            }
        } else { XCTFail("missing target thread") }
        wait(for: [returned], timeout: 1)
        mayExit.signal()
        wait(for: [ended, exited], timeout: 1)
    }

    func testFullHelperListenQueueFailsClosedWithinSharedBudget() throws {
        let path = "/tmp/tr-connect-\(UUID().uuidString.prefix(8)).sock"
        let server = bindUnixServer(at: path)
        XCTAssertGreaterThanOrEqual(server, 0)
        defer { Darwin.close(server); unlink(path) }
        var queued: [Int32] = []
        defer { for fd in queued { Darwin.close(fd) } }
        var saturated = false
        for _ in 0..<16 {
            let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            XCTAssertGreaterThanOrEqual(fd, 0)
            guard fd >= 0 else { return }
            queued.append(fd)
            XCTAssertEqual(fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) | O_NONBLOCK), 0)
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            let pathCapacity = MemoryLayout.size(ofValue: address.sun_path)
            _ = withUnsafeMutablePointer(to: &address.sun_path.0) { pointer in
                path.withCString { strncpy(pointer, $0, pathCapacity - 1) }
            }
            let result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            if result != 0 {
                let error = errno
                print("HELPER_FULL_QUEUE successfulConnections=\(queued.count - 1) errno=\(error)")
                XCTAssertGreaterThanOrEqual(queued.count - 1, 4, "saturate an existing listener rather than a missing socket")
                XCTAssertTrue([EAGAIN, EWOULDBLOCK, EINPROGRESS, ECONNREFUSED].contains(error), "full queue errno=\(error)")
                saturated = true
                break
            }
        }
        XCTAssertTrue(saturated, "fixture must fill the Unix listener queue")
        let unblock = DispatchSemaphore(value: 0)
        let ended = expectation(description: "listener fixture cleanup completed")
        DispatchQueue.global().async {
            // A blocking implementation gets a bounded escape so the red
            // regression can finish; the fixed client fails before this.
            _ = unblock.wait(timeout: .now() + .milliseconds(600))
            let fd = Darwin.accept(server, nil, nil)
            if fd >= 0 { Darwin.close(fd) }
            ended.fulfill()
        }
        let client = PrivilegedInputClient(socketPath: path)
        var willSend = false
        let start = DispatchTime.now().uptimeNanoseconds
        XCTAssertFalse(client.forward(sessionID: "full", display: 1, data: Self.makeText("a"),
            willSend: { willSend = true }, waitForAck: true))
        XCTAssertLessThan(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9, 0.5)
        XCTAssertFalse(willSend, "an unconnected socket must never be used to forward input")
        unblock.signal()
        wait(for: [ended], timeout: 1)
    }

    func testPrivilegedInputClientReconnectsAfterDaemonRespawn() throws {
        let sockPath = "/tmp/tr-daemon-\(UInt32.random(in: 10000...99999)).sock"
        defer { unlink(sockPath) }

        let server1 = bindUnixServer(at: sockPath)
        XCTAssertGreaterThanOrEqual(server1, 0)

        let client = PrivilegedInputClient(socketPath: sockPath)
        let payload1 = Self.makeKeyDown("KeyA")
        let firstReceived = expectation(description: "first server received event")
        var accepted1: Int32 = -1
        DispatchQueue.global(qos: .userInitiated).async {
            accepted1 = Darwin.accept(server1, nil, nil)
            if accepted1 >= 0, let line = self.readOneLine(from: accepted1),
               line.contains(payload1.base64EncodedString()) {
                firstReceived.fulfill()
            }
        }

        XCTAssertTrue(client.forward(sessionID: "s1", display: 1, data: payload1))
        wait(for: [firstReceived], timeout: 2.0)

        Darwin.close(accepted1)
        Darwin.close(server1)
        unlink(sockPath)

        let droppedPayload = Self.makeKeyDown("KeyB")
        XCTAssertFalse(client.forward(sessionID: "s1", display: 1, data: droppedPayload))

        let server2 = bindUnixServer(at: sockPath)
        XCTAssertGreaterThanOrEqual(server2, 0)
        defer { Darwin.close(server2) }

        let payload3 = Self.makeKeyDown("KeyC")
        let secondReceived = expectation(description: "respawned server received event")
        var accepted2: Int32 = -1
        DispatchQueue.global(qos: .userInitiated).async {
            accepted2 = Darwin.accept(server2, nil, nil)
            if accepted2 >= 0, let line = self.readOneLine(from: accepted2),
               line.contains(payload3.base64EncodedString()) {
                secondReceived.fulfill()
            }
        }

        XCTAssertTrue(client.forward(sessionID: "s1", display: 1, data: payload3))
        wait(for: [secondReceived], timeout: 2.0)

        Darwin.close(accepted2)
        let keyD = Self.makeKeyDown("KeyD")
        let thirdReceived = expectation(description: "immediate reconnect retry received event")
        DispatchQueue.global(qos: .userInitiated).async {
            let accepted3 = Darwin.accept(server2, nil, nil)
            defer { if accepted3 >= 0 { Darwin.close(accepted3) } }
            if accepted3 >= 0, let line = self.readOneLine(from: accepted3),
               line.contains(keyD.base64EncodedString()) {
                thirdReceived.fulfill()
            }
        }

        XCTAssertTrue(client.forward(sessionID: "s1", display: 1, data: keyD))
        wait(for: [thirdReceived], timeout: 2.0)
    }

    func testVerifyOnDiskCodeSignatureUsesPreCapturedRequirementAfterOriginalRemoved() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("tr-sig-\(UUID().uuidString)")
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let origURL = tempDir.appendingPathComponent("orig")
        let replacementURL = tempDir.appendingPathComponent("replacement")
        let wrongIDURL = tempDir.appendingPathComponent("wrong-id")
        let sourceBin = URL(fileURLWithPath: "/usr/bin/true")
        try fm.copyItem(at: sourceBin, to: origURL)
        try fm.copyItem(at: sourceBin, to: replacementURL)
        try fm.copyItem(at: sourceBin, to: wrongIDURL)

        let sign: (URL, String) throws -> Void = { url, identifier in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
            proc.arguments = ["--force", "--sign", "-", "--identifier", identifier, url.path]
            try proc.run()
            proc.waitUntilExit()
            XCTAssertEqual(proc.terminationStatus, 0)
        }
        try sign(origURL, "com.reddawn.tailremote.test.refresh")
        try sign(replacementURL, "com.reddawn.tailremote.test.refresh")
        try sign(wrongIDURL, "com.reddawn.tailremote.test.other")

        var preCapturedReq: SecRequirement?
        let status = SecRequirementCreateWithString(
            #"identifier "com.reddawn.tailremote.test.refresh""# as CFString,
            [],
            &preCapturedReq
        )
        XCTAssertEqual(status, errSecSuccess)
        let requirement = try XCTUnwrap(preCapturedReq)

        // Remove original binary before verifying replacement with the pre-captured requirement.
        try fm.removeItem(at: origURL)

        XCTAssertTrue(PrivilegedInputDaemon.verifyOnDiskCodeSignature(
            atPath: replacementURL.path,
            requirement: requirement
        ))
        XCTAssertFalse(PrivilegedInputDaemon.verifyOnDiskCodeSignature(
            atPath: wrongIDURL.path,
            requirement: requirement
        ))
        XCTAssertFalse(PrivilegedInputDaemon.verifyOnDiskCodeSignature(
            atPath: replacementURL.path,
            requirement: nil
        ))
    }

    func testRefreshShutdownDrainsActiveClientReleaseAllBeforeExit() throws {
        let sockPath = "/tmp/tr-drain-\(UInt32.random(in: 10000...99999)).sock"
        let serverFD = bindUnixServer(at: sockPath)
        XCTAssertGreaterThanOrEqual(serverFD, 0)
        defer { unlink(sockPath) }

        var fds: [Int32] = [-1, -1]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds), 0)
        let workerFD = fds[0]
        let peerFD = fds[1]
        defer { Darwin.close(peerFD) }

        let registry = PrivilegedInputDaemon.ActiveClientRegistry()
        let clientGroup = DispatchGroup()
        let orderLock = NSLock()
        var events: [String] = []

        let keyDownDispatched = expectation(description: "key-down dispatched")
        let shutdownCompleted = expectation(description: "refresh shutdown completed")

        clientGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { clientGroup.leave() }
            PrivilegedInputDaemon.processClientStream(
                fd: workerFD,
                peerUID: 501,
                registry: registry,
                isAuthorized: { _ in true },
                onRelease: { _ in },
                onDispatch: { _, _, _ in
                    keyDownDispatched.fulfill()
                },
                onReleaseAll: {
                    usleep(120_000)
                    DispatchQueue.main.sync {
                        usleep(30_000)
                        orderLock.withLock { events.append("releaseAll") }
                    }
                }
            )
        }

        let keyDownLine = try XCTUnwrap(PrivilegedInputClient.buildForwardLine(
            sessionID: "s1",
            display: 1,
            data: Self.makeKeyDown("ShiftLeft")
        ))
        let bytes = Array(keyDownLine.utf8)
        XCTAssertEqual(Darwin.write(peerFD, bytes, bytes.count), bytes.count)
        wait(for: [keyDownDispatched], timeout: 2.0)

        DispatchQueue.global(qos: .userInitiated).async {
            PrivilegedInputDaemon.performRefreshShutdown(
                serverFD: serverFD,
                incomingFD: -1,
                socketPath: sockPath,
                registry: registry,
                clientGroup: clientGroup,
                onExit: {
                    orderLock.withLock { events.append("exit") }
                    shutdownCompleted.fulfill()
                }
            )
        }

        wait(for: [shutdownCompleted], timeout: 3.0)
        let recorded = orderLock.withLock { events }
        XCTAssertEqual(recorded, ["releaseAll", "exit"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: sockPath))
    }

    func testLargeBinaryTextFrameAcceptedOverDaemonSocket() throws {
        var fds: [Int32] = [-1, -1]
        XCTAssertEqual(Darwin.socketpair(AF_UNIX, SOCK_STREAM, 0, &fds), 0)
        let serverFD = fds[0]
        let clientFD = fds[1]
        defer { Darwin.close(clientFD) }

        let largeText = String(repeating: "a", count: 50_000)
        let textBytes = Array(largeText.utf8)
        var frame = Data(capacity: 3 + textBytes.count)
        frame.append(0x07)
        var leLen = UInt16(textBytes.count).littleEndian
        withUnsafeBytes(of: &leLen) { frame.append(contentsOf: $0) }
        frame.append(contentsOf: textBytes)

        let line = try XCTUnwrap(PrivilegedInputClient.buildForwardLine(sessionID: "s-large", display: 1, data: frame))
        XCTAssertGreaterThan(line.utf8.count, 65_536)

        let dispatched = expectation(description: "large binary text frame dispatched")
        var receivedData: Data?
        DispatchQueue.global(qos: .userInitiated).async {
            PrivilegedInputDaemon.processClientStream(
                fd: serverFD,
                peerUID: getuid(),
                isAuthorized: { _ in true },
                onRelease: { _ in },
                onDispatch: { _, _, data in
                    receivedData = data
                    dispatched.fulfill()
                },
                onReleaseAll: {}
            )
        }

        let wireBytes = Array(line.utf8)
        var offset = 0
        while offset < wireBytes.count {
            let n = wireBytes.withUnsafeBytes { raw in
                Darwin.write(clientFD, raw.baseAddress!.advanced(by: offset), wireBytes.count - offset)
            }
            XCTAssertGreaterThan(n, 0)
            offset += n
        }
        Darwin.shutdown(clientFD, SHUT_WR)

        wait(for: [dispatched], timeout: 3.0)
        XCTAssertEqual(receivedData, frame)
    }
}
