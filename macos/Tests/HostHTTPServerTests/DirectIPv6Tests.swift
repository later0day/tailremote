import Darwin
import Foundation
import XCTest
@testable import TailRemote

/// IPv6 public-candidate support for DirectNetwork: pure address
/// classification, the real candidate-selection pipeline
/// (publicIPv6Addresses(from:)) fed with synthetic interface lists,
/// URL/Host formatting, and IPv4 compatibility. Deterministic: live
/// interface enumeration is only smoke-checked, never asserted on.
final class DirectIPv6Tests: XCTestCase {
    func testUnusableAddressDoesNotConsumeAnyCappedSlot() {
        var addresses = (1...4).map { iface("en0", "2600::\($0)") }
        addresses[0].addressUsable = false // deprecated
        addresses[1].addressUsable = false // tentative / DAD duplicate
        addresses.append(iface("en0", "2600::5"))
        addresses.append(iface("en0", "2600::6"))
        XCTAssertEqual(DirectNetwork.publicIPv6Addresses(from: addresses), ["2600::3", "2600::4", "2600::5", "2600::6"])
    }

    private func iface(_ name: String, _ address: String) -> DirectNetworkInterface {
        DirectNetworkInterface(name: name, address: address, label: "\(name) · \(address)")
    }

    // ---- GUA classification ------------------------------------------------

    func testPublicIPv6CandidateAcceptsGlobalUnicastAddresses() {
        let valid = [
            "2408:8000::1",                             // APNIC GUA
            "2600:1700:1c00:8f00::42",                  // residential prefix
            "2a00:1450:4001:81b::200e",                 // global
            "240e:0037:0abc:0001:0000:0000:0000:0001",  // full form
            "2001:4dd0:6609::1"                         // 2001 outside reserved /32s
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
            "64:ff9b::192.0.2.33",                // well-known prefix (outside 2000::/3)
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
            "240g:8000::1",                       // non-hex digit
            "24088000::1",                        // group too long
            "[2408:8000::1]",                     // bracketed
            "  fe80::1 ",                         // whitespace-padded link-local
            "2600::1%eth0"                        // zone suffix on a GUA
        ]
        for ip in invalid {
            XCTAssertFalse(DirectNetwork.isPublicIPv6Candidate(ip), "expected \(ip) to be rejected")
        }
    }

    func testPublicIPv6CandidateToleranceForWhitespaceAndCase() {
        XCTAssertTrue(DirectNetwork.isPublicIPv6Candidate("  2600:1700:1C00:8F00::42  \n"))
        XCTAssertFalse(DirectNetwork.isPublicIPv6Candidate(" fe80::1%en0 "))
    }

    // ---- parseIPv6 (inet_pton wrapper) ---------------------------------------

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
        // Leading zeros and uppercase are valid IPv6 text.
        XCTAssertEqual(
            DirectNetwork.parseIPv6("2600:1700:1C00:8F00:0000:0000:0000:0042"),
            [0x2600, 0x1700, 0x1C00, 0x8F00, 0, 0, 0, 0x0042]
        )
        XCTAssertNil(DirectNetwork.parseIPv6("fe80::1%en0"))
        XCTAssertNil(DirectNetwork.parseIPv6("[2600::1]"))
        XCTAssertNil(DirectNetwork.parseIPv6(":::"))
        XCTAssertNil(DirectNetwork.parseIPv6("1:2:3:4:5:6:7:8:9"))
        XCTAssertNil(DirectNetwork.parseIPv6("1:2:3:4:5:6:7"))
        // "2600::1:443" IS a valid literal (groups :1 and :443) — inet_pton
        // accepts it; port stripping is the caller's job (stripPort).
        XCTAssertEqual(
            DirectNetwork.parseIPv6("2600::1:443"),
            [0x2600, 0, 0, 0, 0, 0, 1, 0x443]
        )
        XCTAssertNil(DirectNetwork.parseIPv6("192.168.1.20"))
        XCTAssertNil(DirectNetwork.parseIPv6(""))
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

    // ---- Candidate pipeline (the production path, synthetic inputs) --------

    func testPipelineFiltersClassifiesDedupesAndSorts() {
        // Interfaces as enumerateIPv6Interfaces() would hand them over:
        // non-virtual adapters first (en0 before en1, both before the
        // virtual ones), addresses in numeric order within an adapter.
        // The tunnel GUA is skipped outright (not merely ranked last),
        // ULA/link-local dropped, duplicates collapse.
        let interfaces = [
            // en0 GUA first (lowest adapter name among non-virtual).
            iface("en0", "2600:1700:1c00:8f00::9"),
            // en1: two GUAs — numeric order puts ::1 before ::42 even
            // though "42" < "1" lexicographically after "::".
            iface("en1", "2409:8a28:ec1:4801::1"),
            iface("en1", "2409:8a28:ec1:4801::42"),
            // ULA and link-local on the physical adapter: dropped.
            iface("en1", "fd00::1234:abcd:efff:fffe:1"),
            iface("en1", "fe80::1483:e707:fd87:3fc%en1"),
            // Virtual adapters, ordered after physical ones by the
            // enumerator: awdl0's link-local (virtual and zoned) and a
            // tunnel's GUA (real but unreachable from the internet).
            iface("awdl0", "fe80::d0ac:a4ff:fe52:2ca3%awdl0"),
            iface("utun4", "2600:1700:dead:beef::1")
        ]
        let result = DirectNetwork.publicIPv6Addresses(from: interfaces)
        XCTAssertEqual(result, [
            "2600:1700:1c00:8f00::9",
            "2409:8a28:ec1:4801::1",
            "2409:8a28:ec1:4801::42"
        ])
    }

    func testPipelineSkipsVirtualAdapterFamilies() {
        // Each of these adapter names carries a GUA; none may appear.
        // Deterministic addresses (no Int.random, stable assertions).
        let virtualNames = [
            "utun4", "tun0", "tap1", "wg0", "bridge100", "br-abc",
            "veth0", "virbr0", "lxcbr0", "docker0", "vmnet1",
            "vnic3", "feth1", "awdl0", "llw0", "zt0", "et_1",
            "tailscale0", "zerotier0", "easytier0", "netbird0",
            "nebula0", "clash0", "mihomo0", "vmware0", "parallels0",
            "virtualbox0", "vboxnet0", "hyper-v0", "wsl0", "podman0",
            "flannel0", "wt0", "npcap0"
        ]
        let interfaces = virtualNames.enumerated().map { iface($0.element, "2600:1700:1c00:8f00::\($0.offset + 1)") }
        XCTAssertTrue(DirectNetwork.publicIPv6Addresses(from: interfaces).isEmpty)

        // And a lone virtual GUA must not consume a slot that a physical
        // GUA later in the list would fill.
        let mixed = [iface("utun3", "2600:1700:aaaa::1")]
            + (0..<4).map { iface("en0", "2600:1700:1c00:8f00::\($0 + 10)") }
        XCTAssertEqual(
            DirectNetwork.publicIPv6Addresses(from: mixed),
            ["2600:1700:1c00:8f00::10", "2600:1700:1c00:8f00::11",
             "2600:1700:1c00:8f00::12", "2600:1700:1c00:8f00::13"]
        )
    }

    func testPipelineDoesNotTreatPhysicalAdaptersAsVirtual() {
        // Real macOS physical-style names stay eligible.
        for name in ["en0", "en1", "en5", "en6", "eth0", "eno1", "ge0", "wifi0"] {
            let result = DirectNetwork.publicIPv6Addresses(from: [iface(name, "2600:1700:1c00:8f00::1")])
            XCTAssertEqual(result, ["2600:1700:1c00:8f00::1"], "\(name) must remain a physical adapter")
        }
    }

    func testPipelineDeduplicatesEquivalentTextualForms() {
        // Same address, different spellings: one canonical candidate.
        let interfaces = [
            iface("en0", "2600:0000:0000:0000:0000:0000:0000:0001"),
            iface("en0", "2600:0:0:0:0:0:0:1"),
            iface("en1", "2600::1"),
            iface("en1", "2600:0::1")
        ]
        XCTAssertEqual(DirectNetwork.publicIPv6Addresses(from: interfaces), ["2600::1"])
    }

    func testPipelineCapsAtFourCandidates() {
        let interfaces = (0..<7).map { iface("en0", "2600:1700:1c00:8f00::\($0 + 1)") }
        let result = DirectNetwork.publicIPv6Addresses(from: interfaces)
        XCTAssertEqual(result.count, 4)
        XCTAssertEqual(result, ["2600:1700:1c00:8f00::1", "2600:1700:1c00:8f00::2",
                                "2600:1700:1c00:8f00::3", "2600:1700:1c00:8f00::4"])
    }

    func testPipelineWithoutCandidatesReturnsEmpty() {
        // IPv4-only machine: no GUA anywhere, no fallback address offered.
        let interfaces = [
            iface("en0", "192.168.1.20"),
            iface("en0", "fe80::1483:e707:fd87:3fc%en0"),
            iface("en0", "fd12:3456:789a::1"),
            iface("utun3", "fe80::6248:6878:172a:c085%utun3")
        ]
        XCTAssertTrue(DirectNetwork.publicIPv6Addresses(from: interfaces).isEmpty)
        // And truly nothing at all.
        XCTAssertTrue(DirectNetwork.publicIPv6Addresses(from: []).isEmpty)
    }

    func testPipelineOutputIsCanonicalForURLUse() {
        // The pipeline emits inet_ntop canonical text, so consumers can
        // bracket it directly for URL authorities.
        let interfaces = [
            iface("en0", "2600:0000:0000:0000:0000:0000:0000:0042")
        ]
        let result = DirectNetwork.publicIPv6Addresses(from: interfaces)
        XCTAssertEqual(result, ["2600::42"])
        XCTAssertEqual(DirectNetwork.urlHost(result[0]), "[2600::42]")
        XCTAssertEqual(DirectNetwork.shareURL(ip: result[0], port: 7444, token: "A3K9M7"),
                       "http://[2600::42]:7444/t/A3K9M7")
    }

    // ---- Live enumeration smoke check (no machine-specific assertions) -----

    func testLiveEnumerationReturnTypeContract() {
        // Whatever this Mac's connectivity, every returned entry must be
        // a zone-free GUA literal, the list deduplicated and capped.
        let live = DirectNetwork.publicIPv6Addresses()
        XCTAssertTrue(live.count <= 4, "cap must hold on live enumeration")
        for address in live {
            XCTAssertTrue(DirectNetwork.isPublicIPv6Candidate(address),
                          "enumerated entry \(address) must satisfy the GUA filter")
            XCTAssertFalse(address.contains("%"), "no zone suffix: \(address)")
        }
        XCTAssertEqual(live.count, Set(live).count, "live enumeration must be deduplicated")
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
}
