import Foundation

/// Local authority for one authenticated viewer on one WSS connection.
/// Both wall-clock cookie expiry and a monotonic, at-most-60s lease apply.
/// Packet/input queues check this object directly, independently of timers.
final class CloudflareViewerLease: @unchecked Sendable {
    static let maxLeaseMs = 60_000
    private let lock = NSLock()
    private var revoked = false
    private var expiresAt: Double = 0
    private var deadline: UInt64 = 0

    init(expiresAt: Double, ttlMs: Int) {
        renew(expiresAt: expiresAt, ttlMs: ttlMs)
    }

    func renew(expiresAt: Double, ttlMs: Int) {
        lock.withLock {
            guard !revoked else { return }
            if deadline != 0 && (deadline <= DispatchTime.now().uptimeNanoseconds || self.expiresAt <= Date().timeIntervalSince1970 * 1000) {
                revoked = true
                return
            }
            self.expiresAt = expiresAt
            deadline = DispatchTime.now().uptimeNanoseconds + UInt64(max(0, min(ttlMs, Self.maxLeaseMs))) * 1_000_000
        }
    }

    var remaining: TimeInterval {
        lock.withLock {
            guard !revoked else { return 0 }
            let now = DispatchTime.now().uptimeNanoseconds
            let monotonic = deadline > now ? Double(deadline - now) / 1_000_000_000 : 0
            return max(0, min(monotonic, expiresAt / 1000 - Date().timeIntervalSince1970))
        }
    }

    var isValid: Bool { remaining > 0 }

    func revoke() { lock.withLock { revoked = true } }
}
