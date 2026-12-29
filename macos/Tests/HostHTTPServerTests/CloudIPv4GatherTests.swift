import CTailRTC
import Darwin
import Foundation
import XCTest
@testable import TailRemote

final class CloudIPv4GatherTests: XCTestCase {
    private actor DNSProbe {
        var started = false
        var cancelled = false
        func resolve() async -> [IPv4STUNEndpoint] {
            started = true
            do { try await Task.sleep(nanoseconds: 60_000_000_000) }
            catch { cancelled = true }
            return []
        }
    }

    @MainActor
    func testRevocationDuringDNSCancelsResolverAndClosesRealRegistry() async throws {
        let probe = DNSProbe()
        var seen: TailRTCSession?
        let media = MediaEngine(backend: TailRTCBackend(useSystemAudioCapture: false), offerNegotiator: { transport, options, _ in
            seen = transport
            transport.cloudSTUNResolver = { await probe.resolve() }
            return try await transport.negotiateOffer(options, onNegotiated: nil)
        }, activityHandler: { _ in })
        grant(media)
        let task = offer(media)
        let deadline = ContinuousClock.now + .seconds(2)
        while !(await probe.started), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        let started = await probe.started
        XCTAssertTrue(started)
        XCTAssertEqual(media.sessionCount, 1)
        XCTAssertTrue(media.revokeCloudViewer("gather-viewer"))
        do { _ = try await task.value; XCTFail("revoked DNS negotiation returned an answer") } catch {}
        let cancelled = await probe.cancelled
        XCTAssertTrue(cancelled)
        XCTAssertNil(seen?.rtc)
        XCTAssertEqual(media.sessionCount, 0)
    }

    @MainActor
    func testRevocationAndRequestCancellationDuringUDPGatherCloseSocketAndCannotPublishLateAnswer() async throws {
        for revoke in [true, false] {
            let server = socket(AF_INET, SOCK_DGRAM, 0)
            XCTAssertGreaterThanOrEqual(server, 0)
            defer { close(server) }
            var endpoint = sockaddr_in()
            endpoint.sin_family = sa_family_t(AF_INET)
            endpoint.sin_addr.s_addr = inet_addr("127.0.0.1")
            XCTAssertEqual(withUnsafePointer(to: &endpoint) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(server, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }, 0)
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            XCTAssertEqual(withUnsafeMutablePointer(to: &endpoint) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(server, $0, &len) }
            }, 0)
            let port = UInt16(bigEndian: endpoint.sin_port)
            var seen: TailRTCSession?
            let media = MediaEngine(backend: TailRTCBackend(useSystemAudioCapture: false), offerNegotiator: { transport, options, _ in
                seen = transport
                transport.cloudSTUNResolver = { [.init(address: "127.0.0.1", port: port)] }
                return try await transport.negotiateOffer(options, onNegotiated: nil)
            }, activityHandler: { _ in })
            grant(media)
            let task = offer(media)
            let deadline = ContinuousClock.now + .seconds(2)
            var st = tailrtc_stats_t()
            while ContinuousClock.now < deadline {
                if let rtc = seen?.rtc { tailrtc_get_stats(rtc, &st) }
                if st.ipv4_gather_state == TAILRTC_GATHER_PENDING.rawValue { break }
                try await Task.sleep(for: .milliseconds(5))
            }
            XCTAssertEqual(st.ipv4_gather_state, Int32(TAILRTC_GATHER_PENDING.rawValue))
            let transport = try XCTUnwrap(seen), rtc = try XCTUnwrap(transport.rtc)
            let localPort = tailrtc_local_port(rtc)
            let start = ContinuousClock.now
            if revoke { XCTAssertTrue(media.revokeCloudViewer("gather-viewer")) } else { task.cancel() }
            do { _ = try await task.value; XCTFail("cancelled gather returned SDP") } catch {}
            XCTAssertLessThan(start.duration(to: .now), .seconds(1))
            XCTAssertNil(transport.rtc)
            XCTAssertNil(transport.inputSession)
            XCTAssertEqual(media.sessionCount, 0)
            // Rebind the actual dual-stack port: the cancelled gather did not
            // leave a receive thread/socket behind waiting for its timeout.
            let released = socket(AF_INET6, SOCK_DGRAM, 0)
            defer { close(released) }
            var addr = sockaddr_in6()
            addr.sin6_family = sa_family_t(AF_INET6)
            addr.sin6_port = localPort.bigEndian
            XCTAssertEqual(withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(released, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) }
            }, 0)
        }
    }

    @MainActor
    func testNeitherFamilyReachableActuallyTimesOutAndClosesTransport() async throws {
        // Both real UDP endpoints receive but never answer ICE. No browser or
        // test fixture closes the RTC; the production 15 s watchdog must do it.
        let v4 = socket(AF_INET, SOCK_DGRAM, 0), v6 = socket(AF_INET6, SOCK_DGRAM, 0)
        defer { close(v4); close(v6) }
        var a4 = sockaddr_in(), a6 = sockaddr_in6()
        a4.sin_family = sa_family_t(AF_INET)
        a4.sin_addr.s_addr = inet_addr("127.0.0.1")
        a6.sin6_family = sa_family_t(AF_INET6)
        a6.sin6_addr = in6addr_loopback
        XCTAssertEqual(withUnsafePointer(to: &a4) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.bind(v4, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }, 0)
        XCTAssertEqual(withUnsafePointer(to: &a6) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.bind(v6, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) } }, 0)
        var n4 = socklen_t(MemoryLayout<sockaddr_in>.size), n6 = socklen_t(MemoryLayout<sockaddr_in6>.size)
        XCTAssertEqual(withUnsafeMutablePointer(to: &a4) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(v4, $0, &n4) } }, 0)
        XCTAssertEqual(withUnsafeMutablePointer(to: &a6) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(v6, $0, &n6) } }, 0)
        XCTAssertEqual(fcntl(v4, F_SETFL, O_NONBLOCK), 0)
        XCTAssertEqual(fcntl(v6, F_SETFL, O_NONBLOCK), 0)
        var seen: TailRTCSession?
        let media = MediaEngine(backend: TailRTCBackend(useSystemAudioCapture: false), offerNegotiator: { transport, options, _ in
            seen = transport
            transport.cloudSTUNResolver = { [] }
            return try await transport.negotiateOffer(options, onNegotiated: nil)
        }, activityHandler: { _ in })
        defer { media.endCloudViewers() }
        grant(media)
        let sdp = Self.sdp + "a=candidate:v4 1 udp 2122260223 127.0.0.1 \(UInt16(bigEndian: a4.sin_port)) typ host\n" +
            "a=candidate:v6 1 udp 2122260222 ::1 \(UInt16(bigEndian: a6.sin6_port)) typ host\n"
        _ = try await media.answer(sdp: sdp, displayID: 42, fps: 30, codec: "H264", audio: false,
            hostIPs: ["2600::42"], viewer: nil, direct: true, ownerClientIP: "cf:gather-viewer", switchDirection: false)
        XCTAssertEqual(media.sessionCount, 1)
        let transport = try XCTUnwrap(seen)
        let start = ContinuousClock.now
        let deadline = start + .seconds(18)
        var packet = [UInt8](repeating: 0, count: 2048)
        func drainChecks(_ fd: Int32) -> Int {
            var count = 0
            while true {
                let n = packet.withUnsafeMutableBytes { Darwin.recv(fd, $0.baseAddress, $0.count, 0) }
                if n < 0 { XCTAssertTrue(errno == EAGAIN || errno == EWOULDBLOCK); break }
                guard n >= 20 else { XCTFail("Unexpected short ICE packet"); break }
                XCTAssertEqual(Array(packet.prefix(2)), [0, 1])
                XCTAssertEqual(Array(packet[4..<8]), [0x21, 0x12, 0xa4, 0x42])
                count += 1
            }
            return count
        }
        var checks4 = 0, checks6 = 0, early4 = 0, early6 = 0
        while media.sessionCount != 0, ContinuousClock.now < deadline {
            let p4 = drainChecks(v4), p6 = drainChecks(v6)
            checks4 += p4; checks6 += p6
            if start.duration(to: .now) < .seconds(1) { early4 += p4; early6 += p6 }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertGreaterThan(checks4, 0, "real IPv4 checks must be observed before declaring both families unreachable")
        XCTAssertGreaterThan(checks6, 0)
        XCTAssertEqual(early4, 0, "IPv4 checks must wait for the IPv6 head start")
        XCTAssertGreaterThan(early6, 0)
        print("ICE_UNREACHABLE_RECEIPT IPv4checks=\(checks4) IPv6checks=\(checks6) firstSecondIPv4=\(early4) firstSecondIPv6=\(early6)")
        XCTAssertGreaterThanOrEqual(start.duration(to: .now), .seconds(14))
        XCTAssertEqual(media.sessionCount, 0)
        XCTAssertNil(transport.rtc)
        XCTAssertNil(transport.inputSession)
        XCTAssertEqual(transport.connectionFailureCategory, "candidate_checks_or_udp_unreachable")
        XCTAssertTrue(media.lastSessionError?.contains("candidate_checks_or_udp_unreachable") == true)
    }

    @MainActor
    private func grant(_ media: MediaEngine) {
        XCTAssertTrue(media.installCloudLease(viewerId: "gather-viewer", lease:
            .init(expiresAt: Date().timeIntervalSince1970 * 1000 + 60_000, ttlMs: 60_000)))
    }

    @MainActor
    private func offer(_ media: MediaEngine) -> Task<(sessionID: String, sdp: String), Error> {
        Task { @MainActor in
            try await media.answer(sdp: Self.sdp, displayID: 42, fps: 30, codec: "H264", audio: false,
                hostIPs: [], viewer: nil, direct: true, ownerClientIP: "cf:gather-viewer", switchDirection: false)
        }
    }

    private static let sdp = """
    v=0
    o=- 1 1 IN IP4 127.0.0.1
    s=-
    t=0 0
    a=group:BUNDLE 0
    m=video 9 UDP/TLS/RTP/SAVPF 104
    c=IN IP4 0.0.0.0
    a=ice-ufrag:ipv4test
    a=ice-pwd:isolatedtestpassword0123456789
    a=fingerprint:sha-256 \(Array(repeating: "AA", count: 32).joined(separator: ":"))
    a=setup:actpass
    a=mid:0
    a=recvonly
    a=rtcp-mux
    a=rtpmap:104 H264/90000
    a=fmtp:104 packetization-mode=1;profile-level-id=640032

    """
}
