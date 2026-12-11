// SPDX-License-Identifier: MIT
// Copyright © 2026 Ryan Tenney.

import XCTest

class OnDemandRuleTests: XCTestCase {

    /// Reads one `[OnDemand]` section body the way the wg-quick parser does:
    /// quote-aware comment stripping, lowercased keys, repeated list keys
    /// joined with a comma.
    private func rule(_ body: String) throws -> OnDemandRule {
        var attributes = [String: String]()
        for line in body.split(whereSeparator: { $0.isNewline }) {
            let stripped = OnDemandRule.stripComment(line).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let equalsIndex = stripped.firstIndex(of: "=") else { continue }
            let key = stripped[..<equalsIndex].trimmingCharacters(in: .whitespaces).lowercased()
            let value = stripped[stripped.index(after: equalsIndex)...].trimmingCharacters(in: .whitespaces)
            if let present = attributes[key] {
                XCTAssertTrue(OnDemandRule.wgQuickListKeys.contains(key), "\(key) repeated")
                attributes[key] = present + "," + value
            } else {
                attributes[key] = value
            }
        }
        return try OnDemandRule(wgQuickAttributes: attributes)
    }

    private func sectionBody(_ rule: OnDemandRule) -> String {
        return rule.wgQuickSection().split(separator: "\n").dropFirst().joined(separator: "\n")
    }

    private func assertParseError(_ body: String, _ expected: OnDemandRule.ParseError, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try rule(body), file: file, line: line) { error in
            XCTAssertEqual(error as? OnDemandRule.ParseError, expected, file: file, line: line)
        }
    }

    // MARK: - Lists and quoting

    func testListSplitsAndTrims() throws {
        XCTAssertEqual(try OnDemandRule.list(" Home ,Office,  My Wi-Fi  ", key: "SSID"), ["Home", "Office", "My Wi-Fi"])
        XCTAssertEqual(try OnDemandRule.list("a,,b,", key: "SSID"), ["a", "b"])
        XCTAssertEqual(try OnDemandRule.list(nil, key: "SSID"), [])
    }

    func testQuotedItemsKeepCommasHashesAndSpaces() throws {
        let items = try OnDemandRule.list(#"Home, "Joe's, upstairs", "Café #2", " leading space""#, key: "SSID")
        XCTAssertEqual(items, ["Home", "Joe's, upstairs", "Café #2", " leading space"])
    }

    func testQuotedEscapes() throws {
        XCTAssertEqual(try OnDemandRule.list(#""say \"hi\"", "back\\slash""#, key: "SSID"), [#"say "hi""#, #"back\slash"#])
    }

    func testMalformedQuoting() {
        XCTAssertThrowsError(try OnDemandRule.list(#""unterminated"#, key: "SSID")) { error in
            XCTAssertEqual(error as? OnDemandRule.ParseError, .unterminatedQuote(#""unterminated"#))
        }
        XCTAssertThrowsError(try OnDemandRule.list(#"Joe"s"#, key: "SSID"))
        XCTAssertThrowsError(try OnDemandRule.list(#""a" b"#, key: "SSID"))
        XCTAssertThrowsError(try OnDemandRule.list(#""bad \n escape""#, key: "SSID"))
    }

    func testQuotedIfNeededRoundTrips() throws {
        let awkward = ["plain", "with, comma", "hash # here", " edge ", #"quote ""#, #"back\slash"#, ""]
        for ssid in awkward {
            let written = OnDemandRule.quotedIfNeeded(ssid)
            XCTAssertEqual(try OnDemandRule.list(written, key: "SSID").first ?? "", ssid, written)
        }
        XCTAssertEqual(OnDemandRule.quotedIfNeeded("plain"), "plain")
    }

    func testCommentStrippingRespectsQuotes() {
        XCTAssertEqual(String(OnDemandRule.stripComment(#"SSID = "Café #2" # trailing"#)), #"SSID = "Café #2" "#)
        XCTAssertEqual(String(OnDemandRule.stripComment("SSID = Home # trailing")), "SSID = Home ")
        XCTAssertEqual(String(OnDemandRule.stripComment(#"SSID = "a \" # b""#)), #"SSID = "a \" # b""#)
    }

    // MARK: - Rules

    func testFullRuleParses() throws {
        let parsed = try rule("""
        Action = disconnect
        Interface = wifi
        SSID = Home, "Joe's, upstairs"
        SSID = "Café #2" # second line
        DNSSearchDomain = corp.example.com
        DNSServer = 192.168.50.1, fd00::53
        ProbeURL = none
        """)
        XCTAssertEqual(parsed.action, .disconnect)
        XCTAssertEqual(parsed.interfaceType, .wiFi)
        XCTAssertEqual(parsed.ssids, ["Home", "Joe's, upstairs", "Café #2"])
        XCTAssertEqual(parsed.dnsSearchDomains, ["corp.example.com"])
        XCTAssertEqual(parsed.dnsServers, ["192.168.50.1", "fd00::53"])
        XCTAssertEqual(parsed.probe, .none)
    }

    func testDefaults() throws {
        let parsed = try rule("Action = Connect")
        XCTAssertEqual(parsed, OnDemandRule(action: .connect))
        XCTAssertTrue(parsed.isCatchAll)
        XCTAssertEqual(parsed.wgQuickSection(), "[OnDemand]\nAction = Connect\n")
    }

    func testEvaluateConnection() throws {
        let parsed = try rule("""
        Action = EvaluateConnection
        ConnectDomains = *.corp.example.com, intranet.example.com
        NeverConnectDomains = www.example.com
        DomainDNSServer = 10.0.0.53
        DomainProbeURL = https://intranet.example.com/health
        """)
        XCTAssertEqual(parsed.connectDomains, ["*.corp.example.com", "intranet.example.com"])
        XCTAssertEqual(parsed.neverConnectDomains, ["www.example.com"])
        XCTAssertEqual(parsed.domainDNSServers, ["10.0.0.53"])
        XCTAssertEqual(parsed.domainProbeURL, URL(string: "https://intranet.example.com/health"))
    }

    func testRoundTrips() throws {
        let rules = [
            OnDemandRule(action: .connect),
            OnDemandRule(action: .disconnect, interfaceType: .wiFi, ssids: ["Home", "Joe's, upstairs", " edge ", #"q"q"#]),
            OnDemandRule(action: .ignore, interfaceType: .nonWiFi, dnsSearchDomains: ["*.corp.example.com"], dnsServers: ["10.0.0.1"]),
            OnDemandRule(action: .connect, interfaceType: .cellular, probe: .url(URL(string: "http://example.com/ok")!)),
            OnDemandRule(action: .connect, interfaceType: .ethernet, probe: .none),
            OnDemandRule(action: .evaluateConnection, connectDomains: ["a.example"], neverConnectDomains: ["b.example"],
                         domainDNSServers: ["10.0.0.53"], domainProbeURL: URL(string: "https://a.example/")),
            OnDemandRule(action: .evaluateConnection, neverConnectDomains: ["b.example"])
        ]
        for original in rules {
            XCTAssertEqual(try rule(sectionBody(original)), original, original.wgQuickSection())
        }
    }

    func testCodableRoundTrip() throws {
        let original = OnDemandRule(action: .disconnect, interfaceType: .wiFi, ssids: ["Home"],
                                    probe: .url(URL(string: "http://example.com/")!))
        let decoded = try JSONDecoder().decode(OnDemandRule.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded, original)
    }

    func testCatchAll() {
        XCTAssertTrue(OnDemandRule(action: .disconnect, probe: .none).isCatchAll)
        XCTAssertFalse(OnDemandRule(action: .connect, interfaceType: .wiFi).isCatchAll)
        XCTAssertFalse(OnDemandRule(action: .connect, ssids: ["x"]).isCatchAll)
        XCTAssertFalse(OnDemandRule(action: .connect, probe: .url(URL(string: "http://e.com/")!)).isCatchAll)
    }

    // MARK: - Errors

    func testErrors() {
        assertParseError("Interface = WiFi", .noAction)
        assertParseError("Action = Maybe", .invalidAction("Maybe"))
        assertParseError("Action = Connect\nInterface = Bluetooth", .invalidInterface("Bluetooth"))
        assertParseError("Action = Connect\nDNSServer = router.local", .invalidDNSServer("router.local"))
        assertParseError("Action = Connect\nProbeURL = ftp://example.com/", .invalidProbeURL("ftp://example.com/"))
        assertParseError("Action = Connect\nConnectDomains = a.example", .domainKeyWithoutEvaluateConnection("ConnectDomains"))
        assertParseError("Action = EvaluateConnection", .evaluateConnectionWithoutDomains)
        assertParseError("Action = EvaluateConnection\nNeverConnectDomains = b.example\nDomainDNSServer = 10.0.0.53",
                         .domainOptionWithoutConnectDomains("DomainDNSServer"))
        assertParseError("Action = Connect\nSSID = \"\"", .invalidValue(key: "SSID", value: "\"\""))
        assertParseError("Action = Connect\nSSIDMatch = Home", .unrecognizedKey("ssidmatch"))
    }

    // MARK: - Sections-only text (group rules)

    private func assertSectionsError(_ text: String, _ expected: OnDemandRule.SectionsParseError, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try OnDemandRule.rules(fromWgQuickSections: text), file: file, line: line) { error in
            XCTAssertEqual(error as? OnDemandRule.SectionsParseError, expected, file: file, line: line)
        }
    }

    func testSectionsParse() throws {
        let rules = try OnDemandRule.rules(fromWgQuickSections: """
        # Home: stay off
        [OnDemand]
        Action = Disconnect
        Interface = WiFi
        SSID = Home, "Joe's, upstairs"
        SSID = "Café #2" # second line

        [ondemand]
        action = connect
        """)
        XCTAssertEqual(rules, [
            OnDemandRule(action: .disconnect, interfaceType: .wiFi, ssids: ["Home", "Joe's, upstairs", "Café #2"]),
            OnDemandRule(action: .connect)
        ])
    }

    func testSectionsWithoutRulesAreNil() throws {
        XCTAssertNil(try OnDemandRule.rules(fromWgQuickSections: ""))
        XCTAssertNil(try OnDemandRule.rules(fromWgQuickSections: "\n  \n# only a comment\n"))
    }

    func testSectionsRoundTrip() throws {
        let rules = [
            OnDemandRule(action: .disconnect, interfaceType: .wiFi, ssids: ["Home", " edge ", #"q"q"#], dnsServers: ["192.168.50.1"]),
            OnDemandRule(action: .ignore, dnsSearchDomains: ["corp.example.com"]),
            OnDemandRule(action: .evaluateConnection, connectDomains: ["*.corp.example.com"], domainDNSServers: ["10.0.0.53"]),
            OnDemandRule(action: .connect, probe: .none)
        ]
        let text = OnDemandRule.wgQuickSections(rules)
        XCTAssertEqual(try OnDemandRule.rules(fromWgQuickSections: text), rules, text)
        XCTAssertEqual(OnDemandRule.wgQuickSections([OnDemandRule(action: .connect), OnDemandRule(action: .disconnect)]),
                       "[OnDemand]\nAction = Connect\n\n[OnDemand]\nAction = Disconnect\n")
    }

    func testSectionsErrors() {
        assertSectionsError("Action = Connect", .invalidLine("Action = Connect"))
        assertSectionsError("[OnDemand]\nAction = Connect\njunk", .invalidLine("junk"))
        assertSectionsError("[Interface]\nPrivateKey = x", .unexpectedSection("[Interface]"))
        assertSectionsError("[OnDemand]\nAction = Connect\n[Peer]", .unexpectedSection("[Peer]"))
        assertSectionsError("[OnDemand]\nAction = Connect\nAction = Disconnect", .multipleEntriesForKey("Action"))
        assertSectionsError("[OnDemand]\nAction = Connect\n\n[OnDemand]\nAction = Maybe",
                            .invalidRule(index: 1, error: .invalidAction("Maybe")))
        assertSectionsError("[OnDemand]\nAction = Connect\n[OnDemand]\nSSIDMatch = Home",
                            .invalidRule(index: 1, error: .unrecognizedKey("SSIDMatch")))
        assertSectionsError("[OnDemand]\nInterface = WiFi", .invalidRule(index: 0, error: .noAction))
        assertSectionsError("[OnDemand]", .invalidRule(index: 0, error: .noAction))
    }
}
