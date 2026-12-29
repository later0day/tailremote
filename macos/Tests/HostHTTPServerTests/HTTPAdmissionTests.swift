import Foundation
import XCTest
@testable import TailRemote

private actor AdmissionHandlerCount {
    private(set) var value = 0
    func entered() { value += 1 }
}

private final class AdmissionClients {
    private var clients: [TCPClient] = []
    func connect(_ port: UInt16) throws -> TCPClient {
        let client = try TCPClient(port: port)
        clients.append(client)
        return client
    }
    func close() { for client in clients { client.close() }; clients.removeAll() }
}

final class HTTPAdmissionTests: XCTestCase {
    private let partial = "GET / HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\nX-Partial: a"
    private let complete = "GET / HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n"

    private func eventually(_ message: String, _ condition: () async -> Bool) async throws {
        let end = DispatchTime.now() + 3
        while DispatchTime.now() < end {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail(message)
        throw SocketFailure(message)
    }

    private func withServers(
        _ admission: HTTPConnectionAdmission, count: Int = 1,
        headerTimeout: TimeInterval = 15, idleTimeout: TimeInterval = 300,
        handler: @escaping TailHTTPServer.Handler = { _ in .init(status: 200, type: "text/plain", body: Data("ok".utf8)) },
        body: ([TailHTTPServer], [UInt16], AdmissionClients, AdmissionHandlerCount) async throws -> Void
    ) async throws {
        let counter = AdmissionHandlerCount()
        let servers = (0..<count).map { _ in
            TailHTTPServer(host: "127.0.0.1", port: 0, timeout: idleTimeout,
                           admission: admission, headerTimeout: headerTimeout)
        }
        let tasks = servers.map { server in Task {
            try await server.run { request in
                await counter.entered()
                return await handler(request)
            }
        } }
        let clients = AdmissionClients()
        do {
            var ports: [UInt16] = []
            for server in servers {
                try await server.waitUntilListening()
                let bound = await server.listeningPort
                ports.append(try XCTUnwrap(bound))
            }
            try await body(servers, ports, clients, counter)
            for server in servers { await server.stop() }
            for task in tasks { try await task.value }
            clients.close()
            XCTAssertEqual(admission.activeCount, 0, "stop must drain serving and actor-handoff reservations")
            for server in servers {
                let active = await server.activeConnectionCount
                let port = await server.listeningPort
                XCTAssertEqual(active, 0)
                XCTAssertNil(port)
            }
        } catch {
            clients.close()
            for server in servers { await server.stop() }
            for task in tasks { _ = await task.result }
            throw error
        }
    }

    func testShared64ConnectionBudgetRejectsBeforeHandlerAndReusesSlots() async throws {
        XCTAssertEqual(HTTPConnectionAdmission.shared.capacity, 64)
        let admission = HTTPConnectionAdmission(capacity: 64)
        try await withServers(admission, count: 2) { servers, ports, clients, counter in
            var accepted: [TCPClient] = []
            for i in 0..<64 {
                let client = try clients.connect(ports[i % 2])
                try client.write(self.partial)
                accepted.append(client)
            }
            try await self.eventually("both listeners must really hold the 64 accepted sockets") {
                let a = await servers[0].activeConnectionCount
                let b = await servers[1].activeConnectionCount
                return a == 32 && b == 32 && admission.activeCount == 64
            }
            let before = await counter.value
            XCTAssertEqual(before, 0)
            let overflow = try clients.connect(ports[1])
            try await self.eventually("the shared gate must reject the excess connection") { admission.rejectedCount == 1 }
            XCTAssertTrue(try overflow.peerClosed(), "a TCP handshake alone must not pass admission")
            XCTAssertEqual(admission.activeCount, 64)
            let rejectedHandlerCount = await counter.value
            XCTAssertEqual(rejectedHandlerCount, 0)

            // Rejection must not disturb an accepted request, even at capacity.
            try accepted[0].write("\r\n\r\n")
            XCTAssertEqual(try accepted[0].response().status, 200)
            try await self.eventually("a completed/cancelled socket must return exactly one slot") { admission.activeCount == 63 }
            let replacement = try clients.connect(ports[1])
            try replacement.write(self.complete)
            XCTAssertEqual(try replacement.response().status, 200)
            try await self.eventually("replacement must finish without leaking a slot") { admission.activeCount == 63 }
            let served = await counter.value
            XCTAssertEqual(served, 2)

            await servers[0].stop()
            XCTAssertEqual(admission.activeCount, 32, "stopping one listener must not release another listener's resources")
            let other = await servers[1].activeConnectionCount
            XCTAssertEqual(other, 32)
            print("HTTP_ADMISSION sharedLimit=64 held=64 rejected=1 handlersBefore=0 handlersAfter=2 otherListenerHeld=32")
        }
    }

    func testProgressCannotResetAbsoluteHeaderDeadline() async throws {
        let admission = HTTPConnectionAdmission(capacity: 1)
        try await withServers(admission, headerTimeout: 0.4, idleTimeout: 5) { servers, ports, clients, counter in
            let client = try clients.connect(ports[0])
            try client.write(self.partial)
            try await self.eventually("slow-header socket must really be accepted") { await servers[0].activeConnectionCount == 1 }
            let start = DispatchTime.now()
            var progressWrites = 0
            for _ in 0..<10 {
                try await Task.sleep(for: .milliseconds(80))
                if admission.activeCount == 0 { break }
                do { try client.write("a"); progressWrites += 1 }
                catch { break }
            }
            XCTAssertGreaterThanOrEqual(progressWrites, 2)
            XCTAssertEqual(admission.activeCount, 0, "progress within the 5s idle timeout must not extend the 0.4s header budget")
            let entered = await counter.value
            XCTAssertEqual(entered, 0)
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e9
            XCTAssertLessThan(elapsed, 2)
            print("HTTP_HEADER deadline=0.4 idle=5 progressWrites=\(progressWrites) released=\(admission.activeCount == 0) elapsed=\(elapsed)")
        }
    }

    func testFragmentedHeaderAndLongBodyAndFileResponseRemainValid() async throws {
        let admission = HTTPConnectionAdmission(capacity: 1)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("TailRemote-header-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bytes = Data(repeating: 97, count: 128 * 1024)
        let file = directory.appendingPathComponent("fixture.bin")
        try bytes.write(to: file)
        try await withServers(admission, headerTimeout: 0.4, idleTimeout: 3, handler: { request in
            do {
                if request.path == "/file" {
                    try await Task.sleep(for: .milliseconds(650))
                    return HostResponse(status: 200, headers: ["content-type": "application/octet-stream"], file: try HTTPFileBody(url: file))
                }
                let body = try await request.readBodyData(maxBytes: 16)
                return HostResponse(status: 200, type: "application/octet-stream", body: body)
            } catch { return .error("fixture I/O failed", status: 500) }
        }) { _, ports, clients, counter in
            let upload = try clients.connect(ports[0])
            try upload.write("POST /body HTTP/1.1\r\nHost: localhost\r\nContent-Length: 4\r\nConnection: close\r\n")
            try await Task.sleep(for: .milliseconds(50))
            try upload.write("\r\n")
            let writer = Task { try await Task.sleep(for: .milliseconds(650)); try upload.write("body") }
            let response = try upload.response()
            try await writer.value
            XCTAssertEqual(response.status, 200)
            XCTAssertEqual(response.body, Data("body".utf8))
            try await self.eventually("upload resource must be released") { admission.activeCount == 0 }
            let download = try clients.connect(ports[0])
            try download.write("GET /file HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n")
            let received = try download.response()
            XCTAssertEqual(received.status, 200)
            XCTAssertEqual(received.body, bytes)
            let handled = await counter.value
            XCTAssertEqual(handled, 2)
        }
    }

    func testStopAndPeerCancellationDrainAllReservations() async throws {
        let admission = HTTPConnectionAdmission(capacity: 8)
        try await withServers(admission) { servers, ports, clients, counter in
            var accepted: [TCPClient] = []
            for _ in 0..<8 {
                let client = try clients.connect(ports[0])
                try client.write(self.partial)
                accepted.append(client)
            }
            try await self.eventually("all cancellation controls must be accepted") { await servers[0].activeConnectionCount == 8 }
            accepted[0].close(reset: true)
            accepted[1].close()
            async let first: Void = servers[0].stop()
            async let second: Void = servers[0].stop()
            _ = await (first, second)
            XCTAssertEqual(admission.activeCount, 0)
            let entered = await counter.value
            XCTAssertEqual(entered, 0)
            do {
                try await servers[0].run { _ in .error("must not restart", status: 500) }
                XCTFail("stopped listener must not restart")
            } catch is CancellationError { }
        }
    }

    func testPendingHandoffLeaseIsNotReleasedByScopeStopOrDoubleRelease() async throws {
        let admission = HTTPConnectionAdmission(capacity: 1)
        let scope = HTTPConnectionAdmission.Scope(admission)
        let lease = try XCTUnwrap(scope.acquire())
        scope.close()
        XCTAssertNil(scope.acquire())
        XCTAssertEqual(admission.activeCount, 1, "stop cannot release a resource still owned by an actor handoff")
        lease.release()
        lease.release()
        await scope.waitUntilEmpty()
        XCTAssertEqual(admission.activeCount, 0)
        let otherScope = HTTPConnectionAdmission.Scope(admission)
        let replacement = try XCTUnwrap(otherScope.acquire())
        replacement.release()
        otherScope.close()
        await otherScope.waitUntilEmpty()
        XCTAssertEqual(admission.activeCount, 0)
    }

    func testCancellingRunTaskDrainsItsListenerAndConnections() async throws {
        let admission = HTTPConnectionAdmission(capacity: 1)
        let server = TailHTTPServer(host: "127.0.0.1", port: 0, admission: admission)
        let run = Task { try await server.run { _ in .error("incomplete header must not enter", status: 500) } }
        var client: TCPClient?
        do {
            try await server.waitUntilListening()
            let port = await server.listeningPort
            client = try TCPClient(port: XCTUnwrap(port))
            try client!.write(partial)
            try await eventually("cancellation control must really be accepted") { await server.activeConnectionCount == 1 }
            run.cancel()
            try await eventually("run cancellation must close the listener and drain its resources") {
                let port = await server.listeningPort
                return port == nil && admission.activeCount == 0
            }
            _ = await run.result
            client?.close()
        } catch {
            client?.close()
            await server.stop()
            _ = await run.result
            throw error
        }
    }
}
