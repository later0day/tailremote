import Foundation

/// Host candidate source for the Cloudflare Direct relay (docs §7).
///
/// v1 offers **public IPv6 GUA host candidates only**, via boundary C's
/// `DirectNetwork.publicIPv6Addresses()`. This shim is the single seam
/// boundary B depends on; it compiles only when C's helper is integrated
/// (a missing helper fails the build loudly rather than degrading at
/// runtime). There is deliberately no IPv4 fallback, no srflx gathering,
/// and no TURN: a Mac without a global IPv6 address reports that it has
/// no candidates, and the offer fails with a clear error.
enum CloudflareHostCandidates {
    /// C's helper is linked in this build (compile-time guarantee).
    static let supported: Bool = true

    /// Public IPv6 GUA candidates (deduplicated, capped by C). Empty when
    /// this Mac has none — callers must surface that as a hard failure,
    /// never fall back to another address family.
    static func publicIPv6() -> [String] {
        guard supported else { return [] }
        return DirectNetwork.publicIPv6Addresses()
    }
}
