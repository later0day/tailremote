import Foundation

/// Host candidate source for the Cloudflare Direct relay (docs §7).
///
/// Usable GUA host candidates are preferred. IPv4 fallback is gathered by
/// TailRTC on the media socket, not guessed from local interface addresses.
enum CloudflareHostCandidates {
    /// C's helper is linked in this build (compile-time guarantee).
    static let supported: Bool = true

    /// Public IPv6 GUA candidates (deduplicated, capped by C). Empty when
    /// this Mac has none; IPv4 srflx gathering can still supply candidates.
    static func publicIPv6() -> [String] {
        guard supported else { return [] }
        return DirectNetwork.publicIPv6Addresses()
    }
}
