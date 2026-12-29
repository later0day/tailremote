import Foundation

/// A request relayed from the Cloudflare worker WSS channel.
/// Identity is the authenticated viewer session id (`viewerId`) only.
struct CloudflareRelayRequest: Sendable {
    let rid: String
    let viewerId: String
    let method: String
    let path: String
    // Freeze JSON at the actor boundary. Foundation dictionaries never
    // cross actors with potentially shared mutable objects inside Any.
    let lease: CloudflareViewerLease?
    let bodyData: Data
    var body: [String: Any]? {
        (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any]
    }

    /// Request-body bytes for the host controller (empty when absent).
    init(rid: String, viewerId: String, method: String, path: String, body: [String: Any]?, lease: CloudflareViewerLease? = nil) {
        self.lease = lease
        self.rid = rid
        self.viewerId = viewerId
        self.method = method
        self.path = path
        self.bodyData = body.flatMap { try? JSONSerialization.data(withJSONObject: $0) } ?? Data()
    }
}

/// Response returned to the relay for a `request` frame.
struct CloudflareRelayResponse: Sendable {
    var status: Int
    private var payload: Data?
    var body: [String: Any]? {
        get { payload.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } }
        set { payload = newValue.flatMap { try? JSONSerialization.data(withJSONObject: $0) } }
    }
    var error: String?

    init(status: Int, body: [String: Any]? = nil, error: String? = nil) {
        self.status = status
        self.payload = body.flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        self.error = error
    }
}

/// Bridges Cloudflare relay requests onto the existing host controller
/// routes. The cloud origin is explicit on the HostRequest (`cloudViewer`,
/// never `local`, no direct token): identity travels with the request
/// value through every await, so concurrent MainActor dispatches can never
/// bleed viewer A's identity into B's or a local request's handling.
@MainActor
enum CloudflareRelayRouter {
    /// `ownerClientIP` marker for cloud sessions; cannot collide with any
    /// real network address (no dot, and never parses as a bare literal).
    nonisolated static func ownerKey(viewerId: String) -> String {
        "cf:" + viewerId
    }

    /// Whitelisted native paths the relay may dispatch (§5). The Worker
    /// enforces the same list; this is the Mac-side independent check.
    nonisolated static func isWhitelisted(method: String, path: String) -> Bool {
        if method == "POST" && path == "/api/offer" { return true }
        let pattern = method == "DELETE"
            ? #"^/api/sessions/[A-Za-z0-9_-]{1,128}$"#
            : #"^/api/sessions/[A-Za-z0-9_-]{1,128}/(audio|stream|display)$"#
        guard method == "DELETE" || method == "POST" else { return false }
        return path.range(of: pattern, options: .regularExpression) == path.startIndex..<path.endIndex
    }

    /// Handles one relay request. Always returns a response (never throws):
    /// failures become non-2xx statuses with a user-safe message.
    ///
    /// IPv6 candidates come from `host.cloudflareIPv6Provider` (production:
    /// `CloudflareHostCandidates.publicIPv6`; tests substitute a
    /// deterministic source, e.g. empty, so the no-GUA failure path does
    /// not depend on the machine's live network).
    static func handle(
        _ relay: CloudflareRelayRequest,
        host: HostController
    ) async -> CloudflareRelayResponse {
        // Independent Mac-side whitelist; do not rely on the Worker.
        guard isWhitelisted(method: relay.method, path: relay.path) else {
            return CloudflareRelayResponse(
                status: 404,
                error: "This endpoint is not available over the Cloudflare relay."
            )
        }
        guard let lease = relay.lease, lease.isValid, host.media.hasCloudLease(viewerId: relay.viewerId, lease: lease) else {
            return CloudflareRelayResponse(status: 401, error: "Viewer authorization expired.")
        }
        let sessionID = relay.path == "/api/offer" ? UUID().uuidString : nil
        let request = HostRequest(
            method: relay.method,
            path: relay.path,
            body: relay.bodyData,
            local: false,       // never the loopback/admin surface
            direct: false,      // not the LAN direct-network surface either
            directToken: nil,
            clientIP: nil,      // cloud identity is viewerId-based, not IP-based
            hostHeader: nil,
            query: [:],
            cloudViewer: relay.viewerId,
            cloudSessionID: sessionID
        )
        let response = await withTaskCancellationHandler {
            await host.handle(request)
        } onCancel: {
            // Negotiation can be suspended in an uncooperative await. Destroy
            // its transport now, without revoking this viewer's shared lease.
            if let sessionID {
                Task { @MainActor in
                    host.media.closeCloudRequest(sessionID: sessionID, viewerId: relay.viewerId, lease: lease)
                }
            }
        }
        guard lease.isValid else {
            host.media.revokeCloudViewer(relay.viewerId, matching: lease)
            return CloudflareRelayResponse(status: 401, error: "Viewer authorization expired.")
        }
        guard !Task.isCancelled else {
            if let sessionID { host.media.closeCloudRequest(sessionID: sessionID, viewerId: relay.viewerId, lease: lease) }
            return CloudflareRelayResponse(status: 499, error: "Request cancelled.")
        }
        if (200..<300).contains(response.status) {
            let bodyObject = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any]
            return CloudflareRelayResponse(status: response.status, body: bodyObject)
        }
        let errorObject = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any]
        let message = errorObject.flatMap { $0["error"] as? String }
        return CloudflareRelayResponse(status: response.status, error: message ?? "Request failed.")
    }
}
