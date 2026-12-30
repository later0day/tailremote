import XCTest
import Foundation
import AppKit
import ScreenCaptureKit
import VideoToolbox
import Security

final class ProbeTests: XCTestCase {
    func testFoundationRoundTrip() throws {
        let value = ["message": "isolated Darwin XCTest", "scope": "synthetic"]
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
        XCTAssertEqual(try JSONSerialization.jsonObject(with: data) as? [String: String], value)
        XCTAssertEqual(URL(string: "https://example.invalid/probe")?.host, "example.invalid")
    }

    func testFrameworkSymbolsAndRandom() {
        // Load frameworks/symbols; never capture a screen, create a window or send input.
        XCTAssertNotNil(NSClassFromString("NSWindow"))
        XCTAssertNotNil(NSClassFromString("SCStream"))
        XCTAssertEqual(CFGetTypeID(kVTCompressionPropertyKey_RealTime), CFStringGetTypeID())
        var bytes = [UInt8](repeating: 0, count: 16)
        XCTAssertEqual(SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes), errSecSuccess)
    }
}
