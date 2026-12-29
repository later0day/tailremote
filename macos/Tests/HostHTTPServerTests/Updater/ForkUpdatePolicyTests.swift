import Foundation
import XCTest
@testable import TailRemote

final class ForkUpdatePolicyTests: XCTestCase {
    private func manifest(version: String = "2.5.3", repository: String = "later0day/tailremote", channel: String = "fork",
                          url: String? = nil, sha: String? = String(repeating: "a", count: 64)) throws -> Data {
        var asset: [String: Any] = ["version": version, "urls": [url ?? "https://github.com/later0day/tailremote/releases/download/v\(version)/TailRemote-\(version)-arm64.zip"]]
        if let sha { asset["sha256"] = sha }
        return try JSONSerialization.data(withJSONObject: ["repository": repository, "channel": channel,
            "version": version, "platforms": ["macos-arm64": asset]])
    }

    func testOwnRepositoryAndIntegrityAreRequired() throws {
        XCTAssertEqual(try UpdateManifest(data: manifest()).version, "2.5.3")
        for url in ["https://github.com/LewisOrton/tailremote/releases/download/v2.5.3/TailRemote-2.5.3-arm64.zip",
                    "https://github.com/someone/tailremote/releases/download/v2.5.3/TailRemote-2.5.3-arm64.zip",
                    "https://dl.tailremote.com/releases/v2.5.3/TailRemote-2.5.3-arm64.zip",
                    "http://github.com/later0day/tailremote/releases/download/v2.5.3/TailRemote-2.5.3-arm64.zip",
                    "https://github.com/later0day/tailremote/releases/download/v2.5.3/TailRemote-2.5.3-arm64.zip?download=1"] {
            XCTAssertThrowsError(try UpdateManifest(data: manifest(url: url)), url)
        }
        XCTAssertThrowsError(try UpdateManifest(data: manifest(repository: "LewisOrton/tailremote")))
        XCTAssertThrowsError(try UpdateManifest(data: manifest(channel: "upstream")))
        XCTAssertThrowsError(try UpdateManifest(data: manifest(sha: nil)))
        XCTAssertThrowsError(try UpdateManifest(data: manifest(sha: "not-a-hash")))
        XCTAssertThrowsError(try UpdateManifest(data: Data(#"{"repository":"later0day/tailremote","channel":"fork","version":"2.5.3","platforms":{}}"#.utf8)))
    }

    func testHistoricalForkCannotBeOfferedToLocalDevelopmentVersion() throws {
        for version in ["2.5.1", "2.5.2", "2.5.3-rc.1", "2.05.3"] {
            XCTAssertThrowsError(try UpdateManifest(data: manifest(version: version)))
        }
        XCTAssertFalse(ForkUpdatePolicy.supports("2.5.2"))
        XCTAssertTrue(SemVer.isNewer("2.5.2", than: "2.0.0")) // Why the extra source-generation guard is necessary.
        XCTAssertTrue(ForkUpdatePolicy.supports("2.5.3"))
        XCTAssertTrue(ForkUpdatePolicy.supports("2.6.0"))
    }

    func testManifestAndRedirectBoundariesUseProductionPolicy() {
        XCTAssertEqual(AppUpdater.manifestURL.absoluteString, "https://github.com/later0day/tailremote/releases/latest/download/latest.json")
        XCTAssertFalse(ForkUpdatePolicy.manifestURLAllowed(URL(string: "https://updates.tailremote.com/latest.json")!))
        XCTAssertFalse(ForkUpdatePolicy.manifestURLAllowed(URL(string: "http://127.0.0.1/latest.json")!))
        for url in ["https://release-assets.githubusercontent.com/github-production-release-asset/1/item?sig=fixture",
                    "https://github.com/later0day/tailremote/releases/download/v2.5.3/latest.json"] {
            XCTAssertTrue(ForkUpdatePolicy.redirectAllowed(URL(string: url)!, hop: 2))
        }
        for url in ["https://github.com/LewisOrton/tailremote/releases/download/v2.5.3/latest.json",
                    "https://release-assets.githubusercontent.com.evil.test/github-production-release-asset/1/item",
                    "https://user@release-assets.githubusercontent.com/github-production-release-asset/1/item",
                    "http://release-assets.githubusercontent.com/github-production-release-asset/1/item",
                    "https://release-assets.githubusercontent.com:444/github-production-release-asset/1/item",
                    "https://release-assets.githubusercontent.com/other/item"] {
            XCTAssertFalse(ForkUpdatePolicy.redirectAllowed(URL(string: url)!, hop: 1), url)
        }
        XCTAssertFalse(ForkUpdatePolicy.redirectAllowed(URL(string: "https://github.com/later0day/tailremote/releases/download/v2.5.3/latest.json")!, hop: 5))
    }
}
