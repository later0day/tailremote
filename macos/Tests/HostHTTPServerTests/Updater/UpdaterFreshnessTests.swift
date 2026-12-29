import AppKit
import Foundation
import XCTest
@testable import TailRemote

@MainActor
extension UpdaterMenuTests {
    private func withAdvancingManifest(
        _ body: (AppUpdater, URL, Locked<Date>, Locked<[String]>) async throws -> Void
    ) async throws {
        let webRoot = fixtureRoot.appendingPathComponent("manifest")
        try FileManager.default.createDirectory(at: webRoot, withIntermediateDirectories: true)
        let downloads = Locked<[String]>([])
        let manifest = webRoot.appendingPathComponent("latest.json")
        StubUpdaterURLProtocol.installHandler { request, proto in
            if request.url == ForkUpdatePolicy.manifestURL {
                proto.respond(headers: ["Content-Type": "application/json"], data: (try? Data(contentsOf: manifest)) ?? Data())
            } else {
                downloads.withLock { $0.append(request.url?.path ?? "") }
                proto.respond(status: 404, data: Data())
            }
        }
        let app = try createAppBundle(at: fixtureRoot.appendingPathComponent("Fresh.app"), version: "9.3.0")
        let executable = app.appendingPathComponent("Contents/MacOS/TailRemote")
        let clock = Locked(Date())
        let updater = AppUpdater(
            now: { clock.value },
            makeSessionConfiguration: {
                let configuration = URLSessionConfiguration.ephemeral
                configuration.protocolClasses = [StubUpdaterURLProtocol.self]
                return configuration
            }, executableURLProvider: { executable }
        )
        try manifestJSON(version: "9.3.1").write(to: manifest, options: .atomic)
        await updater.checkForUpdates(manual: false, showAlerts: false)
        XCTAssertEqual(updater.availableRelease?.version, "9.3.1")
        try manifestJSON(version: "9.4.0").write(to: manifest, options: .atomic)
        try await body(updater, manifest, clock, downloads)
    }

    func testAvailableReleaseRefreshesFromRepositoryTransportWhenStale() async throws {
        try await withAdvancingManifest { updater, _, clock, _ in
            clock.value = clock.value.addingTimeInterval(301)
            updater.checkIfStale()
            let refreshed = await waitUntil { updater.availableRelease?.version == "9.4.0" }
            XCTAssertTrue(refreshed)
        }
    }

    func testManualPromptRefreshesCachedReleaseFromRepositoryTransport() async throws {
        try await withAdvancingManifest { updater, _, clock, downloads in
            clock.value = clock.value.addingTimeInterval(61)
            updater.presentAvailableUpdate(try XCTUnwrap(updater.availableRelease))
            let shown = await waitUntil { NonModalAlert.activeAlert(tag: "update-available") != nil }
            XCTAssertTrue(shown)
            XCTAssertEqual(updater.availableRelease?.version, "9.4.0")
            XCTAssertEqual(NonModalAlert.activeAlert(tag: "update-available")?.messageText,
                           AppLanguage.t("update.availableTitle", ["version": "9.4.0"]))
            XCTAssertTrue(NonModalAlert.clickButton(tag: "update-available", index: 0))
            let started = await waitUntil { downloads.value.contains("/later0day/tailremote/releases/download/v9.4.0/TailRemote-9.4.0-arm64.zip") }
            XCTAssertTrue(started)
            XCTAssertFalse(downloads.value.contains("/later0day/tailremote/releases/download/v9.3.1/TailRemote-9.3.1-arm64.zip"))
            _ = await waitUntil { if case .error = updater.state { return true }; return false }
        }
    }

    func testRemoteInstallRefreshesCachedReleaseFromRepositoryTransport() async throws {
        try await withAdvancingManifest { updater, _, clock, downloads in
            clock.value = clock.value.addingTimeInterval(61)
            XCTAssertTrue(updater.installAvailableForRemote())
            let started = await waitUntil { downloads.value.contains("/later0day/tailremote/releases/download/v9.4.0/TailRemote-9.4.0-arm64.zip") }
            XCTAssertTrue(started)
            XCTAssertEqual(updater.lastAvailableRelease?.version, "9.4.0")
            XCTAssertFalse(downloads.value.contains("/later0day/tailremote/releases/download/v9.3.1/TailRemote-9.3.1-arm64.zip"))
            _ = await waitUntil { if case .error = updater.state { return true }; return false }
        }
    }

    func testManualPromptUsesCachedReleaseAfterManifestFailure() async throws {
        try await withAdvancingManifest { updater, manifest, clock, _ in
            try Data("invalid manifest".utf8).write(to: manifest)
            clock.value = clock.value.addingTimeInterval(61)
            updater.presentAvailableUpdate(try XCTUnwrap(updater.availableRelease))
            let shown = await waitUntil { NonModalAlert.activeAlert(tag: "update-available") != nil }
            XCTAssertTrue(shown)
            XCTAssertEqual(NonModalAlert.activeAlert(tag: "update-available")?.messageText,
                           AppLanguage.t("update.availableTitle", ["version": "9.3.1"]))
            NonModalAlert.dismiss(tag: "update-available")
        }
    }

    func testRemoteInstallWaitsForActiveBackgroundRefresh() async throws {
        try await withAdvancingManifest { updater, _, clock, downloads in
            clock.value = clock.value.addingTimeInterval(301)
            updater.checkIfStale()
            XCTAssertTrue(updater.installAvailableForRemote())
            XCTAssertTrue(updater.installAvailableForRemote())
            let started = await waitUntil { downloads.value.contains("/later0day/tailremote/releases/download/v9.4.0/TailRemote-9.4.0-arm64.zip") }
            XCTAssertTrue(started)
            _ = await waitUntil { if case .error = updater.state { return true }; return false }
            XCTAssertEqual(downloads.value.filter { $0 == "/later0day/tailremote/releases/download/v9.4.0/TailRemote-9.4.0-arm64.zip" }.count, 1)
            XCTAssertFalse(downloads.value.contains("/later0day/tailremote/releases/download/v9.3.1/TailRemote-9.3.1-arm64.zip"))
        }
    }

    func testManualCheckDuringBackgroundRefreshShowsAvailableAlert() async throws {
        try await withAdvancingManifest { updater, _, clock, _ in
            clock.value = clock.value.addingTimeInterval(301)
            updater.checkIfStale()
            updater.checkForUpdates(manual: true, showAlerts: true, completion: nil)
            let shown = await waitUntil { NonModalAlert.activeAlert(tag: "update-available") != nil }
            XCTAssertTrue(shown)
            XCTAssertEqual(NonModalAlert.activeAlert(tag: "update-available")?.messageText,
                           AppLanguage.t("update.availableTitle", ["version": "9.4.0"]))
            NonModalAlert.dismiss(tag: "update-available")
        }
    }

    func testManualCheckDuringBackgroundRefreshShowsUpToDateAlert() async throws {
        try await withAdvancingManifest { updater, manifest, clock, _ in
            try self.manifestJSON(version: "9.3.0").write(to: manifest)
            clock.value = clock.value.addingTimeInterval(301)
            updater.checkIfStale()
            updater.checkForUpdates(manual: true, showAlerts: true, completion: nil)
            let shown = await waitUntil { NonModalAlert.activeAlert(tag: "update-info") != nil }
            XCTAssertTrue(shown)
            XCTAssertEqual(NonModalAlert.activeAlert(tag: "update-info")?.messageText,
                           AppLanguage.t("update.upToDateTitle"))
            NonModalAlert.dismiss(tag: "update-info")
        }
    }

    func testManualCheckDuringBackgroundRefreshShowsErrorAlert() async throws {
        try await withAdvancingManifest { updater, manifest, clock, _ in
            try Data("invalid manifest".utf8).write(to: manifest)
            clock.value = clock.value.addingTimeInterval(301)
            updater.checkIfStale()
            updater.checkForUpdates(manual: true, showAlerts: true, completion: nil)
            let shown = await waitUntil { NonModalAlert.activeAlert(tag: "update-error") != nil }
            XCTAssertTrue(shown)
            XCTAssertEqual(NonModalAlert.activeAlert(tag: "update-error")?.messageText,
                           AppLanguage.t("update.checkFailedTitle"))
            NonModalAlert.dismiss(tag: "update-error")
        }
    }

    func testRemoteInstallUsesCachedReleaseAfterManifestFailure() async throws {
        try await withAdvancingManifest { updater, manifest, clock, downloads in
            try Data("invalid manifest".utf8).write(to: manifest)
            clock.value = clock.value.addingTimeInterval(61)
            XCTAssertTrue(updater.installAvailableForRemote())
            let started = await waitUntil { downloads.value.contains("/later0day/tailremote/releases/download/v9.3.1/TailRemote-9.3.1-arm64.zip") }
            XCTAssertTrue(started)
            XCTAssertEqual(updater.lastAvailableRelease?.version, "9.3.1")
            _ = await waitUntil { if case .error = updater.state { return true }; return false }
        }
    }
}
