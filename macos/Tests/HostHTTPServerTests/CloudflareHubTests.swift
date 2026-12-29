import AppKit
import XCTest
@testable import TailRemote

final class CloudflareHubTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("CloudflareHubTests-\(UUID())")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: scratch)
    }

    @MainActor
    private func makeHost(enabled: Bool = true, url: String = "https://relay.example.com") -> HostController {
        let host = HostController(cloudflareSettingsURL: scratch.appendingPathComponent("settings.json"))
        host.cloudflareConfig = CloudflareRelayConfig(enabled: enabled, workerURL: url)
        host.directConfig.enabled = false
        host.access = nil
        host.networkError = TSAccess.AccessError.notInstalled.errorDescription
        return host
    }

    @MainActor
    private func makeModel(
        host: HostController, saved: String? = nil,
        provider: @escaping @MainActor () async -> CloudflareRelayClient.ConnectionState = { .init(phase: .connected, lastError: nil) },
        sync: ((@escaping @MainActor () -> Void) -> Void)? = nil
    ) -> HubViewModel {
        let model = HubViewModel(host: host, updater: AppUpdater(executableURLProvider: { nil }), initialStatus: .init(screenRecording: true, launchAtLogin: false), savedShareTab: saved, cloudflareStateProvider: provider,
                                 onSyncTailnet: sync ?? { $0() }, onOpenPeer: { _ in }, onPeersUpdated: { _ in }, readRecent: { [:] })
        model.serviceHooks.saveShareTab = { _ in }
        model.serviceHooks.copyBrowserLink = { _ in XCTFail("Unexpected real clipboard action") }
        model.serviceHooks.openBrowser = { _ in XCTFail("Unexpected real browser action") }
        model.screenRecording = true
        model.accessibility = true
        return model
    }

    @MainActor
    private func labels(_ view: NSView) -> [String] {
        guard !view.isHidden else { return [] }
        return ((view as? NSTextField).map { [$0.stringValue] } ?? [])
            + view.subviews.flatMap { labels($0) }
    }

    @MainActor
    func testConnectedCloudOnlyIsReadyAndShowsBrowserAccessInsteadOfTailscaleFailure() async {
        _ = NSApplication.shared
        let model = makeModel(host: makeHost())
        await model.cloudflareRefreshTask?.value
        XCTAssertEqual(model.shareTab, .cloudflare)
        let vc = HubViewController(model: model)
        _ = vc.view
        let state = model.makeState()
        XCTAssertTrue(state.online)
        XCTAssertFalse(state.directEnabled)
        XCTAssertNil(state.remoteURL)
        XCTAssertEqual(vc.statusLabel.stringValue, AppLanguage.t("status.ready"))
        XCTAssertFalse(vc.cloudflareCard.view.isHidden)
        XCTAssertTrue(vc.tailscaleCard.view.isHidden)
        XCTAssertTrue(labels(vc.emptyCard).contains(AppLanguage.t("cloudflare.browserHelp")))
        XCTAssertFalse(labels(vc.emptyCard).contains(AppLanguage.t("devices.errorTitle")))
        XCTAssertFalse(labels(vc.emptyCard).contains(AppLanguage.t("tailscale.notInstalled")))
    }

    @MainActor
    func testConnectingReconnectingAndIdleAreNotReportedAsReady() async {
        _ = NSApplication.shared
        let host = makeHost()
        var connection = CloudflareRelayClient.ConnectionState(phase: .connecting, lastError: nil)
        let model = makeModel(host: host, provider: { connection })
        await model.cloudflareRefreshTask?.value
        let vc = HubViewController(model: model)
        _ = vc.view
        for (phase, key) in [(CloudflareRelayClient.ConnectionState.Phase.connecting, "cloudflare.badgeConnecting"),
                             (.backingOff, "cloudflare.badgeReconnecting"), (.idle, "status.offline")] {
            connection = .init(phase: phase, lastError: "Test-only transport error")
            model.refreshCloudflare()
            await model.cloudflareRefreshTask?.value
            vc.render(model.makeState(), force: true)
            XCTAssertFalse(model.makeState().online)
            XCTAssertEqual(vc.statusLabel.stringValue, AppLanguage.t(key))
        }
    }

    @MainActor
    func testCloudDoesNotOverridePermissionsOrLegacyNetworkReadiness() async {
        _ = NSApplication.shared
        let model = makeModel(host: makeHost())
        await model.cloudflareRefreshTask?.value
        let vc = HubViewController(model: model)
        _ = vc.view
        model.accessibility = false
        XCTAssertEqual(vc.statusLabel.stringValue, AppLanguage.t("status.setupNeeded"))
        model.accessibility = true
        model.cloudflare = CloudflareShareStatus()
        model.directEnabled = true
        model.directError = nil
        XCTAssertEqual(vc.statusLabel.stringValue, AppLanguage.t("status.ready"))
        model.directEnabled = false
        model.remoteURL = "https://sample.ts.net:7443"
        model.networkError = nil
        XCTAssertEqual(vc.statusLabel.stringValue, AppLanguage.t("status.ready"))
    }

    @MainActor
    func testPublicEntryNormalizesWSSWithoutAddingCredentialsAndActionsDoNotChangeTransport() async {
        let host = makeHost(url: "wss://relay.example.com:8443")
        let model = makeModel(host: host)
        await model.cloudflareRefreshTask?.value
        let original = host.cloudflareConfig
        var opened: URL?
        var copied: String?
        var selected: String?
        model.serviceHooks.openBrowser = { opened = $0 }
        model.serviceHooks.copyBrowserLink = { copied = $0 }
        model.serviceHooks.saveShareTab = { selected = $0 }
        model.shareTab = .tailscale
        model.shareTab = .cloudflare
        model.openCloudflareURL()
        model.copyCloudflareURL()
        XCTAssertEqual(opened?.absoluteString, "https://relay.example.com:8443/")
        XCTAssertEqual(copied, opened?.absoluteString)
        XCTAssertEqual(selected, "cloudflare")
        XCTAssertTrue(model.cloudflareCopied)
        XCTAssertEqual(host.cloudflareConfig, original)
        XCTAssertFalse(host.directConfig.enabled)
        XCTAssertNil(host.access)
    }

    @MainActor
    func testUnsafeConfiguredURLsCannotBeRenderedCopiedOrOpened() async {
        _ = NSApplication.shared
        for url in ["https://user:test-secret@relay.example.com", "https://relay.example.com/?key=test-secret",
                    "https://relay.example.com/#test-secret", "http://relay.example.com", "https://relay.example.com/api/relay/host"] {
            let model = makeModel(host: makeHost(url: url))
            await model.cloudflareRefreshTask?.value
            XCTAssertNil(model.cloudflare.viewerURL)
            XCTAssertFalse(model.cloudflare.connected)
            let vc = HubViewController(model: model)
            _ = vc.view
            XCTAssertTrue(vc.cloudflareCard.openButton.isHidden)
            XCTAssertTrue(vc.cloudflareCard.copyButton.isHidden)
            XCTAssertFalse(labels(vc.cloudflareCard.view).contains { $0.contains("test-secret") || $0.contains(url) })
            model.openCloudflareURL()
            model.copyCloudflareURL()
        }
        let loopback = CloudflareShareStatus(config: .init(enabled: true, workerURL: "ws://[::1]:8787"),
                                             connection: .idle, configurationError: false)
        XCTAssertEqual(loopback.viewerURL?.absoluteString, "http://[::1]:8787/")
    }

    @MainActor
    func testDisabledCloudHasNoEntryAndPreservesSavedLegacyTab() async {
        _ = NSApplication.shared
        let model = makeModel(host: makeHost(enabled: false), saved: "direct")
        XCTAssertEqual(model.shareTab, .direct)
        XCTAssertNil(model.cloudflare.viewerURL)
        XCTAssertNil(model.cloudflareRefreshTask)
        XCTAssertEqual(model.cloudflare.statusKey, "cloudflare.disabled")
        model.shareTab = .cloudflare
        let vc = HubViewController(model: model)
        _ = vc.view
        XCTAssertTrue(labels(vc.emptyCard).contains(AppLanguage.t("cloudflare.enableHelp")))
        XCTAssertFalse(labels(vc.emptyCard).contains(AppLanguage.t("cloudflare.browserHelp")))
        let enabled = makeModel(host: makeHost(), saved: "tailscale")
        await enabled.cloudflareRefreshTask?.value
        XCTAssertEqual(enabled.shareTab, .tailscale)
    }

    @MainActor
    func testLateReadCannotRepaintConnectedAfterOffOn() async {
        let host = makeHost()
        let started = expectation(description: "first local status read")
        var continuation: CheckedContinuation<CloudflareRelayClient.ConnectionState, Never>?
        var reads = 0
        let model = makeModel(host: host, provider: {
            reads += 1
            if reads == 1 {
                return await withCheckedContinuation { continuation = $0; started.fulfill() }
            }
            return .init(phase: .connecting, lastError: nil)
        })
        await fulfillment(of: [started], timeout: 2)
        let old = model.cloudflareRefreshTask
        let config = host.cloudflareConfig
        host.cloudflareConfig = .disabled
        model.refreshCloudflare()
        XCTAssertFalse(model.cloudflare.enabled)
        host.cloudflareConfig = config
        model.refreshCloudflare()
        await model.cloudflareRefreshTask?.value
        continuation?.resume(returning: .init(phase: .connected, lastError: nil))
        await old?.value
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(model.cloudflare.phase, .connecting)
        XCTAssertFalse(model.cloudflare.connected)
    }

    @MainActor
    func testCloudRefreshDoesNotStartTailscaleDiscovery() async {
        let host = makeHost()
        var syncs = 0
        let model = makeModel(host: host, sync: { syncs += 1; $0() })
        await model.cloudflareRefreshTask?.value
        model.refreshSelectedTab()
        await model.cloudflareRefreshTask?.value
        await withCheckedContinuation { done in model.refreshPeers(background: true) { done.resume() } }
        XCTAssertEqual(syncs, 0)
        XCTAssertTrue(model.cloudflare.connected)
        model.shareTab = .tailscale
        model.refreshSelectedTab()
        XCTAssertEqual(syncs, 1)
    }

    @MainActor
    func testTrayUsesCloudflareModeWithoutClaimingConnectedOrRequiringTailscale() {
        _ = NSApplication.shared
        let host = makeHost()
        let delegate = AppDelegate(host: host, updater: AppUpdater(executableURLProvider: { nil }))
        let menu = NSMenu()
        delegate.menuNeedsUpdate(menu)
        XCTAssertEqual(menu.items.first?.title, AppLanguage.t("cloudflare.menuTitle"))
        XCTAssertFalse(menu.items.contains { $0.title == AppLanguage.t("menu.connectTailscale") })
        host.cloudflareConfig = .disabled
        delegate.menuNeedsUpdate(menu)
        XCTAssertEqual(menu.items.first?.title, AppLanguage.t("menu.local"))
        XCTAssertTrue(menu.items.contains { $0.title == AppLanguage.t("menu.connectTailscale") })
    }

    @MainActor
    func testThreeTabsFitAtMinimumWidthAndChineseCloudPreview() async throws {
        _ = NSApplication.shared
        let language = AppLanguage.shared
        let savedLanguage = language.overrideCode
        defer { language.overrideCode = savedLanguage }
        language.overrideCode = "zh-Hans"
        let model = makeModel(host: makeHost())
        model.deviceName = "示例 Mac"
        await model.cloudflareRefreshTask?.value
        let vc = HubViewController(model: model)
        let window = HubWindow(contentViewController: vc)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.setContentSize(NSSize(width: HubTheme.windowWidth, height: 560))
        window.layoutIfNeeded()
        let tabs = vc.titlebarTabsContainer.convert(vc.titlebarTabsContainer.bounds, to: vc.view)
        let pill = vc.statusPill.convert(vc.statusPill.bounds, to: vc.view)
        XCTAssertGreaterThanOrEqual(tabs.minX, 80)
        XCTAssertLessThanOrEqual(tabs.maxX + 8, pill.minX + 0.5)
        XCTAssertLessThanOrEqual(pill.maxX, HubTheme.windowWidth)
        XCTAssertEqual(vc.statusLabel.stringValue, "就绪")
        XCTAssertTrue(labels(vc.cloudflareCard.view).contains("已连接 Cloudflare"))
        if let path = ProcessInfo.processInfo.environment["TAILREMOTE_UI_PREVIEW_PATH"] {
            let bitmap = try XCTUnwrap(vc.view.bitmapImageRepForCachingDisplay(in: vc.view.bounds))
            vc.view.cacheDisplay(in: vc.view.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: path))
        }
        for locale in ["en", "zh-Hans", "zh-Hant"] {
            language.overrideCode = locale
            for phase in [CloudflareRelayClient.ConnectionState.Phase.connected, .connecting, .backingOff] {
                model.cloudflare = CloudflareShareStatus(config: .init(enabled: true, workerURL: "https://relay.example.com"),
                                                         connection: .init(phase: phase, lastError: nil), configurationError: false)
                window.layoutIfNeeded()
                let tabsFrame = vc.titlebarTabsContainer.convert(vc.titlebarTabsContainer.bounds, to: vc.view)
                let pillFrame = vc.statusPill.convert(vc.statusPill.bounds, to: vc.view)
                XCTAssertLessThanOrEqual(tabsFrame.maxX + 8, pillFrame.minX + 0.5, "\(locale)/\(phase)")
                XCTAssertGreaterThanOrEqual(vc.statusLabel.frame.width + 1, vc.statusLabel.intrinsicContentSize.width, "\(locale)/\(phase)")
            }
        }
        window.close()
    }
}
