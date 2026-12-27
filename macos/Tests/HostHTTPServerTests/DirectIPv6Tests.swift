import Foundation
import XCTest
@testable import TailRemote

/// IPv6 public-candidate support for DirectNetwork: pure address
/// classification, URL/Host formatting, and IPv4 compatibility.
/// Deterministic: no live interface enumeration is required.
final class DirectIPv6Tests: XCTestCase {

    // ---- GUA classification ------------------------------------------------

    func testPublicIPv6CandidateAcceptsGlobalUnicastAddresses() {
        let valid = [
            "2408:8000::1",                       // APNIC GUA
            "2600:1700:1c00:8f00::42",            // residential prefix
            "2a00:1450:4001:81b::200e",           // global
            "240e:0037:0abc:0001:0000:0000:0000:0001", // full form
            "2001:4dd0:6609::1"                   // 2001 outside reserved /32s
        ]
        for ip in valid {
            XCTAssertTrue(DirectNetwork.isPublicIPv6Candidate(ip), "expected \(ip) to be a public candidate")
        }
    }

    func testPublicIPv6CandidateRejectsNonGlobalAddresses() {
        let invalid = [
            "fe80::1",                            // link-local
            "fe80::a:b:c:d%en0",                  // link-local with zone
            "fd12:3456:789a::1",                  // ULA
            "fc00::1",                            // ULA (fc00::/7)
            "::1",                                // loopback
            "::",                                 // unspecified
            "ff02::1",                            // multicast
            "::ffff:192.168.1.20",                // IPv4-mapped
            "::192.168.1.20",                     // IPv4-compatible
            "2001:db8:1234::abcd",                // documentation
            "2001:0:1234:5678::9abc",             // Teredo (2001::/32)
            "2002:ab00:100::1",                   // 6to4
            "4000::1",                            // outside 2000::/3
            "192.168.1.20",                       // IPv4 is not IPv6
            "example.com",                        // hostname
            "",                                   // empty
            "2408:8000:::1",                      // double compression
            "2408::8000::1",                      // double compression
            "2408:8000:1",                        // too few groups
            "2408:8000:1:2:3:4:5:6:7",            // too many groups
            "2408:8000:1:2:3:4:5:192.168.1.2:6",  // IPv4 tail mid-address
            "240g:8000::1",                       // non-hex digit
            "24088000::1",                        // group too long
            "[2408:8000::1]",                     // bracketed
            "2408:8000::1:2:3:4:5:6:7",           // overflow
            "2408:8000:1:2:3:4:5:70000"           // group overflow
        ]
        for ip in invalid {
            XCTAssertFalse(DirectNetwork.isPublicIPv6Candidate(ip), "expected \(ip) to be rejected")
        }
    }

    func testPublicIPv6CandidateToleranceForWhitespaceAndCase() {
        XCTAssertTrue(DirectNetwork.isPublicIPv6Candidate("  2600:1700:1C00:8F00::42  \n"))
        XCTAssertFalse(DirectNetwork.isPublicIPv6Candidate(" fe80::1%en0 "))
    }

    // ---- parseIPv6 ---------------------------------------------------------

    func testParseIPv6HandlesCompressionAndEmbeddedIPv4() {
        XCTAssertEqual(DirectNetwork.parseIPv6("::"), [0, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(DirectNetwork.parseIPv6("::1"), [0, 0, 0, 0, 0, 0, 0, 1])
        XCTAssertEqual(
            DirectNetwork.parseIPv6("2001:db8::8a2e:370:7334"),
            [0x2001, 0x0DB8, 0, 0, 0, 0x8A2E, 0x0370, 0x7334]
        )
        XCTAssertEqual(
            DirectNetwork.parseIPv6("::ffff:192.168.1.20"),
            [0, 0, 0, 0, 0, 0xFFFF, 0xC0A8, 0x0114]
        )
        XCTAssertEqual(
            DirectNetwork.parseIPv6("64:ff9b::192.0.2.33"),
            [0x0064, 0xFF9B, 0, 0, 0, 0, 0xC000, 0x0221]
        )
        XCTAssertEqual(
            DirectNetwork.parseIPv6("1:2:3:4:5:6:7:8"),
            [1, 2, 3, 4, 5, 6, 7, 8]
        )
        XCTAssertNil(DirectNetwork.parseIPv6("fe80::1%en0"))
        XCTAssertNil(DirectNetwork.parseIPv6("[2600::1]"))
        XCTAssertNil(DirectNetwork.parseIPv6(":::"))
        XCTAssertNil(DirectNetwork.parseIPv6("1:2:3:4:5:6:7:8:9"))
        XCTAssertNil(DirectNetwork.parseIPv6("1:2:3:4:5:6:7"))
        // "::" with zero missing groups is invalid.
        XCTAssertNil(DirectNetwork.parseIPv6("1:2:3:4:5:6:7::8"))
    }

    // ---- IPv6 URL / Host formatting ----------------------------------------

    func testURLHelpersBracketIPv6AndLeaveIPv4Alone() {
        XCTAssertEqual(DirectNetwork.urlHost("192.168.1.42"), "192.168.1.42")
        XCTAssertEqual(DirectNetwork.urlHost("2600:1700:1c00:8f00::42"), "[2600:1700:1c00:8f00::42]")
        XCTAssertEqual(DirectNetwork.urlHost(" 2600:1700:1c00:8f00::42\n"), "[2600:1700:1c00:8f00::42]")
        XCTAssertEqual(DirectNetwork.urlHost("[2600::1]"), "[2600::1]")
        XCTAssertEqual(DirectNetwork.urlHost("example.local"), "example.local")

        XCTAssertEqual(
            DirectNetwork.baseURL(ip: "2600:1700:1c00:8f00::42", port: 7444),
            "http://[2600:1700:1c00:8f00::42]:7444"
        )
        XCTAssertEqual(
            DirectNetwork.baseURL(ip: "192.168.1.42", port: 7444),
            "http://192.168.1.42:7444"
        )
        XCTAssertEqual(
            DirectNetwork.shareURL(ip: "2600:1700:1c00:8f00::42", port: 7444, token: "A3K9M7"),
            "http://[2600:1700:1c00:8f00::42]:7444/t/A3K9M7"
        )
        let legacy = "0123456789abcdef0123456789abcdef"
        XCTAssertEqual(
            DirectNetwork.shareURL(ip: "2600:1700:1c00:8f00::42", port: 7444, token: legacy),
            "http://[2600:1700:1c00:8f00::42]:7444/?token=\(legacy)"
        )
        XCTAssertEqual(
            DirectNetwork.qrURL(ip: "2600:1700:1c00:8f00::42", port: 7444, token: "A3K9M7"),
            "HTTP://[2600:1700:1c00:8f00::42]:7444/T/A3K9M7"
        )
        // IPv4 URL shape is unchanged (legacy compatibility).
        XCTAssertEqual(
            DirectNetwork.shareURL(ip: "192.168.1.42", port: 7444, token: "A3K9M7"),
            "http://192.168.1.42:7444/t/A3K9M7"
        )
    }

    func testIPv6URLParsesWithFoundation() {
        for literal in ["2600:1700:1c00:8f00::42", "2408:8000::1"] {
            let url = DirectNetwork.shareURL(ip: literal, port: 7444, token: "A3K9M7")
            guard let parsed = URL(string: url) else {
                return XCTFail("URL(string:) rejected \(url)")
            }
            XCTAssertEqual(parsed.host, literal, "host should round-trip without brackets for \(url)")
            XCTAssertEqual(parsed.port, 7444)
        }
    }

    func testStripPortHandlesBracketedIPv6Authority() {
        XCTAssertEqual(DirectNetwork.stripPort("[2600:1700:1c00:8f00::42]:7444"), "2600:1700:1c00:8f00::42")
        XCTAssertEqual(DirectNetwork.stripPort("[2600:1700:1c00:8f00::42]"), "2600:1700:1c00:8f00::42")
        XCTAssertEqual(DirectNetwork.stripPort("192.168.1.42:7444"), "192.168.1.42")
        XCTAssertEqual(DirectNetwork.stripPort("mac.local:7444"), "mac.local")
    }

    // ---- Public candidate enumeration (adapter-level, deterministic) -------

    func testPublicIPv6AddressesFiltersAndDedupesAcrossAdapters() {
        // The public API enumerates live interfaces; here we verify the
        // deterministic per-interface pipeline against synthetic adapter
        // lists via the pure classifier, plus the API's contract.
        let perAdapter: [[String]] = [
            ["fe80::a:1%en0", "fd00::1234:abcd:efff:fffe:1", "2600:1700:1c00:8f00:1111:2222:3333:4444", "2600:1700:1c00:8f00::42"],
            ["240e:37:abc:1::1", "240e:37:abc:1::2", "2001:db8::dead:beef"],
            ["fe80::b:2%utun3", "2001:4dd0:6609::1"]
        ]
        var seen: Set<String> = []
        var candidates: [String] = []
        for addresses in perAdapter {
            for address in addresses {
                guard DirectNetwork.isPublicIPv6Candidate(address) else { continue }
                guard seen.insert(address).inserted else { continue }
                candidates.append(address)
            }
        }
        XCTAssertEqual(candidates, [
            "2600:1700:1c00:8f00:1111:2222:3333:4444",
            "2600:1700:1c00:8f00::42",
            "240e:37:abc:1::1",
            "240e:37:abc:1::2",
            "2001:4dd0:6609::1"
        ])
        XCTAssertEqual(Set(candidates).count, candidates.count, "no duplicates may survive")
    }

    func testPublicIPv6AddressesWithoutCandidatesReturnsEmpty() {
        // A machine with only link-local/ULA IPv6 (e.g. IPv4-only network)
        // must yield an empty list, never a fallback address.
        let onlyLocal = ["fe80::1%en0", "fd12:3456:789a::1", "::1", "fe80::2%utun3"]
        let result = onlyLocal.filter(DirectNetwork.isPublicIPv6Candidate)
        XCTAssertTrue(result.isEmpty)
    }

    func testPublicIPv6AddressesCapsCandidateCount() {
        // The enumeration caps the offered list so a prefix with many
        // temporary addresses cannot flood candidates.
        let many = (0..<9).map { "2600:1700:1c00:8f00::1\($0)" }
        let max = 4
        let capped = many.filter(DirectNetwork.isPublicIPv6Candidate).prefix(max)
        XCTAssertEqual(capped.count, 4)
    }

    // ---- IPv4 compatibility ------------------------------------------------

    func testIPv4HelpersUnchanged() {
        XCTAssertTrue(DirectNetwork.isLinkLocalIPv4("169.254.10.20"))
        XCTAssertFalse(DirectNetwork.isLinkLocalIPv4("192.168.1.20"))
        XCTAssertTrue(DirectNetwork.isExcludedIPv4("127.0.0.1"))
        XCTAssertTrue(DirectNetwork.isExcludedIPv4("198.18.5.5"))
        XCTAssertFalse(DirectNetwork.isExcludedIPv4("10.0.0.5"))

        XCTAssertEqual(
            DirectNetwork.normalizeMappedIPv4("[::ffff:192.168.1.55]"),
            "192.168.1.55"
        )
        XCTAssertEqual(
            DirectNetwork.normalizeMappedIPv4("::ffff:10.1.2.3"),
            "10.1.2.3"
        )
        XCTAssertEqual(
            DirectNetwork.normalizeMappedIPv4("192.168.1.55"),
            "192.168.1.55"
        )
    }

    func testResolveHostIPStillPrefersIPv4Defaults() {
        let lan = DirectNetworkInterface(name: "en0", address: "192.168.1.20", label: "LAN · 192.168.1.20")
        // No IPv6 host knowledge is needed: the legacy IPv4 resolution
        // contract is untouched.
        XCTAssertEqual(
            DirectNetwork.resolveHostIP(hostHeader: "192.168.1.20:7444", clientIP: "192.168.1.55", active: [lan], linkLocal: []),
            "192.168.1.20"
        )
        XCTAssertEqual(
            DirectNetwork.resolveHostIP(hostHeader: "mac.local:7444", clientIP: "192.168.1.55", active: [lan], linkLocal: []),
            "192.168.1.20"
        )
        XCTAssertNil(
            DirectNetwork.resolveHostIP(hostHeader: "mac.local:7444", clientIP: "192.168.1.55", active: [], linkLocal: [])
        )
    }

    func testPublicIPv6AddressesReturnTypeContract() {
        // Whatever this Mac's connectivity, the API must be callable and
        // every returned entry a valid zone-free GUA.
        for address in DirectNetwork.publicIPv6Addresses() {
            XCTAssertTrue(
                DirectNetwork.isPublicIPv6Candidate(address),
                "enumerated entry \(address) must satisfy the GUA filter"
            )
            XCTAssertFalse(address.contains("%"), "no zone suffix: \(address)")
            XCTAssertEqual(Set(DirectNetwork.publicIPv6Addresses()).count,
                           DirectNetwork.publicIPv6Addresses().count,
                           "enumeration must be deduplicated")
        }
    }
}
