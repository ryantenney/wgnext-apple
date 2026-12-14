// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import NetworkExtension

/// Conversion between the config file's `OnDemandRule` and the system's
/// `NEOnDemandRule`. Both the simple presets (`ActivateOnDemandOption`) and
/// `[OnDemand]` sections go through here, so they produce identical rules.
/// See DESIGN-on-demand-rules.md.
extension OnDemandRule {

    #if os(iOS)
    static let platformNonWiFiInterfaceType: NEOnDemandRuleInterfaceType = .cellular
    #elseif os(macOS)
    static let platformNonWiFiInterfaceType: NEOnDemandRuleInterfaceType = .ethernet
    #else
    #error("Unimplemented")
    #endif

    /// A Connect rule with `probeURL` set only matches if the system can fetch the URL
    /// and receive a 200 without redirection. On a captive-portal network the portal
    /// intercepts the request, so on-demand holds off until the user has signed in —
    /// otherwise the tunnel claims the default route and blackholes the sign-in flow.
    /// Must be plain HTTP so the portal can intercept it; the fetch is performed by the
    /// system's on-demand evaluator, so App Transport Security does not apply.
    /// See DESIGN-captive-portal-handling.md.
    static let captivePortalProbeURL = URL(string: "http://captive.apple.com/hotspot-detect.html")!

    /// The system interface type, or nil when this platform has no such
    /// interface (`Cellular` on macOS, `Ethernet` on iOS).
    var platformInterfaceType: NEOnDemandRuleInterfaceType? {
        switch interfaceType {
        case .any:
            return .any
        case .wiFi:
            return .wiFi
        case .nonWiFi:
            return OnDemandRule.platformNonWiFiInterfaceType
        case .cellular:
            #if os(iOS)
            return .cellular
            #else
            return nil
            #endif
        case .ethernet:
            #if os(macOS)
            return .ethernet
            #else
            return nil
            #endif
        }
    }

    /// The system rule, or nil when the rule names an interface this platform lacks.
    func makeSystemRule() -> NEOnDemandRule? {
        guard let interfaceType = platformInterfaceType else { return nil }
        let rule: NEOnDemandRule
        switch action {
        case .connect:
            rule = NEOnDemandRuleConnect()
        case .disconnect:
            rule = NEOnDemandRuleDisconnect()
        case .ignore:
            rule = NEOnDemandRuleIgnore()
        case .evaluateConnection:
            let evaluateRule = NEOnDemandRuleEvaluateConnection()
            var connectionRules = [NEEvaluateConnectionRule]()
            if !connectDomains.isEmpty {
                let connectRule = NEEvaluateConnectionRule(matchDomains: connectDomains, andAction: .connectIfNeeded)
                connectRule.useDNSServers = domainDNSServers.isEmpty ? nil : domainDNSServers
                connectRule.probeURL = domainProbeURL
                connectionRules.append(connectRule)
            }
            if !neverConnectDomains.isEmpty {
                connectionRules.append(NEEvaluateConnectionRule(matchDomains: neverConnectDomains, andAction: .neverConnect))
            }
            evaluateRule.connectionRules = connectionRules
            rule = evaluateRule
        }
        rule.interfaceTypeMatch = interfaceType
        rule.ssidMatch = ssids.isEmpty ? nil : ssids
        rule.dnsSearchDomainMatch = dnsSearchDomains.isEmpty ? nil : dnsSearchDomains
        rule.dnsServerAddressMatch = dnsServers.isEmpty ? nil : dnsServers
        switch probe {
        case .automatic:
            rule.probeURL = action == .connect ? OnDemandRule.captivePortalProbeURL : nil
        case .none:
            rule.probeURL = nil
        case .url(let url):
            rule.probeURL = url
        }
        return rule
    }

    /// Reads a system rule back. The platform's non-Wi-Fi interface comes back
    /// as `.nonWiFi`, and the automatic captive-portal probe as `.automatic`.
    init?(systemRule rule: NEOnDemandRule) {
        let action: Action
        switch rule.action {
        case .connect: action = .connect
        case .disconnect: action = .disconnect
        case .ignore: action = .ignore
        case .evaluateConnection: action = .evaluateConnection
        @unknown default: return nil
        }

        let interfaceType: InterfaceType
        switch rule.interfaceTypeMatch {
        case .any: interfaceType = .any
        case .wiFi: interfaceType = .wiFi
        case OnDemandRule.platformNonWiFiInterfaceType: interfaceType = .nonWiFi
        default: return nil
        }

        let probe: Probe
        if let url = rule.probeURL {
            probe = (action == .connect && url == OnDemandRule.captivePortalProbeURL) ? .automatic : .url(url)
        } else {
            probe = action == .connect ? .none : .automatic
        }

        var connectDomains = [String]()
        var neverConnectDomains = [String]()
        var domainDNSServers = [String]()
        var domainProbeURL: URL?
        if let evaluateRule = rule as? NEOnDemandRuleEvaluateConnection {
            for connectionRule in evaluateRule.connectionRules ?? [] {
                switch connectionRule.action {
                case .connectIfNeeded:
                    connectDomains += connectionRule.matchDomains
                    domainDNSServers += connectionRule.useDNSServers ?? []
                    domainProbeURL = domainProbeURL ?? connectionRule.probeURL
                case .neverConnect:
                    neverConnectDomains += connectionRule.matchDomains
                @unknown default:
                    continue
                }
            }
        }

        self.init(action: action, interfaceType: interfaceType,
                  ssids: rule.ssidMatch ?? [],
                  dnsSearchDomains: rule.dnsSearchDomainMatch ?? [],
                  dnsServers: rule.dnsServerAddressMatch ?? [],
                  probe: probe,
                  connectDomains: connectDomains, neverConnectDomains: neverConnectDomains,
                  domainDNSServers: domainDNSServers, domainProbeURL: domainProbeURL)
    }

    /// Sets the manager's on-demand rules. `nil` or an empty list removes
    /// them, which also disarms on-demand; otherwise whether on-demand is
    /// armed is left as it was (a new manager starts disarmed).
    static func apply(_ rules: [OnDemandRule]?, on tunnelProviderManager: NETunnelProviderManager) {
        let systemRules = (rules ?? []).compactMap { rule -> NEOnDemandRule? in
            guard let systemRule = rule.makeSystemRule() else {
                wg_log(.info, message: "On-demand: skipping a \(rule.action.wgQuickValue) rule for \(rule.interfaceType.wgQuickValue), which this platform does not have")
                return nil
            }
            return systemRule
        }
        tunnelProviderManager.onDemandRules = systemRules.isEmpty ? nil : systemRules
        tunnelProviderManager.isOnDemandEnabled = !systemRules.isEmpty && tunnelProviderManager.isOnDemandEnabled
    }

    /// For comparing against a preset's expansion: the platform's own name for
    /// its non-Wi-Fi interface means the same as `NonWiFi`, and tunnels saved
    /// before the captive-portal probe existed have Connect rules with no probe.
    var normalizedForPresetMatching: OnDemandRule {
        var rule = self
        if rule.platformInterfaceType == OnDemandRule.platformNonWiFiInterfaceType {
            rule.interfaceType = .nonWiFi
        }
        if rule.probe == .none {
            rule.probe = .automatic
        }
        return rule
    }
}
