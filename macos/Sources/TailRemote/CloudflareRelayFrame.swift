import Foundation

/// Frames for the Cloudflare Direct relay WSS protocol (JSON text frames).
/// Shapes are the v2 contract in docs/CLOUDFLARE-DIRECT.md §4.
/// Payloads are JSON dictionaries (not Sendable-checked at the type
/// level; the relay actor serializes all access). Equatable covers the
/// payload-free cases; dictionary payloads are asserted structurally in
/// tests.
extension CloudflareRelayFrame: Equatable {
    static func == (lhs: CloudflareRelayFrame, rhs: CloudflareRelayFrame) -> Bool {
        switch (lhs, rhs) {
        case (.viewerLease(let a, let b, let c), .viewerLease(let d, let e, let f)):
            return a == d && b == e && c == f
        case (.revoke(let a, let b), .revoke(let c, let d)), (.revoked(let a, let b), .revoked(let c, let d)):
            return a == c && b == d
        case (.ready, .ready):
            return true
        case (.ping(let a), .ping(let b)), (.pong(let a), .pong(let b)):
            return a == b
        case (.hello(let a), .hello(let b)), (.status(let a), .status(let b)):
            return NSDictionary(dictionary: a) == NSDictionary(dictionary: b)
        case (
            .request(let r1, let v1, let m1, let p1, let b1, let t1),
            .request(let r2, let v2, let m2, let p2, let b2, let t2)
        ):
            return r1 == r2 && v1 == v2 && m1 == m2 && p1 == p2 && t1 == t2
                && NSDictionary(dictionary: b1 ?? [:]) == NSDictionary(dictionary: b2 ?? [:])
        case (.response(let r1, let s1, let b1), .response(let r2, let s2, let b2)):
            return r1 == r2 && s1 == s2
                && NSDictionary(dictionary: b1 ?? [:]) == NSDictionary(dictionary: b2 ?? [:])
        case (.error(let r1, let c1, let m1), .error(let r2, let c2, let m2)):
            return r1 == r2 && c1 == c2 && m1 == m2
        default:
            return false
        }
    }
}

enum CloudflareRelayFrame {
    static let protocolVersion = 2
    static let maxFrameBytes = 256 * 1024
    /// Upper bound for request timeouts carried in frames (docs §4).
    static let maxRequestTimeoutMs = 30_000

    /// `{"v":2,"type":"hello","status":{…}}`
    case hello(status: [String: Any])
    /// `{"v":2,"type":"ready"}`
    case ready
    case viewerLease(viewerId: String, expiresAt: Double, ttlMs: Int)
    case revoke(revocationId: String, viewerId: String)
    case revoked(revocationId: String, viewerId: String)
    /// `{"v":2,"type":"status","status":{…}}`
    case status([String: Any])
    /// `{"v":2,"type":"request","rid":…,"viewerId":…,"method":…,"path":…,"body":…?,"timeoutMs":…}`
    case request(rid: String, viewerId: String, method: String, path: String, body: [String: Any]?, timeoutMs: Int)
    /// `{"v":2,"type":"response","rid":…,"status":…,"body":…?}`
    case response(rid: String, status: Int, body: [String: Any]?)
    /// `{"v":2,"type":"ping","t":…}` / pong
    case ping(t: Double)
    case pong(t: Double)
    /// `{"v":2,"type":"error","rid":…?,"code":…,"message":…}`
    case error(rid: String?, code: String, message: String)

    var type: String {
        switch self {
        case .hello: return "hello"
        case .ready: return "ready"
        case .viewerLease: return "viewer-lease"
        case .revoke: return "revoke"
        case .revoked: return "revoked"
        case .status: return "status"
        case .request: return "request"
        case .response: return "response"
        case .ping: return "ping"
        case .pong: return "pong"
        case .error: return "error"
        }
    }

    var rid: String? {
        switch self {
        case .request(let rid, _, _, _, _, _): return rid
        case .response(let rid, _, _): return rid
        case .error(let rid, _, _): return rid
        default: return nil
        }
    }

    // MARK: - Encoding (Mac → Worker frames)

    /// JSON text for outbound frames. Throws on invalid payload, never on
    /// secrets (frames carry none).
    func encoded() throws -> String {
        var dict: [String: Any] = ["v": Self.protocolVersion, "type": type]
        switch self {
        case .hello(let status), .status(let status):
            dict["status"] = status
        case .ready:
            break
        case .viewerLease(let viewerId, let expiresAt, let ttlMs):
            dict["viewerId"] = viewerId
            dict["expiresAt"] = expiresAt
            dict["ttlMs"] = ttlMs
        case .revoke(let id, let viewerId), .revoked(let id, let viewerId):
            dict["revocationId"] = id
            dict["viewerId"] = viewerId
        case .ping(let t), .pong(let t):
            dict["t"] = t
        case .request(let rid, let viewerId, let method, let path, let body, let timeoutMs):
            dict["rid"] = rid
            dict["viewerId"] = viewerId
            dict["method"] = method
            dict["path"] = path
            if let body { dict["body"] = body }
            dict["timeoutMs"] = timeoutMs
        case .response(let rid, let status, let body):
            dict["rid"] = rid
            dict["status"] = status
            if let body { dict["body"] = body }
        case .error(let rid, let code, let message):
            if let rid { dict["rid"] = rid }
            dict["code"] = code
            dict["message"] = message
        }
        let data = try JSONSerialization.data(withJSONObject: dict)
        guard data.count <= Self.maxFrameBytes else {
            throw CloudflareRelayError.protocol("Frame exceeds 256 KiB limit.")
        }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Decoding (Worker → Mac frames)

    private static func validIdentifier(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 128 && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    static func decode(_ data: Data) throws -> CloudflareRelayFrame {
        guard data.count <= maxFrameBytes else {
            throw CloudflareRelayError.protocol("Frame exceeds 256 KiB limit.")
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data),
              let dict = obj as? [String: Any] else {
            throw CloudflareRelayError.protocol("Frame is not a JSON object.")
        }
        guard JSONObject.int(dict, "v") == protocolVersion else {
            throw CloudflareRelayError.protocol("Unsupported protocol version.")
        }
        guard let type = dict["type"] as? String else {
            throw CloudflareRelayError.protocol("Frame has no type.")
        }
        switch type {
        case "viewer-lease":
            guard let viewerId = dict["viewerId"] as? String, validIdentifier(viewerId),
                  let expiresAt = JSONObject.double(dict, "expiresAt"), expiresAt.isFinite, expiresAt > 0,
                  let ttlMs = JSONObject.int(dict, "ttlMs"), (1...CloudflareViewerLease.maxLeaseMs).contains(ttlMs) else {
                throw CloudflareRelayError.protocol("Malformed viewer lease.")
            }
            return .viewerLease(viewerId: viewerId, expiresAt: expiresAt, ttlMs: ttlMs)
        case "revoke":
            guard let id = dict["revocationId"] as? String, validIdentifier(id),
                  let viewerId = dict["viewerId"] as? String, validIdentifier(viewerId) else {
                throw CloudflareRelayError.protocol("Malformed viewer revocation.")
            }
            return .revoke(revocationId: id, viewerId: viewerId)
        case "ready":
            return .ready
        case "ping":
            guard let t = JSONObject.double(dict, "t"), t.isFinite else {
                throw CloudflareRelayError.protocol("Malformed heartbeat frame.")
            }
            return .ping(t: t)
        case "pong":
            guard let t = JSONObject.double(dict, "t"), t.isFinite else {
                throw CloudflareRelayError.protocol("Malformed heartbeat frame.")
            }
            return .pong(t: t)
        case "request":
            guard let rid = dict["rid"] as? String, !rid.isEmpty,
                  let viewerId = dict["viewerId"] as? String, !viewerId.isEmpty,
                  let method = dict["method"] as? String,
                  let path = dict["path"] as? String else {
                throw CloudflareRelayError.protocol("Malformed request frame.")
            }
            guard ["GET", "POST", "DELETE"].contains(method) else {
                throw CloudflareRelayError.protocol("Unsupported request method.")
            }
            guard dict["body"] == nil || dict["body"] is [String: Any] else {
                throw CloudflareRelayError.protocol("Request body must be a JSON object.")
            }
            let body = dict["body"] as? [String: Any]
            guard let timeoutMs = JSONObject.int(dict, "timeoutMs"),
                  timeoutMs > 0, timeoutMs <= CloudflareRelayFrame.maxRequestTimeoutMs else {
                throw CloudflareRelayError.protocol("Invalid request timeout.")
            }
            return .request(rid: rid, viewerId: viewerId, method: method, path: path, body: body, timeoutMs: timeoutMs)
        case "error":
            guard let code = dict["code"] as? String, !code.isEmpty else {
                throw CloudflareRelayError.protocol("Malformed error frame.")
            }
            let message = (dict["message"] as? String) ?? ""
            let rid = (dict["rid"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return .error(rid: rid, code: code, message: message)
        case "hello", "status", "response", "revoked":
            // Upstream-only frame types arriving from the Worker are a
            // protocol violation; the Worker never sends them.
            throw CloudflareRelayError.protocol("Unexpected frame type from worker.")
        default:
            throw CloudflareRelayError.protocol("Unknown frame type.")
        }
    }
}

enum CloudflareRelayError: Error {
    /// Protocol-level violation (malformed frame, unknown type, size). The
    /// connection is torn down and reconnected.
    case `protocol`(String)
}
