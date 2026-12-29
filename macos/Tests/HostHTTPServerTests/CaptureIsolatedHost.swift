import AppKit
import Darwin
import Foundation
import XCTest
@testable import TailRemote

extension XCTestCase {
    /// Ownership/coexistence routes use real SDP parsing, transports and
    /// sessions, but do not need ScreenCaptureKit, system audio or power hooks.
    @MainActor
    func makeCaptureIsolatedHost() throws -> HostController {
        let peer = socket(AF_INET, SOCK_DGRAM, 0)
        guard peer >= 0 else { throw PlatformError("Could not create fixture UDP peer.") }
        addTeardownBlock { _ = Darwin.close(peer) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(peer, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { throw PlatformError("Could not bind fixture UDP peer.") }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(peer, $0, &length) }
        }
        guard named == 0 else { throw PlatformError("Could not locate fixture UDP peer.") }
        let port = UInt16(bigEndian: address.sin_port)
        let media = MediaEngine(backend: TailRTCBackend(useSystemAudioCapture: false), offerNegotiator: { transport, options, _ in
            var isolated = options
            // Only the fixture's loopback candidate changes; malformed SDP
            // still reaches the production parser and must still be rejected.
            isolated.sdp = options.sdp.replacingOccurrences(of: "127.0.0.1 54321 typ host",
                with: "127.0.0.1 \(port) typ host")
            isolated.hostIPs = ["127.0.0.1"]
            transport.inputSession = PlatformInputSession(bounds: .init(x: 0, y: 0, width: 100, height: 100)) { _ in
                XCTFail("Ownership fixture must not dispatch real input")
            }
            return try await transport.negotiateOffer(isolated, onNegotiated: nil)
        }, activityHandler: { _ in })
        let pasteboard = NSPasteboard(name: .init("TailRemote-session-test-\(UUID())"))
        let settings = SettingsStore.defaultURL
        let host = HostController(displays: PlatformDisplays(settingsURL: settings), media: media,
            cloudflareSettingsURL: settings, transfer: PlatformTransfer(pasteboard: pasteboard), directSettingsURL: settings)
        host.wakeDisplay = {}
        _ = host.media
        // Clipboard watching and display restoration are not ownership rules.
        media.onSessionCountChanged = nil
        media.onAllSessionsClosed = nil
        addTeardownBlock {
            await MainActor.run {
                media.endDirectViewers()
                media.endCloudViewers()
                host.transfer.setWatching(false)
                pasteboard.releaseGlobally()
            }
            await host.waitForCancelledDisplayRestore()
        }
        return host
    }
}
