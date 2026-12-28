#if TAILREMOTE_IPV4_MEDIA_INTEGRATION
import CoreVideo
import CTailRTC
import Foundation
import XCTest
@testable import TailRemote

/// Explicit network integration build (not an Internet-dependent unit test):
/// swift test ... -Xswiftc -DTAILREMOTE_IPV4_MEDIA_INTEGRATION --filter CloudIPv4MediaIntegrationTests
final class CloudIPv4MediaIntegrationTests: XCTestCase {
    @MainActor
    func testIPv4OnlyChromiumDecodesCalibrationFromNativeTransportWithRealPublicMapping() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let process = Process(), incoming = Pipe(), outgoing = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", root.appendingPathComponent("tests/native-ipv4-media.py").path]
        process.currentDirectoryURL = root
        process.standardOutput = incoming
        process.standardInput = outgoing
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer {
            try? outgoing.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
        }
        let first = try await Self.line(incoming.fileHandleForReading)
        guard let offer = first["offer"] as? [String: Any] else {
            print("IPv4_MEDIA_STARTUP_FAILURE stage=\(first["stage"] as? String ?? "unknown") class=\(first["errorClass"] as? String ?? "unknown")")
            XCTFail("Isolated browser did not produce an offer")
            return
        }
        let sdp = try XCTUnwrap(offer["sdp"] as? String)
        XCTAssertGreaterThan(offer["ipv4Candidates"] as? Int ?? 0, 0)
        let session = try TailRTCSession(useSystemAudioCapture: false)
        defer { session.close() }
        session.cloudLease = .init(expiresAt: Date().timeIntervalSince1970 * 1000 + 60_000, ttlMs: 60_000)
        let answer = try await session.negotiateOffer(.init(sdp: sdp, fps: 20, codec: "H264",
            hostIPs: [], direct: true, cloudDirect: true), onNegotiated: nil)
        XCTAssertTrue(answer.sdp.contains(" typ srflx "))
        XCTAssertFalse(answer.sdp.contains(" typ host "))
        var initial = tailrtc_stats_t()
        tailrtc_get_stats(try XCTUnwrap(session.rtc), &initial)
        XCTAssertGreaterThan(initial.ipv4_srflx_count, 0)
        try outgoing.fileHandleForWriting.write(contentsOf: JSONSerialization.data(withJSONObject: ["sdp": answer.sdp]) + Data([10]))

        var pixelBuffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, 320, 180, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixelBuffer), kCVReturnSuccess)
        let frame = try XCTUnwrap(pixelBuffer)
        CVPixelBufferLockBaseAddress(frame, [])
        let y = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(frame, 0)).assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(frame, 0)
        for row in 0..<180 { for col in 0..<320 {
            y[row * stride + col] = row < 90 ? (col < 160 ? 16 : 235) : (col < 160 ? 64 : 180)
        } }
        memset(CVPixelBufferGetBaseAddressOfPlane(frame, 1), 128, CVPixelBufferGetBytesPerRowOfPlane(frame, 1) * 90)
        CVPixelBufferUnlockBaseAddress(frame, [])
        let deadline = ContinuousClock.now + .seconds(18)
        var count = 0
        var liveIPv4Samples = 0
        var liveFramesSent: UInt64 = 0
        while process.isRunning && ContinuousClock.now < deadline {
            session.pushVideoFrame(frame, timestampNs: Int64(DispatchTime.now().uptimeNanoseconds), forceKeyFrame: count % 20 == 0)
            count += 1
            if let rtc = session.rtc {
                var live = tailrtc_stats_t()
                tailrtc_get_stats(rtc, &live)
                if live.connected == 1 && live.selected_address_family == 4 {
                    liveIPv4Samples += 1
                    liveFramesSent = max(liveFramesSent, live.frames_sent)
                }
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertFalse(process.isRunning, "browser integration exceeded deadline")
        guard !process.isRunning else { return }
        process.waitUntilExit()
        let result = try await Self.line(incoming.fileHandleForReading)
        // The companion returns classifications, counters and our own pixels only.
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertEqual(result["result"] as? String, "PASS")
        var final = tailrtc_stats_t()
        tailrtc_get_stats(try XCTUnwrap(session.rtc), &final)
        var receipt = result
        receipt["native"] = ["selectedAddressFamily": final.selected_address_family,
            "publicIPv4MappingCount": initial.ipv4_srflx_count, "framesSent": final.frames_sent,
            "packetsSent": final.packets_sent, "usableIPv6Count": DirectNetwork.publicIPv6Addresses().count,
            "connectedIPv4SamplesBeforePeerClose": liveIPv4Samples, "liveFramesSent": liveFramesSent,
            "connectedAfterPeerClose": final.connected]
        print("IPv4_MEDIA_RECEIPT " + String(data: try JSONSerialization.data(withJSONObject: receipt, options: [.sortedKeys]), encoding: .utf8)!)
        XCTAssertEqual(final.selected_address_family, 4)
        XCTAssertGreaterThan(liveIPv4Samples, 10, "native connection must be observed while the peer is live")
        XCTAssertGreaterThan(liveFramesSent, 20)
        XCTAssertGreaterThan(final.frames_sent, 20)
        session.close()
        XCTAssertNil(session.rtc)
    }

    private static func line(_ handle: FileHandle) async throws -> [String: Any] {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                do {
                    var data = Data()
                    while let byte = try handle.read(upToCount: 1), !byte.isEmpty {
                        if byte[0] == 10 { break }
                        data.append(byte)
                        if data.count > 262144 { throw MediaError("Integration pipe frame too large.") }
                    }
                    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                        throw MediaError("Integration pipe returned no object.")
                    }
                    continuation.resume(returning: object)
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
}
#endif
