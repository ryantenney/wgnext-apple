// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation

/// One on-demand rule, as written in an `[OnDemand]` section of a wg-quick
/// config. Mirrors `NEOnDemandRule` without importing NetworkExtension, so the
/// parser, the unit tests and the Linux typecheck can all use it; the app
/// converts it to the system type when saving. See DESIGN-on-demand-rules.md.
public struct OnDemandRule: Codable, Equatable {

    public enum Action: String, Codable, CaseIterable {
        case connect
        case disconnect
        case ignore
        case evaluateConnection
    }

    public enum InterfaceType: String, Codable, CaseIterable {
        case any
        case wiFi
        case cellular
        case ethernet
        /// Cellular on iOS, Ethernet on macOS: the same mapping the simple
        /// on-demand presets use, so a config works in both apps.
        case nonWiFi
    }

    public enum Probe: Codable, Equatable {
        /// `Connect` rules get the captive-portal probe; other rules get none.
        case automatic
        /// No probe, even on a `Connect` rule.
        case none
        case url(URL)
    }

    public var action: Action
    public var interfaceType: InterfaceType
    public var ssids: [String]
    public var dnsSearchDomains: [String]
    public var dnsServers: [String]
    public var probe: Probe

    // Only for `.evaluateConnection`.
    public var connectDomains: [String]
    public var neverConnectDomains: [String]
    /// Applies to `connectDomains`: if these servers cannot resolve the name, connect.
    public var domainDNSServers: [String]
    /// Applies to `connectDomains`: if this URL cannot be fetched, connect.
    public var domainProbeURL: URL?

    public init(action: Action,
                interfaceType: InterfaceType = .any,
                ssids: [String] = [],
                dnsSearchDomains: [String] = [],
                dnsServers: [String] = [],
                probe: Probe = .automatic,
                connectDomains: [String] = [],
                neverConnectDomains: [String] = [],
                domainDNSServers: [String] = [],
                domainProbeURL: URL? = nil) {
        self.action = action
        self.interfaceType = interfaceType
        self.ssids = ssids
        self.dnsSearchDomains = dnsSearchDomains
        self.dnsServers = dnsServers
        self.probe = probe
        self.connectDomains = connectDomains
        self.neverConnectDomains = neverConnectDomains
        self.domainDNSServers = domainDNSServers
        self.domainProbeURL = domainProbeURL
    }

    /// True when the rule matches on every network: no interface, SSID, DNS or
    /// probe condition. A `Connect` rule's automatic captive-portal probe does
    /// not count, so behind a portal such a rule can still fall through; see
    /// `unreachableRuleIndices` for which later rules can never match.
    public var isCatchAll: Bool {
        if interfaceType != .any || !ssids.isEmpty || !dnsSearchDomains.isEmpty || !dnsServers.isEmpty {
            return false
        }
        if case .url = probe { return false }
        return true
    }
}

// MARK: - wg-quick representation

extension OnDemandRule {

    public enum ParseError: Error, Equatable {
        case noAction
        case invalidAction(String)
        case invalidInterface(String)
        case invalidDNSServer(String)
        case invalidProbeURL(String)
        case invalidValue(key: String, value: String)
        case unterminatedQuote(String)
        case domainKeyWithoutEvaluateConnection(String)
        case evaluateConnectionWithoutDomains
        case domainOptionWithoutConnectDomains(String)
        case unrecognizedKey(String)
    }

    /// Lowercased keys accepted in an `[OnDemand]` section.
    static let wgQuickKeys: Set<String> = [
        "action", "interface", "ssid", "dnssearchdomain", "dnsserver", "probeurl",
        "connectdomains", "neverconnectdomains", "domaindnsserver", "domainprobeurl"
    ]

    /// Keys that may appear on several lines; their values are joined with a comma.
    static let wgQuickListKeys: Set<String> = [
        "ssid", "dnssearchdomain", "dnsserver", "connectdomains", "neverconnectdomains", "domaindnsserver"
    ]

    private static let domainKeys: [String] = ["connectdomains", "neverconnectdomains", "domaindnsserver", "domainprobeurl"]

    /// Builds a rule from the attributes of one `[OnDemand]` section. Keys are
    /// lowercased; list values may still contain quoted items.
    init(wgQuickAttributes attributes: [String: String]) throws {
        for key in attributes.keys where !OnDemandRule.wgQuickKeys.contains(key) {
            throw ParseError.unrecognizedKey(key)
        }

        guard let rawAction = attributes["action"] else { throw ParseError.noAction }
        let actionString = try OnDemandRule.single(rawAction, key: "Action")
        guard let action = Action(wgQuickValue: actionString) else {
            throw ParseError.invalidAction(actionString)
        }

        var interfaceType = InterfaceType.any
        if let raw = attributes["interface"] {
            let value = try OnDemandRule.single(raw, key: "Interface")
            guard let parsed = InterfaceType(wgQuickValue: value) else {
                throw ParseError.invalidInterface(value)
            }
            interfaceType = parsed
        }

        let ssids = try OnDemandRule.list(attributes["ssid"], key: "SSID")
        for ssid in ssids where ssid.isEmpty {
            throw ParseError.invalidValue(key: "SSID", value: "\"\"")
        }
        let dnsSearchDomains = try OnDemandRule.list(attributes["dnssearchdomain"], key: "DNSSearchDomain")
        for domain in dnsSearchDomains where !OnDemandRule.isPlausibleDomain(domain) {
            throw ParseError.invalidValue(key: "DNSSearchDomain", value: domain)
        }
        let dnsServers = try OnDemandRule.list(attributes["dnsserver"], key: "DNSServer")
        for server in dnsServers where !OnDemandRule.isIPAddress(server) {
            throw ParseError.invalidDNSServer(server)
        }

        var probe = Probe.automatic
        if let raw = attributes["probeurl"] {
            let value = try OnDemandRule.single(raw, key: "ProbeURL")
            if value.lowercased() == "none" {
                probe = .none
            } else {
                guard let url = OnDemandRule.probeURL(value) else { throw ParseError.invalidProbeURL(value) }
                probe = .url(url)
            }
        }

        if action != .evaluateConnection {
            for key in OnDemandRule.domainKeys where attributes[key] != nil {
                throw ParseError.domainKeyWithoutEvaluateConnection(OnDemandRule.wgQuickKeyName(key))
            }
        }

        let connectDomains = try OnDemandRule.list(attributes["connectdomains"], key: "ConnectDomains")
        for domain in connectDomains where !OnDemandRule.isPlausibleDomain(domain) {
            throw ParseError.invalidValue(key: "ConnectDomains", value: domain)
        }
        let neverConnectDomains = try OnDemandRule.list(attributes["neverconnectdomains"], key: "NeverConnectDomains")
        for domain in neverConnectDomains where !OnDemandRule.isPlausibleDomain(domain) {
            throw ParseError.invalidValue(key: "NeverConnectDomains", value: domain)
        }
        let domainDNSServers = try OnDemandRule.list(attributes["domaindnsserver"], key: "DomainDNSServer")
        for server in domainDNSServers where !OnDemandRule.isIPAddress(server) {
            throw ParseError.invalidDNSServer(server)
        }
        var domainProbeURL: URL?
        if let raw = attributes["domainprobeurl"] {
            let value = try OnDemandRule.single(raw, key: "DomainProbeURL")
            guard let url = OnDemandRule.probeURL(value) else { throw ParseError.invalidProbeURL(value) }
            domainProbeURL = url
        }

        if action == .evaluateConnection {
            if connectDomains.isEmpty && neverConnectDomains.isEmpty {
                throw ParseError.evaluateConnectionWithoutDomains
            }
            if connectDomains.isEmpty {
                if !domainDNSServers.isEmpty { throw ParseError.domainOptionWithoutConnectDomains("DomainDNSServer") }
                if domainProbeURL != nil { throw ParseError.domainOptionWithoutConnectDomains("DomainProbeURL") }
            }
        }

        self.init(action: action, interfaceType: interfaceType, ssids: ssids,
                  dnsSearchDomains: dnsSearchDomains, dnsServers: dnsServers, probe: probe,
                  connectDomains: connectDomains, neverConnectDomains: neverConnectDomains,
                  domainDNSServers: domainDNSServers, domainProbeURL: domainProbeURL)
    }

    /// The section, header included, as it should appear in a config file.
    public func wgQuickSection() -> String {
        var output = "[OnDemand]\n"
        output.append("Action = \(action.wgQuickValue)\n")
        if interfaceType != .any {
            output.append("Interface = \(interfaceType.wgQuickValue)\n")
        }
        if !ssids.isEmpty {
            output.append("SSID = \(OnDemandRule.joinedList(ssids))\n")
        }
        if !dnsSearchDomains.isEmpty {
            output.append("DNSSearchDomain = \(OnDemandRule.joinedList(dnsSearchDomains))\n")
        }
        if !dnsServers.isEmpty {
            output.append("DNSServer = \(OnDemandRule.joinedList(dnsServers))\n")
        }
        switch probe {
        case .automatic:
            break
        case .none:
            output.append("ProbeURL = none\n")
        case .url(let url):
            output.append("ProbeURL = \(OnDemandRule.quotedIfNeeded(url.absoluteString))\n")
        }
        if action == .evaluateConnection {
            if !connectDomains.isEmpty {
                output.append("ConnectDomains = \(OnDemandRule.joinedList(connectDomains))\n")
            }
            if !neverConnectDomains.isEmpty {
                output.append("NeverConnectDomains = \(OnDemandRule.joinedList(neverConnectDomains))\n")
            }
            if !domainDNSServers.isEmpty {
                output.append("DomainDNSServer = \(OnDemandRule.joinedList(domainDNSServers))\n")
            }
            if let domainProbeURL = domainProbeURL {
                output.append("DomainProbeURL = \(OnDemandRule.quotedIfNeeded(domainProbeURL.absoluteString))\n")
            }
        }
        return output
    }

    /// Errors from `rules(fromWgQuickSections:)`, which reads a text made only
    /// of `[OnDemand]` sections (a group's rules, which have no config file).
    public enum SectionsParseError: Error, Equatable {
        /// A line that is neither a section header nor `Key = value`, or a
        /// `Key = value` line before the first `[OnDemand]` header.
        case invalidLine(String)
        /// A section header other than `[OnDemand]`, e.g. `[Interface]`.
        case unexpectedSection(String)
        /// A key given twice in one section that does not take a list.
        case multipleEntriesForKey(String)
        /// Section `index` (zero-based) is not a valid rule.
        case invalidRule(index: Int, error: ParseError)
    }

    /// Reads a text made only of `[OnDemand]` sections, in the same syntax as
    /// in a tunnel's config file: comments, blank lines, quoting and repeated
    /// list keys behave the same, and each section goes through
    /// `init(wgQuickAttributes:)`. Returns nil when the text has no sections
    /// (empty, or only comments and blank lines).
    public static func rules(fromWgQuickSections text: String) throws -> [OnDemandRule]? {
        var rules = [OnDemandRule]()
        var attributes: [String: String]?

        func finishSection() throws {
            guard let sectionAttributes = attributes else { return }
            do {
                rules.append(try OnDemandRule(wgQuickAttributes: sectionAttributes))
            } catch let error as ParseError {
                throw SectionsParseError.invalidRule(index: rules.count, error: error)
            }
        }

        for line in text.split(whereSeparator: { $0.isNewline }) {
            let trimmedLine = stripComment(line).trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedLine.isEmpty { continue }
            if trimmedLine.hasPrefix("[") {
                guard trimmedLine.lowercased() == "[ondemand]" else {
                    throw SectionsParseError.unexpectedSection(trimmedLine)
                }
                try finishSection()
                attributes = [:]
                continue
            }
            guard let equalsIndex = trimmedLine.firstIndex(of: "="), attributes != nil else {
                throw SectionsParseError.invalidLine(trimmedLine)
            }
            let keyWithCase = trimmedLine[..<equalsIndex].trimmingCharacters(in: .whitespacesAndNewlines)
            let key = keyWithCase.lowercased()
            let value = trimmedLine[trimmedLine.index(after: equalsIndex)...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard wgQuickKeys.contains(key) else {
                throw SectionsParseError.invalidRule(index: rules.count, error: .unrecognizedKey(keyWithCase))
            }
            if let presentValue = attributes?[key] {
                guard wgQuickListKeys.contains(key) else {
                    throw SectionsParseError.multipleEntriesForKey(keyWithCase)
                }
                attributes?[key] = presentValue + "," + value
            } else {
                attributes?[key] = value
            }
        }
        try finishSection()
        return rules.isEmpty ? nil : rules
    }

    /// The rules as `[OnDemand]` sections separated by blank lines; what
    /// `rules(fromWgQuickSections:)` reads back.
    public static func wgQuickSections(_ rules: [OnDemandRule]) -> String {
        return rules.map { $0.wgQuickSection() }.joined(separator: "\n")
    }

    private static func wgQuickKeyName(_ lowercasedKey: String) -> String {
        switch lowercasedKey {
        case "connectdomains": return "ConnectDomains"
        case "neverconnectdomains": return "NeverConnectDomains"
        case "domaindnsserver": return "DomainDNSServer"
        case "domainprobeurl": return "DomainProbeURL"
        default: return lowercasedKey
        }
    }
}

extension OnDemandRule.Action {
    init?(wgQuickValue: String) {
        switch wgQuickValue.lowercased() {
        case "connect": self = .connect
        case "disconnect": self = .disconnect
        case "ignore": self = .ignore
        case "evaluateconnection": self = .evaluateConnection
        default: return nil
        }
    }

    public var wgQuickValue: String {
        switch self {
        case .connect: return "Connect"
        case .disconnect: return "Disconnect"
        case .ignore: return "Ignore"
        case .evaluateConnection: return "EvaluateConnection"
        }
    }
}

extension OnDemandRule.InterfaceType {
    init?(wgQuickValue: String) {
        switch wgQuickValue.lowercased() {
        case "any": self = .any
        case "wifi": self = .wiFi
        case "cellular": self = .cellular
        case "ethernet": self = .ethernet
        case "nonwifi": self = .nonWiFi
        default: return nil
        }
    }

    public var wgQuickValue: String {
        switch self {
        case .any: return "Any"
        case .wiFi: return "WiFi"
        case .cellular: return "Cellular"
        case .ethernet: return "Ethernet"
        case .nonWiFi: return "NonWiFi"
        }
    }
}

// MARK: - Quoted values

extension OnDemandRule {

    /// The part of a line before its comment. A `#` inside double quotes is
    /// text, not a comment; used only for `[OnDemand]` lines so that
    /// `[Interface]` and `[Peer]` keep wg-quick's plain rule.
    static func stripComment(_ line: Substring) -> Substring {
        var inQuotes = false
        var escaped = false
        for index in line.indices {
            let character = line[index]
            if escaped {
                escaped = false
            } else if inQuotes && character == "\\" {
                escaped = true
            } else if character == "\"" {
                inQuotes.toggle()
            } else if character == "#" && !inQuotes {
                return line[..<index]
            }
        }
        return line
    }

    /// Splits a comma-separated value into items, honouring double quotes.
    /// Unquoted items are trimmed and may not contain `"`; quoted items are
    /// kept exactly, with `\"` and `\\` unescaped. Empty unquoted items are
    /// dropped, so a trailing comma is harmless.
    static func list(_ value: String?, key: String) throws -> [String] {
        guard let value = value else { return [] }
        let characters = Array(value)
        var items = [String]()
        var index = 0

        func skipBlanks() {
            while index < characters.count, characters[index] == " " || characters[index] == "\t" {
                index += 1
            }
        }

        while true {
            skipBlanks()
            if index < characters.count, characters[index] == "\"" {
                index += 1
                var item = ""
                var isClosed = false
                while index < characters.count {
                    let character = characters[index]
                    index += 1
                    if character == "\\" {
                        guard index < characters.count, characters[index] == "\"" || characters[index] == "\\" else {
                            throw ParseError.invalidValue(key: key, value: value)
                        }
                        item.append(characters[index])
                        index += 1
                    } else if character == "\"" {
                        isClosed = true
                        break
                    } else {
                        item.append(character)
                    }
                }
                guard isClosed else { throw ParseError.unterminatedQuote(value) }
                skipBlanks()
                guard index == characters.count || characters[index] == "," else {
                    throw ParseError.invalidValue(key: key, value: value)
                }
                items.append(item)
            } else {
                var item = ""
                while index < characters.count, characters[index] != "," {
                    guard characters[index] != "\"" else { throw ParseError.invalidValue(key: key, value: value) }
                    item.append(characters[index])
                    index += 1
                }
                let trimmed = item.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { items.append(trimmed) }
            }
            if index >= characters.count { break }
            index += 1 // the comma
        }
        return items
    }

    /// A single-valued key: exactly one item, quoted or not.
    static func single(_ value: String, key: String) throws -> String {
        let items = try list(value, key: key)
        guard items.count == 1, let item = items.first else {
            throw ParseError.invalidValue(key: key, value: value)
        }
        return item
    }

    /// Writes an item so that `list` reads it back unchanged.
    static func quotedIfNeeded(_ item: String) -> String {
        let hasSpecialCharacter = item.contains { $0 == "," || $0 == "#" || $0 == "\"" || $0 == "\\" || $0.isNewline }
        let needsQuotes = item.isEmpty || hasSpecialCharacter
            || item.first?.isWhitespace == true
            || item.last?.isWhitespace == true
        guard needsQuotes else { return item }
        let escaped = item.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    static func joinedList(_ items: [String]) -> String {
        return items.map { quotedIfNeeded($0) }.joined(separator: ", ")
    }

    // The validators below are what the parser checks each value with; the
    // iOS rule editor validates its fields with them too.

    /// An http or https URL with a host, or nil.
    public static func probeURL(_ string: String) -> URL? {
        guard let url = URL(string: string), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host != nil else { return nil }
        return url
    }

    public static func isIPAddress(_ string: String) -> Bool {
        var ipv4 = in_addr()
        var ipv6 = in6_addr()
        return inet_pton(AF_INET, string, &ipv4) == 1 || inet_pton(AF_INET6, string, &ipv6) == 1
    }

    /// A domain, optionally with a leading `*.` wildcard.
    public static func isPlausibleDomain(_ string: String) -> Bool {
        var domain = Substring(string)
        if domain.hasPrefix("*.") {
            domain = domain.dropFirst(2)
        }
        guard !domain.isEmpty, !domain.contains(where: { $0.isWhitespace || $0 == "*" || $0 == "/" }) else { return false }
        return true
    }
}

// MARK: - Rule list checks

extension OnDemandRule {

    /// Wi-Fi, and the platform's other interface (cellular on iOS, Ethernet
    /// on macOS): the two kinds of network a rule's interface can name.
    private enum NetworkKind {
        case wiFi
        case other
    }

    /// The kinds of network the rule can match, where `platformNonWiFi` is
    /// the platform's own non-Wi-Fi interface (`.cellular` on iOS,
    /// `.ethernet` on macOS). Empty for a rule naming the other platform's
    /// interface, which is dropped when the rules are applied.
    private func networkKinds(platformNonWiFi: InterfaceType) -> Set<NetworkKind> {
        switch interfaceType {
        case .any:
            return [.wiFi, .other]
        case .wiFi:
            return [.wiFi]
        case .nonWiFi:
            return [.other]
        case .cellular, .ethernet:
            return interfaceType == platformNonWiFi ? [.other] : []
        }
    }

    /// No SSID, DNS or probe-URL condition: the interface alone decides
    /// whether the rule matches. A `Connect` rule's automatic captive-portal
    /// probe does not count, as in `isCatchAll`.
    private var hasOnlyInterfaceCondition: Bool {
        if !ssids.isEmpty || !dnsSearchDomains.isEmpty || !dnsServers.isEmpty {
            return false
        }
        if case .url = probe { return false }
        return true
    }

    /// Indices of rules that can never match, because the networks they
    /// could match are all matched by earlier rules with no condition besides
    /// the interface. A `Connect` rule's automatic captive-portal probe does
    /// count as a condition here: on a network behind a portal that rule does
    /// not match and evaluation moves on, so `[Connect] [Disconnect]` is not
    /// flagged. Rules for an interface this platform lacks are left to
    /// `platformInterfaceType` checks and never flagged here.
    public static func unreachableRuleIndices(in rules: [OnDemandRule], platformNonWiFi: InterfaceType) -> [Int] {
        var matchedKinds = Set<NetworkKind>()
        var unreachable = [Int]()
        for (index, rule) in rules.enumerated() {
            let kinds = rule.networkKinds(platformNonWiFi: platformNonWiFi)
            if !kinds.isEmpty && kinds.isSubset(of: matchedKinds) {
                unreachable.append(index)
                continue
            }
            let hasCaptivePortalProbe = rule.action == .connect && rule.probe == .automatic
            if rule.hasOnlyInterfaceCondition && !hasCaptivePortalProbe {
                matchedKinds.formUnion(kinds)
            }
        }
        return unreachable
    }

    /// Whether every network matches at least one rule, treating a `Connect`
    /// rule's automatic captive-portal probe as no condition (it only fails
    /// while a portal is in the way). Every preset's expansion passes. What
    /// the system does on a network that matches no rule is not confirmed
    /// (DESIGN-on-demand-rules.md, open question 1), so editors suggest ending
    /// the list with a rule for any network when this is false.
    public static func coversEveryNetwork(_ rules: [OnDemandRule], platformNonWiFi: InterfaceType) -> Bool {
        var matchedKinds = Set<NetworkKind>()
        for rule in rules where rule.hasOnlyInterfaceCondition {
            matchedKinds.formUnion(rule.networkKinds(platformNonWiFi: platformNonWiFi))
        }
        return matchedKinds == [.wiFi, .other]
    }
}
