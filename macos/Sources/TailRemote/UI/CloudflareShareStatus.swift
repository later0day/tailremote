import Foundation

/// The hub only needs the public browser origin and connection phase. It never
/// reads either relay secret or renders raw configuration/transport errors.
struct CloudflareShareStatus: Equatable {
    private(set) var enabled = false
    private(set) var viewerURL: URL?
    private(set) var phase = CloudflareRelayClient.ConnectionState.Phase.idle
    private(set) var configurationError = false

    init() {}

    init(config: CloudflareRelayConfig, connection: CloudflareRelayClient.ConnectionState, configurationError: Bool) {
        enabled = config.enabled
        phase = connection.phase
        self.configurationError = configurationError
        guard enabled, let websocketURL = config.websocketURL(),
              var origin = URLComponents(url: websocketURL, resolvingAgainstBaseURL: false) else { return }
        origin.scheme = websocketURL.scheme == "wss" ? "https" : "http"
        origin.path = "/"
        viewerURL = origin.url
    }

    var connected: Bool { enabled && viewerURL != nil && phase == .connected }

    var statusKey: String {
        guard enabled else { return "cloudflare.disabled" }
        guard viewerURL != nil else { return "cloudflare.configurationNeeded" }
        if connected { return "cloudflare.connected" }
        if configurationError { return "cloudflare.configurationNeeded" }
        switch phase {
        case .idle: return "cloudflare.offline"
        case .connecting: return "cloudflare.connecting"
        case .backingOff: return "cloudflare.reconnecting"
        case .connected: return "cloudflare.connected"
        }
    }

    var badgeKey: String {
        guard enabled, viewerURL != nil, !configurationError else { return "status.offline" }
        switch phase {
        case .connecting: return "cloudflare.badgeConnecting"
        case .backingOff: return "cloudflare.badgeReconnecting"
        default: return "status.offline"
        }
    }
}
