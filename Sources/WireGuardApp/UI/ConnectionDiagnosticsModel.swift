// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation
import NetworkExtension

struct DiagnosticsRow {
    let key: String
    let value: String
}

struct DiagnosticsSection {
    let title: String
    let rows: [DiagnosticsRow]
}

/// Builds the rows shown by the connection details ("nerd") view on both platforms.
///
/// The input is the app-side `TunnelContainer` plus the raw dictionary the Network
/// Extension returns for IPC message type 5 (see `PacketTunnelProvider.buildDiagnostics`).
/// Everything here is presentation logic: nothing is fetched, and nothing is cached
/// beyond the previous traffic sample used to derive throughput.
final class ConnectionDiagnosticsModel {

    let tunnel: TunnelContainer

    /// The most recent payload from the extension, or nil when the tunnel is not running.
    private(set) var diagnostics: [String: Any]?

    /// When `diagnostics` was received.
    private(set) var receivedAt: Date?

    /// Throughput per runtime key ("runtime", "innerRuntime", "outerRuntime"), derived
    /// from consecutive samples.
    private var rates: [String: (rx: Double, tx: Double)] = [:]
    private var previousSample: (date: Date, counters: [String: (rx: UInt64, tx: UInt64)])?

    /// Cap on routing-table rows so a busy host does not produce a thousand-row section.
    private let maxRoutingTableRows = 200

    init(tunnel: TunnelContainer) {
        self.tunnel = tunnel
    }

    // MARK: - Updating

    func update(with diagnostics: [String: Any]) {
        let now = Date()
        var counters: [String: (rx: UInt64, tx: UInt64)] = [:]
        for key in ["runtime", "innerRuntime", "outerRuntime"] {
            guard let runtime = Self.dict(diagnostics[key]) else { continue }
            counters[key] = (Self.uint64(runtime["rxBytes"]) ?? 0, Self.uint64(runtime["txBytes"]) ?? 0)
        }
        if let previous = previousSample {
            let elapsed = now.timeIntervalSince(previous.date)
            if elapsed > 0.5 {
                for (key, current) in counters {
                    guard let before = previous.counters[key] else { continue }
                    let rx = current.rx >= before.rx ? Double(current.rx - before.rx) / elapsed : 0
                    let tx = current.tx >= before.tx ? Double(current.tx - before.tx) / elapsed : 0
                    rates[key] = (rx, tx)
                }
                previousSample = (now, counters)
            }
        } else {
            previousSample = (now, counters)
        }
        self.diagnostics = diagnostics
        self.receivedAt = now
    }

    /// Forget runtime state (the tunnel went down).
    func clearRuntime() {
        diagnostics = nil
        receivedAt = nil
        rates = [:]
        previousSample = nil
    }

    // MARK: - Sections

    func sections() -> [DiagnosticsSection] {
        var sections: [DiagnosticsSection] = [overviewSection()]

        if let diagnostics = diagnostics {
            let mode = Self.string(diagnostics["mode"]) ?? "single"
            if mode == "tunnelInTunnel" {
                sections.append(tunnelChainSection(diagnostics))
                sections.append(trafficSection(diagnostics, runtimeKey: "outerRuntime", title: tr("diagnosticsSectionOuterTunnelTraffic")))
                sections.append(trafficSection(diagnostics, runtimeKey: "innerRuntime", title: tr("diagnosticsSectionInnerTunnelTraffic")))
            } else {
                sections.append(trafficSection(diagnostics, runtimeKey: "runtime", title: tr("diagnosticsSectionTraffic")))
            }
            sections.append(interfaceSection(diagnostics))
            sections.append(dnsSection(diagnostics))
            sections.append(tunnelRoutesSection(diagnostics))
            if mode == "tunnelInTunnel" {
                sections.append(contentsOf: peerSections(diagnostics, runtimeKey: "outerRuntime", endpointsKey: "outerEndpoints", titlePrefix: tr("diagnosticsSectionOuterPeer")))
                sections.append(contentsOf: peerSections(diagnostics, runtimeKey: "innerRuntime", endpointsKey: "endpoints", titlePrefix: tr("diagnosticsSectionInnerPeer")))
            } else {
                sections.append(contentsOf: peerSections(diagnostics, runtimeKey: "runtime", endpointsKey: "endpoints", titlePrefix: tr("diagnosticsSectionPeer")))
            }
            if mode == "failover" || Self.dict(diagnostics["failover"]) != nil {
                sections.append(contentsOf: failoverSections(diagnostics))
            }
            sections.append(networkPathSection(diagnostics))
            sections.append(localInterfacesSection(diagnostics))
            sections.append(sessionSection(diagnostics))
            sections.append(processSection(diagnostics))
            sections.append(routingTableSection(diagnostics))
        } else {
            sections.append(contentsOf: configuredSections())
        }

        return sections.filter { !$0.rows.isEmpty }
    }

    // MARK: Overview

    private func overviewSection() -> DiagnosticsSection {
        var rows: [DiagnosticsRow] = [
            DiagnosticsRow(key: tr("diagnosticsKeyName"), value: tunnel.name),
            DiagnosticsRow(key: tr("diagnosticsKeyType"), value: kindDescription),
            DiagnosticsRow(key: tr("diagnosticsKeyStatus"), value: Self.statusDescription(for: tunnel)),
            DiagnosticsRow(key: tr("diagnosticsKeyOnDemand"), value: onDemandDescription)
        ]

        if let diagnostics = diagnostics {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyExtensionMode"), value: Self.modeDescription(Self.string(diagnostics["mode"]))))
            if let state = Self.string(diagnostics["adapterState"]) {
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyAdapterState"), value: Self.adapterStateDescription(state)))
            }
            if let connectedSince = Self.date(diagnostics["connectedSince"]) {
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyConnectedSince"), value: FormattingHelpers.prettyDateTime(connectedSince)))
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyUptime"), value: FormattingHelpers.prettyDuration(Date().timeIntervalSince(connectedSince))))
            }
            if let reason = Self.string(diagnostics["activationReason"]) {
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyActivatedBy"), value: reason == "onDemand" ? tr("diagnosticsActivatedByOnDemand") : tr("diagnosticsActivatedByApp")))
            }
            if let failover = Self.dict(diagnostics["failover"]), let active = Self.string(failover["activeConfig"]) {
                let index = Self.int(failover["activeIndex"]) ?? 0
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyActiveConfig"), value: tr(format: "diagnosticsConfigWithIndex (%1$@ and %2$d)", active, index)))
            }
            if let version = Self.string(diagnostics["backendVersion"]) {
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyBackend"), value: "wireguard-go \(version)"))
            }
            if let receivedAt = receivedAt {
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeySnapshot"), value: FormattingHelpers.prettyTime(receivedAt)))
            }
        } else if tunnel.status == .inactive {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyLiveData"), value: tr("diagnosticsConnectForDetails")))
        }

        return DiagnosticsSection(title: tr("diagnosticsSectionOverview"), rows: rows)
    }

    private var kindDescription: String {
        switch tunnel.groupKind {
        case .some(.failover): return tr("tunnelsHomeSectionFailoverGroup")
        case .some(.tunnelInTunnel): return tr("tunnelsListSectionTiTGroups")
        case .none: return tr("diagnosticsKindTunnel")
        }
    }

    private var onDemandDescription: String {
        guard tunnel.hasOnDemandRules else { return tr("diagnosticsOnDemandNotConfigured") }
        if tunnel.isOnDemandSuspended { return tr("diagnosticsOnDemandSuspended") }
        return tunnel.isActivateOnDemandEnabled ? tr("diagnosticsOnDemandEnabled") : tr("diagnosticsOnDemandDisabled")
    }

    static func statusDescription(for tunnel: TunnelContainer) -> String {
        switch tunnel.status {
        case .inactive: return tr("tunnelStatusInactive")
        case .activating: return tr("tunnelStatusActivating")
        case .active: return tr("tunnelStatusActive")
        case .deactivating: return tr("tunnelStatusDeactivating")
        case .reasserting: return tr("tunnelStatusReasserting")
        case .restarting: return tr("tunnelStatusRestarting")
        case .waiting: return tr("tunnelStatusWaiting")
        }
    }

    private static func modeDescription(_ mode: String?) -> String {
        switch mode {
        case "failover": return tr("diagnosticsModeFailover")
        case "tunnelInTunnel": return tr("diagnosticsModeTiT")
        default: return tr("diagnosticsModeSingle")
        }
    }

    private static func adapterStateDescription(_ state: String) -> String {
        switch state {
        case "started": return tr("diagnosticsStateRunning")
        case "startedTiT": return tr("diagnosticsStateRunningTiT")
        case "temporaryShutdown": return tr("diagnosticsStatePaused")
        case "temporaryShutdownTiT": return tr("diagnosticsStatePausedTiT")
        case "stopped": return tr("diagnosticsStateStopped")
        default: return state
        }
    }

    // MARK: Tunnel-in-tunnel chain

    private func tunnelChainSection(_ diagnostics: [String: Any]) -> DiagnosticsSection {
        var rows: [DiagnosticsRow] = []
        let chain = Self.dict(diagnostics["tunnelInTunnel"]) ?? [:]
        if let outer = Self.dict(chain["outer"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyOuterServerA"), value: Self.string(outer["name"]) ?? "—"))
            let endpoints = Self.dicts(outer["peers"]).compactMap { Self.string($0["endpoint"]) }
            if !endpoints.isEmpty {
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyOuterEndpoint"), value: endpoints.joined(separator: ", ")))
            }
        }
        if let inner = Self.dict(chain["inner"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyInnerServerB"), value: Self.string(inner["name"]) ?? "—"))
            let endpoints = Self.dicts(inner["peers"]).compactMap { Self.string($0["endpoint"]) }
            if !endpoints.isEmpty {
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyInnerEndpoint"), value: tr(format: "diagnosticsViaOuter (%@)", endpoints.joined(separator: ", "))))
            }
        }
        if let outerIP = Self.string(diagnostics["titOuterInterfaceIP"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyOuterInterfaceIP"), value: outerIP))
        }
        rows.append(DiagnosticsRow(key: tr("diagnosticsKeyPacketPath"), value: tr("diagnosticsPacketPath")))
        return DiagnosticsSection(title: tr("diagnosticsSectionTunnelChain"), rows: rows)
    }

    // MARK: Traffic

    private func trafficSection(_ diagnostics: [String: Any], runtimeKey: String, title: String) -> DiagnosticsSection {
        guard let runtime = Self.dict(diagnostics[runtimeKey]) else {
            return DiagnosticsSection(title: title, rows: [DiagnosticsRow(key: tr("diagnosticsKeyRuntimeStats"), value: tr("diagnosticsUnavailable"))])
        }
        var rows: [DiagnosticsRow] = []
        let rx = Self.uint64(runtime["rxBytes"]) ?? 0
        let tx = Self.uint64(runtime["txBytes"]) ?? 0
        rows.append(DiagnosticsRow(key: tr("diagnosticsKeyReceived"), value: FormattingHelpers.prettyBytes(rx)))
        rows.append(DiagnosticsRow(key: tr("diagnosticsKeySent"), value: FormattingHelpers.prettyBytes(tx)))
        if let rate = rates[runtimeKey] {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyReceiveRate"), value: FormattingHelpers.prettyRate(rate.rx)))
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeySendRate"), value: FormattingHelpers.prettyRate(rate.tx)))
        } else {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyThroughput"), value: tr("diagnosticsSampling")))
        }
        if let handshake = Self.date(runtime["lastHandshakeTime"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyLatestHandshake"), value: FormattingHelpers.prettyTimeAgo(since: handshake)))
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyHandshakeTime"), value: FormattingHelpers.prettyDateTime(handshake)))
        } else {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyLatestHandshake"), value: tr("diagnosticsNoneYet")))
        }
        let peers = Self.dicts(runtime["peers"])
        rows.append(DiagnosticsRow(key: tr("diagnosticsKeyPeers"), value: "\(peers.count)"))
        return DiagnosticsSection(title: title, rows: rows)
    }

    // MARK: Interface

    private func interfaceSection(_ diagnostics: [String: Any]) -> DiagnosticsSection {
        var rows: [DiagnosticsRow] = []
        let settings = Self.dict(diagnostics["networkSettings"]) ?? [:]
        let mode = Self.string(diagnostics["mode"]) ?? "single"
        let runtime = Self.dict(diagnostics[mode == "tunnelInTunnel" ? "innerRuntime" : "runtime"]) ?? [:]
        let interface = Self.dict(runtime["interface"]) ?? [:]

        rows.append(DiagnosticsRow(key: tr("diagnosticsKeyInterface"), value: Self.string(diagnostics["interfaceName"]) ?? tr("diagnosticsUnknown")))
        if let handle = Self.int(diagnostics["tunnelHandle"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyBackendHandle"), value: "\(handle)"))
        }
        if let mtu = Self.int(diagnostics["interfaceMTU"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyInterfaceMTU"), value: "\(mtu)"))
        }
        if let mtu = Self.int(settings["mtu"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyRequestedMTU"), value: "\(mtu)"))
        } else if let overhead = Self.int(settings["tunnelOverheadBytes"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyRequestedMTU"), value: tr(format: "diagnosticsMTUAutomaticOverhead (%d)", overhead)))
        }
        if let configured = Self.int(diagnostics["configuredMTU"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyConfiguredMTU"), value: configured == 0 ? tr("diagnosticsAutomatic") : "\(configured)"))
        }
        if let publicKey = Self.string(interface["publicKey"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyPublicKey"), value: publicKey))
        }
        if let listenPort = Self.int(interface["listenPort"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyListenPort"), value: listenPort == 0 ? tr("diagnosticsEphemeral") : "\(listenPort)"))
        }
        if let fwmark = Self.int(interface["fwmark"]), fwmark != 0 {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyFwmark"), value: "\(fwmark)"))
        }
        let ipv4 = Self.strings(settings["ipv4Addresses"])
        if !ipv4.isEmpty {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyIPv4Addresses"), value: ipv4.joined(separator: ", ")))
        }
        let ipv6 = Self.strings(settings["ipv6Addresses"])
        if !ipv6.isEmpty {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyIPv6Addresses"), value: ipv6.joined(separator: ", ")))
        }
        // Addresses the kernel actually has on the utun, which can differ from what was requested.
        if let name = Self.string(diagnostics["interfaceName"]) {
            let kernelAddresses = Self.dicts(diagnostics["interfaces"])
                .filter { Self.string($0["name"]) == name }
                .compactMap { Self.describeInterfaceAddress($0) }
            if !kernelAddresses.isEmpty {
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyKernelAddresses"), value: kernelAddresses.joined(separator: ", ")))
            }
        }
        if let remote = Self.string(settings["tunnelRemoteAddress"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyTunnelRemoteAddress"), value: remote == "127.0.0.1" ? tr(format: "diagnosticsPlaceholder (%@)", remote) : remote))
        }
        return DiagnosticsSection(title: tr("diagnosticsSectionTunnelInterface"), rows: rows)
    }

    // MARK: DNS

    private func dnsSection(_ diagnostics: [String: Any]) -> DiagnosticsSection {
        let settings = Self.dict(diagnostics["networkSettings"]) ?? [:]
        var rows: [DiagnosticsRow] = []
        let servers = Self.strings(settings["dnsServers"])
        if servers.isEmpty {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyServers"), value: tr("diagnosticsDNSSystemDefault")))
        } else {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyServers"), value: servers.joined(separator: ", ")))
            let search = Self.strings(settings["dnsSearchDomains"])
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeySearchDomains"), value: search.isEmpty ? tr("diagnosticsNone") : search.joined(separator: ", ")))
            let match = Self.strings(settings["dnsMatchDomains"])
            if match == [""] {
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyMatchDomains"), value: tr("diagnosticsAllQueries")))
            } else if !match.isEmpty {
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyMatchDomains"), value: match.joined(separator: ", ")))
            }
            if let noSearch = Self.bool(settings["dnsMatchDomainsNoSearch"]) {
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyMatchWithoutSearch"), value: noSearch ? tr("actionYes") : tr("actionNo")))
            }
        }
        if let path = Self.dict(diagnostics["networkPath"]), let supportsDNS = Self.bool(path["supportsDNS"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyPathSupportsDNS"), value: supportsDNS ? tr("actionYes") : tr("actionNo")))
        }
        return DiagnosticsSection(title: tr("diagnosticsSectionDNS"), rows: rows)
    }

    // MARK: Tunnel routes

    private func tunnelRoutesSection(_ diagnostics: [String: Any]) -> DiagnosticsSection {
        let settings = Self.dict(diagnostics["networkSettings"]) ?? [:]
        var rows: [DiagnosticsRow] = []

        let included4 = Self.strings(settings["ipv4IncludedRoutes"])
        let included6 = Self.strings(settings["ipv6IncludedRoutes"])
        let excluded4 = Self.strings(settings["ipv4ExcludedRoutes"])
        let excluded6 = Self.strings(settings["ipv6ExcludedRoutes"])

        rows.append(DiagnosticsRow(key: tr("diagnosticsKeyIncludedRoutes"), value: "\(included4.count) IPv4, \(included6.count) IPv6"))
        rows.append(DiagnosticsRow(key: tr("diagnosticsKeyExcludedRoutes"), value: "\(excluded4.count) IPv4, \(excluded6.count) IPv6"))
        for route in included4 {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyInclude"), value: route))
        }
        for route in included6 {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyInclude"), value: route))
        }
        for route in excluded4 {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyExclude"), value: route))
        }
        for route in excluded6 {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyExclude"), value: route))
        }

        let excludedIPs = Self.strings(diagnostics["excludedIPs"])
        if !excludedIPs.isEmpty {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyExcludedIPs"), value: excludedIPs.joined(separator: ", ")))
        }
        if Self.bool(diagnostics["excludeLocalNetwork"]) == true {
            let localRoutes = Self.strings(diagnostics["localNetworkRoutes"])
            var value = localRoutes.isEmpty ? tr("diagnosticsLocalNetworkNotFound") : localRoutes.joined(separator: ", ")
            if !localRoutes.isEmpty, let interface = Self.string(diagnostics["localNetworkInterface"]) {
                value = tr(format: "diagnosticsRoutesVia (%1$@ via %2$@)", value, interface)
            }
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyLocalNetworkBypass"), value: value))
        }
        let siblingExclusions = Self.strings(diagnostics["excludedEndpoints"])
        if !siblingExclusions.isEmpty {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeySiblingBypass"), value: siblingExclusions.joined(separator: ", ")))
        }
        let configuredExclusions = Self.strings(diagnostics["configuredExcludedEndpoints"])
        if !configuredExclusions.isEmpty && configuredExclusions != siblingExclusions {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeySiblingBypassConfigured"), value: configuredExclusions.joined(separator: ", ")))
        }
        return DiagnosticsSection(title: tr("diagnosticsSectionTunnelRoutes"), rows: rows)
    }

    // MARK: Peers

    private func peerSections(_ diagnostics: [String: Any], runtimeKey: String, endpointsKey: String, titlePrefix: String) -> [DiagnosticsSection] {
        let runtime = Self.dict(diagnostics[runtimeKey]) ?? [:]
        let peers = Self.dicts(runtime["peers"])
        let resolutions = Self.dicts(diagnostics[endpointsKey])
        guard !peers.isEmpty else { return [] }

        return peers.enumerated().map { index, peer -> DiagnosticsSection in
            var rows: [DiagnosticsRow] = []
            let publicKey = Self.string(peer["publicKey"]) ?? "?"
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyPublicKey"), value: publicKey))

            let resolution = resolutions.first { Self.string($0["publicKey"]) == publicKey }
            if let configured = Self.string(resolution?["configured"]) {
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyConfiguredEndpoint"), value: configured))
            }
            if let resolved = Self.string(resolution?["resolved"]), resolved != Self.string(resolution?["configured"]) {
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyResolvedEndpoint"), value: resolved))
            }
            if let current = Self.string(peer["endpoint"]) {
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyCurrentEndpoint"), value: current))
            } else {
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyCurrentEndpoint"), value: tr("diagnosticsWaitingForPeer")))
            }
            let allowedIPs = Self.strings(peer["allowedIPs"])
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyAllowedIPs"), value: allowedIPs.isEmpty ? tr("diagnosticsNone") : allowedIPs.joined(separator: ", ")))
            if let keepalive = Self.int(peer["persistentKeepalive"]) {
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyPersistentKeepalive"), value: keepalive == 0 ? tr("diagnosticsOff") : tr(format: "diagnosticsKeepaliveEvery (%d)", keepalive)))
            }
            if let psk = Self.bool(peer["presharedKey"]) {
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyPresharedKey"), value: psk ? tr("actionYes") : tr("actionNo")))
            }
            if let handshake = Self.date(peer["lastHandshakeTime"]) {
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyLatestHandshake"), value: FormattingHelpers.prettyTimeAgo(since: handshake)))
            } else {
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyLatestHandshake"), value: tr("diagnosticsNoneYet")))
            }
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyReceived"), value: FormattingHelpers.prettyBytes(Self.uint64(peer["rxBytes"]) ?? 0)))
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeySent"), value: FormattingHelpers.prettyBytes(Self.uint64(peer["txBytes"]) ?? 0)))
            if let version = Self.int(peer["protocolVersion"]) {
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyProtocolVersion"), value: "\(version)"))
            }
            let title = peers.count == 1 ? titlePrefix : tr(format: "diagnosticsSectionNumbered (%1$@ and %2$d)", titlePrefix, index + 1)
            return DiagnosticsSection(title: title, rows: rows)
        }
    }

    // MARK: Failover

    private func failoverSections(_ diagnostics: [String: Any]) -> [DiagnosticsSection] {
        guard let failover = Self.dict(diagnostics["failover"]) else { return [] }
        let monitor = Self.dict(diagnostics["healthMonitor"]) ?? [:]
        let names = Self.strings(failover["configNames"])
        let activeIndex = Self.int(failover["activeIndex"]) ?? 0
        var sections: [DiagnosticsSection] = []

        // State
        var stateRows: [DiagnosticsRow] = []
        if let active = Self.string(failover["activeConfig"]) {
            stateRows.append(DiagnosticsRow(key: tr("diagnosticsKeyActiveConfig"), value: tr(format: "diagnosticsConfigWithIndex (%1$@ and %2$d)", active, activeIndex)))
        }
        if let since = Self.date(monitor["txWithoutRxSince"]) {
            let seconds = Int(Date().timeIntervalSince(since))
            stateRows.append(DiagnosticsRow(key: tr("failoverGroupFieldHealthStatus"), value: tr(format: "diagnosticsUnhealthy (%d)", seconds)))
        } else {
            stateRows.append(DiagnosticsRow(key: tr("failoverGroupFieldHealthStatus"), value: tr("diagnosticsHealthy")))
        }
        if let running = Self.bool(monitor["monitorRunning"]) {
            stateRows.append(DiagnosticsRow(key: tr("diagnosticsKeyHealthMonitor"), value: running ? tr("diagnosticsStateRunning") : tr("diagnosticsStateStopped")))
        } else {
            stateRows.append(DiagnosticsRow(key: tr("diagnosticsKeyHealthMonitor"), value: tr("diagnosticsNotStarted")))
        }
        if let rx = Self.uint64(monitor["monitorLastRxBytes"]), let tx = Self.uint64(monitor["monitorLastTxBytes"]) {
            stateRows.append(DiagnosticsRow(key: tr("diagnosticsKeyLastPollCounters"), value: "rx \(FormattingHelpers.prettyBytes(rx)), tx \(FormattingHelpers.prettyBytes(tx))"))
        }
        if let effective = Self.double(monitor["effectiveTrafficTimeout"]) {
            let base = Self.double(Self.dict(failover["settings"])?["trafficTimeout"]) ?? effective
            let value = effective > base + 0.5
                ? tr(format: "diagnosticsTimeoutRaised (%1$d from %2$d)", Int(effective), Int(base))
                : tr(format: "failoverGroupValueSeconds (%d)", Int(effective))
            stateRows.append(DiagnosticsRow(key: tr("diagnosticsKeyEffectiveTimeout"), value: value))
        }
        if let falseAlarms = Self.int(monitor["falseAlarmCount"]) {
            stateRows.append(DiagnosticsRow(key: tr("diagnosticsKeyFalseAlarms"), value: "\(falseAlarms)"))
        }
        switch Self.string(monitor["confirmationState"]) {
        case "suppressed":
            let held = Self.date(monitor["suppressedSince"]).map { FormattingHelpers.prettyTimeAgo(since: $0) } ?? "?"
            stateRows.append(DiagnosticsRow(key: tr("diagnosticsKeyConfirmation"), value: tr(format: "diagnosticsConfirmationHeld (%@)", held)))
        case "probing":
            let index = Self.int(monitor["confirmationProbeIndex"]) ?? -1
            let target = names.indices.contains(index) ? names[index] : tr("diagnosticsNextConfig")
            stateRows.append(DiagnosticsRow(key: tr("diagnosticsKeyConfirmation"), value: tr(format: "diagnosticsConfirmationProbing (%@)", target)))
        case "idle":
            stateRows.append(DiagnosticsRow(key: tr("diagnosticsKeyConfirmation"), value: tr("diagnosticsIdle")))
        default:
            break
        }
        if let pathSatisfied = Self.bool(monitor["pathSatisfied"]) {
            stateRows.append(DiagnosticsRow(key: tr("diagnosticsKeyPathUsable"), value: pathSatisfied ? tr("actionYes") : tr("diagnosticsNoEvaluationPaused")))
        }
        let cycles = Self.int(monitor["consecutiveCycles"]) ?? 0
        stateRows.append(DiagnosticsRow(key: tr("diagnosticsKeyFailoverCycles"), value: "\(cycles)"))
        if let maxCycles = Self.int(monitor["maxCyclesBeforeCooldown"]), let cooldown = Self.double(monitor["cooldownDuration"]) {
            stateRows.append(DiagnosticsRow(key: tr("diagnosticsKeyCooldown"), value: tr(format: "diagnosticsCooldownAfter (%1$d cycles, %2$d seconds)", maxCycles, Int(cooldown))))
        }
        if let lastSwitch = Self.date(monitor["lastSwitchTime"]) {
            stateRows.append(DiagnosticsRow(key: tr("diagnosticsKeyLastSwitch"), value: FormattingHelpers.prettyTimeAgo(since: lastSwitch)))
        } else {
            stateRows.append(DiagnosticsRow(key: tr("diagnosticsKeyLastSwitch"), value: tr("diagnosticsNeverThisSession")))
        }
        if let hold = Self.double(monitor["minimumHoldTime"]) {
            stateRows.append(DiagnosticsRow(key: tr("diagnosticsKeyMinimumHold"), value: tr(format: "failoverGroupValueSeconds (%d)", Int(hold))))
        }
        if let failbackTimer = Self.bool(monitor["failbackTimerActive"]) {
            stateRows.append(DiagnosticsRow(key: tr("diagnosticsKeyFailbackTimer"), value: failbackTimer ? tr("diagnosticsArmed") : tr("diagnosticsOff")))
        }
        let probing = Self.bool(monitor["isProbing"]) ?? false
        if probing {
            if let handle = Self.int(monitor["failbackProbeHandle"]) {
                stateRows.append(DiagnosticsRow(key: tr("failoverGroupFieldFailbackProbe"), value: tr(format: "diagnosticsBackgroundProbeHandle (%d)", handle)))
            } else if Self.bool(monitor["backgroundProbeActive"]) == true {
                stateRows.append(DiagnosticsRow(key: tr("failoverGroupFieldFailbackProbe"), value: tr("diagnosticsBackgroundProbeRunning")))
            } else {
                stateRows.append(DiagnosticsRow(key: tr("failoverGroupFieldFailbackProbe"), value: tr("diagnosticsLegacyProbeRunning")))
            }
        } else {
            stateRows.append(DiagnosticsRow(key: tr("failoverGroupFieldFailbackProbe"), value: tr("diagnosticsIdle")))
        }
        if let hotSpareIndex = Self.int(monitor["hotSpareConfigIndex"]) {
            let name = names.indices.contains(hotSpareIndex) ? names[hotSpareIndex] : tr(format: "diagnosticsUnnamedConfig (%d)", hotSpareIndex)
            var value = name
            if let handle = Self.int(monitor["hotSpareHandle"]) {
                value = tr(format: "diagnosticsNameWithHandle (%1$@ and %2$d)", value, handle)
            }
            if let age = Self.double(monitor["hotSpareHandshakeAge"]) {
                value = age < 180
                    ? tr(format: "diagnosticsSpareHandshake (%1$@ and %2$d)", value, Int(age))
                    : tr(format: "diagnosticsSpareStaleHandshake (%1$@ and %2$d)", value, Int(age))
            } else if Self.bool(monitor["hotSpareActive"]) == true {
                value = tr(format: "diagnosticsSpareWaiting (%@)", value)
            } else {
                value = tr(format: "diagnosticsSpareStarting (%@)", value)
            }
            stateRows.append(DiagnosticsRow(key: tr("failoverGroupFieldHotSpare"), value: value))
        }
        let probeHandles = Self.ints(diagnostics["probeHandles"])
        stateRows.append(DiagnosticsRow(key: tr("diagnosticsKeyBackgroundProbes"), value: probeHandles.isEmpty ? tr("diagnosticsNone") : probeHandles.map(String.init).joined(separator: ", ")))
        sections.append(DiagnosticsSection(title: tr("diagnosticsSectionFailover"), rows: stateRows))

        // Configs
        let configs = Self.dicts(failover["configs"])
        var configRows: [DiagnosticsRow] = []
        for (index, config) in configs.enumerated() {
            let name = Self.string(config["name"]) ?? (names.indices.contains(index) ? names[index] : tr(format: "diagnosticsUnnamedConfig (%d)", index))
            let role = index == 0 ? tr("failoverGroupRolePrimary") : tr(format: "failoverGroupRoleFallback (%d)", index)
            let status = failoverConfigStatus(index: index, activeIndex: activeIndex, monitor: monitor)
            var details = [status]
            let endpoints = Self.strings(config["endpoints"])
            if !endpoints.isEmpty {
                details.append(endpoints.joined(separator: ", "))
            }
            if let keepalive = Self.int(config["persistentKeepalive"]) {
                details.append(tr(format: "diagnosticsConfigKeepalive (%d)", keepalive))
            }
            configRows.append(DiagnosticsRow(key: "\(role): \(name)", value: details.joined(separator: " · ")))
        }
        sections.append(DiagnosticsSection(title: tr("diagnosticsSectionFailoverConfigs"), rows: configRows))

        // Settings
        if let settings = Self.dict(failover["settings"]) {
            var settingRows: [DiagnosticsRow] = []
            if let timeout = Self.double(settings["trafficTimeout"]) {
                settingRows.append(DiagnosticsRow(key: tr("failoverGroupFieldTrafficTimeout"), value: tr(format: "failoverGroupValueSeconds (%d)", Int(timeout))))
            }
            if let interval = Self.double(settings["healthCheckInterval"]) {
                settingRows.append(DiagnosticsRow(key: tr("failoverGroupFieldHealthCheckInterval"), value: tr(format: "failoverGroupValueSeconds (%d)", Int(interval))))
            }
            if let interval = Self.double(settings["failbackProbeInterval"]) {
                settingRows.append(DiagnosticsRow(key: tr("failoverGroupFieldFailbackProbeInterval"), value: tr(format: "failoverGroupValueSeconds (%d)", Int(interval))))
            }
            if let autoFailback = Self.bool(settings["autoFailback"]) {
                settingRows.append(DiagnosticsRow(key: tr("diagnosticsKeyAutoFailback"), value: autoFailback ? tr("actionYes") : tr("actionNo")))
            }
            if let background = Self.bool(settings["useBackgroundProbes"]) {
                settingRows.append(DiagnosticsRow(key: tr("diagnosticsKeyBackgroundProbes"), value: background ? tr("actionYes") : tr("diagnosticsNoLegacyProbe")))
            }
            if let hotSpare = Self.bool(settings["hotSpare"]) {
                settingRows.append(DiagnosticsRow(key: tr("failoverGroupFieldHotSpare"), value: hotSpare ? tr("actionYes") : tr("actionNo")))
            }
            if let override = Self.int(settings["persistentKeepaliveOverride"]) {
                settingRows.append(DiagnosticsRow(key: tr("diagnosticsKeyKeepaliveOverride"), value: override == 0 ? tr("diagnosticsKeepaliveDisabled") : tr(format: "diagnosticsKeepaliveAllPeers (%d)", override)))
            } else {
                settingRows.append(DiagnosticsRow(key: tr("diagnosticsKeyKeepaliveOverride"), value: tr("diagnosticsNone")))
            }
            if let confirm = Self.bool(settings["confirmBeforeFailover"]) {
                settingRows.append(DiagnosticsRow(key: tr("diagnosticsKeyConfirmBeforeFailover"), value: confirm ? tr("actionYes") : tr("actionNo")))
            }
            if let timeout = Self.double(settings["confirmationTimeout"]) {
                settingRows.append(DiagnosticsRow(key: tr("failoverGroupFieldConfirmationTimeout"), value: tr(format: "failoverGroupValueSeconds (%d)", Int(timeout))))
            }
            if let hold = Self.double(settings["linkDownHoldTime"]) {
                settingRows.append(DiagnosticsRow(key: tr("failoverGroupFieldLinkDownHold"), value: hold > 0 ? tr(format: "failoverGroupValueSeconds (%d)", Int(hold)) : tr("diagnosticsForever")))
            }
            if let adaptive = Self.bool(settings["adaptiveSensitivity"]) {
                settingRows.append(DiagnosticsRow(key: tr("diagnosticsKeyAdaptiveSensitivity"), value: adaptive ? tr("actionYes") : tr("actionNo")))
            }
            if let grace = Self.double(settings["pathChangeGrace"]) {
                settingRows.append(DiagnosticsRow(key: tr("failoverGroupFieldPathChangeGrace"), value: tr(format: "failoverGroupValueSeconds (%d)", Int(grace))))
            }
            sections.append(DiagnosticsSection(title: tr("diagnosticsSectionFailoverSettings"), rows: settingRows))
        }

        return sections
    }

    private func failoverConfigStatus(index: Int, activeIndex: Int, monitor: [String: Any]) -> String {
        if index == activeIndex {
            return monitor["txWithoutRxSince"] != nil ? tr("diagnosticsConfigActiveUnhealthy") : tr("diagnosticsConfigActive")
        }
        if let hotSpareIndex = Self.int(monitor["hotSpareConfigIndex"]), hotSpareIndex == index {
            if let age = Self.double(monitor["hotSpareHandshakeAge"]), age < 180 {
                return tr("diagnosticsConfigSpareStandby")
            }
            return Self.bool(monitor["hotSpareActive"]) == true ? tr("diagnosticsConfigSpareConnecting") : tr("diagnosticsConfigSpareStarting")
        }
        if index == 0, Self.bool(monitor["isProbing"]) == true {
            return tr("diagnosticsProbing")
        }
        return tr("diagnosticsIdle")
    }

    // MARK: Network path

    private func networkPathSection(_ diagnostics: [String: Any]) -> DiagnosticsSection {
        guard let path = Self.dict(diagnostics["networkPath"]) else {
            return DiagnosticsSection(title: tr("diagnosticsSectionNetworkPath"), rows: [])
        }
        var rows: [DiagnosticsRow] = []
        let status = Self.string(path["status"]) ?? "unknown"
        var statusText: String
        switch status {
        case "satisfied": statusText = tr("diagnosticsPathSatisfied")
        case "unsatisfied": statusText = tr("diagnosticsPathUnsatisfied")
        case "requiresConnection": statusText = tr("diagnosticsPathRequiresConnection")
        default: statusText = status
        }
        if let reason = Self.string(path["unsatisfiedReason"]) {
            statusText += " (\(reason))"
        }
        rows.append(DiagnosticsRow(key: tr("diagnosticsKeyStatus"), value: statusText))

        let interfaces = Self.dicts(path["interfaces"])
        if let primary = interfaces.first {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyPrimaryInterface"), value: Self.describePathInterface(primary)))
        }
        for interface in interfaces.dropFirst() {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyFallbackInterface"), value: Self.describePathInterface(interface)))
        }
        let gateways = Self.strings(path["gateways"])
        rows.append(DiagnosticsRow(key: tr("diagnosticsKeyGateways"), value: gateways.isEmpty ? tr("diagnosticsNoneReported") : gateways.joined(separator: ", ")))
        if let expensive = Self.bool(path["isExpensive"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyExpensive"), value: expensive ? tr("diagnosticsYesExpensive") : tr("actionNo")))
        }
        if let constrained = Self.bool(path["isConstrained"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyConstrained"), value: constrained ? tr("diagnosticsYesLowDataMode") : tr("actionNo")))
        }
        var families: [String] = []
        if Self.bool(path["supportsIPv4"]) == true { families.append("IPv4") }
        if Self.bool(path["supportsIPv6"]) == true { families.append("IPv6") }
        rows.append(DiagnosticsRow(key: tr("diagnosticsKeyAddressFamilies"), value: families.isEmpty ? tr("diagnosticsNone") : families.joined(separator: ", ")))
        return DiagnosticsSection(title: tr("diagnosticsSectionNetworkPath"), rows: rows)
    }

    private static func describePathInterface(_ interface: [String: Any]) -> String {
        let name = string(interface["name"]) ?? "?"
        let type: String
        switch string(interface["type"]) {
        case "wifi": type = tr("tunnelOnDemandWiFi")
        case "cellular": type = tr("tunnelOnDemandCellular")
        case "wiredEthernet": type = tr("diagnosticsInterfaceEthernet")
        case "loopback": type = tr("diagnosticsInterfaceLoopback")
        default: type = tr("diagnosticsInterfaceOther")
        }
        return "\(name) (\(type))"
    }

    // MARK: Local interfaces

    private func localInterfacesSection(_ diagnostics: [String: Any]) -> DiagnosticsSection {
        let entries = Self.dicts(diagnostics["interfaces"])
        let tunnelName = Self.string(diagnostics["interfaceName"])
        let pathOrder = Self.dicts(Self.dict(diagnostics["networkPath"])?["interfaces"]).compactMap { Self.string($0["name"]) }

        var byName: [String: [[String: Any]]] = [:]
        var order: [String] = []
        for entry in entries {
            guard let name = Self.string(entry["name"]) else { continue }
            guard Self.bool(entry["isLoopback"]) != true else { continue }
            guard Self.bool(entry["isUp"]) == true else { continue }
            if byName[name] == nil {
                order.append(name)
            }
            byName[name, default: []].append(entry)
        }

        func rank(_ name: String) -> Int {
            if name == tunnelName { return 0 }
            if let index = pathOrder.firstIndex(of: name) { return 1 + index }
            return 1000
        }
        order.sort { lhs, rhs in
            let lr = rank(lhs)
            let rr = rank(rhs)
            return lr == rr ? lhs < rhs : lr < rr
        }

        let rows = order.map { name -> DiagnosticsRow in
            let addresses = byName[name]?.compactMap { Self.describeInterfaceAddress($0) } ?? []
            var flags: [String] = []
            if let first = byName[name]?.first {
                if Self.bool(first["isRunning"]) != true { flags.append(tr("diagnosticsInterfaceNotRunning")) }
                if Self.bool(first["isPointToPoint"]) == true { flags.append("p2p") }
            }
            var value = addresses.joined(separator: ", ")
            if !flags.isEmpty {
                value += " (" + flags.joined(separator: ", ") + ")"
            }
            let key = name == tunnelName ? tr(format: "diagnosticsInterfaceIsTunnel (%@)", name) : name
            return DiagnosticsRow(key: key, value: value)
        }
        return DiagnosticsSection(title: tr("diagnosticsSectionLocalInterfaces"), rows: rows)
    }

    private static func describeInterfaceAddress(_ entry: [String: Any]) -> String? {
        guard let address = string(entry["address"]) else { return nil }
        var text = address
        if let prefix = int(entry["prefixLength"]) {
            text += "/\(prefix)"
        }
        if let destination = string(entry["destination"]) {
            text += " → \(destination)"
        }
        return text
    }

    // MARK: Session

    private func sessionSection(_ diagnostics: [String: Any]) -> DiagnosticsSection {
        guard let session = Self.dict(diagnostics["session"]) else {
            return DiagnosticsSection(title: tr("diagnosticsSectionSession"), rows: [])
        }
        var rows: [DiagnosticsRow] = []
        if let started = Self.date(session["startedAt"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyStarted"), value: FormattingHelpers.prettyDateTime(started)))
        }
        if let reason = Self.string(session["activationReason"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyActivatedBy"), value: reason == "onDemand" ? tr("diagnosticsActivatedByOnDemand") : (reason == "manual" ? tr("diagnosticsActivatedByApp") : reason)))
        }
        if let initial = Self.string(session["initialActiveConfigName"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyInitialConfig"), value: initial))
        }
        let rx = Self.uint64(session["rxBytes"]) ?? 0
        let tx = Self.uint64(session["txBytes"]) ?? 0
        rows.append(DiagnosticsRow(key: tr("diagnosticsKeyRecordedTraffic"), value: tr(format: "diagnosticsRecordedTraffic (%1$@ and %2$@)", FormattingHelpers.prettyBytes(rx), FormattingHelpers.prettyBytes(tx))))
        let events = Self.dicts(session["failoverEvents"])
        rows.append(DiagnosticsRow(key: tr("diagnosticsKeyFailoverEvents"), value: "\(events.count)"))
        for event in events {
            let time = Self.date(event["timestamp"]).map { FormattingHelpers.prettyTime($0) } ?? "?"
            rows.append(DiagnosticsRow(key: time, value: Self.describeFailoverEvent(event)))
        }
        return DiagnosticsSection(title: tr("diagnosticsSectionSession"), rows: rows)
    }

    private static func describeFailoverEvent(_ event: [String: Any]) -> String {
        let from = string(event["from"]) ?? "?"
        let to = string(event["to"]) ?? "?"
        switch string(event["kind"]) {
        case "switched":
            return tr(format: "diagnosticsEventSwitched (%1$@ to %2$@)", from, to)
        case "unhealthy":
            let seconds = double(event["txWithoutRxDuration"]).map { tr(format: "failoverGroupValueSeconds (%d)", Int($0)) } ?? "?"
            return tr(format: "diagnosticsEventUnhealthy (%1$@ for %2$@)", from, seconds)
        case "failedBack":
            return tr(format: "diagnosticsEventFailedBack (%@)", to)
        case "suppressed":
            let seconds = double(event["txWithoutRxDuration"]).map { tr(format: "failoverGroupValueSeconds (%d)", Int($0)) } ?? "?"
            return tr(format: "diagnosticsEventHeld (%1$@ for %2$@)", from, seconds)
        case "configReloaded":
            return tr("diagnosticsEventConfigReloaded")
        default:
            return string(event["kind"]) ?? tr("diagnosticsEventOther")
        }
    }

    // MARK: Process

    private func processSection(_ diagnostics: [String: Any]) -> DiagnosticsSection {
        guard let process = Self.dict(diagnostics["process"]) else {
            return DiagnosticsSection(title: tr("diagnosticsSectionExtensionProcess"), rows: [])
        }
        var rows: [DiagnosticsRow] = []
        if let version = Self.string(process["version"]) {
            let build = Self.string(process["build"]).map { " (\($0))" } ?? ""
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyVersion"), value: version + build))
        }
        if let bundle = Self.string(process["bundleIdentifier"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyBundle"), value: bundle))
        }
        if let pid = Self.int(process["pid"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyPID"), value: "\(pid)"))
        }
        if let uptime = Self.double(process["uptime"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyProcessUptime"), value: FormattingHelpers.prettyDuration(uptime)))
        }
        if let footprint = Self.uint64(process["memoryFootprint"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyMemoryFootprint"), value: FormattingHelpers.prettyBytes(footprint)))
        }
        if let os = Self.string(process["osVersion"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyOS"), value: os))
        }
        if let thermal = Self.string(process["thermalState"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyThermalState"), value: Self.thermalStateDescription(thermal)))
        }
        if let lowPower = Self.bool(process["isLowPowerModeEnabled"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyLowPowerMode"), value: lowPower ? tr("diagnosticsOn") : tr("diagnosticsOff")))
        }
        if let cores = Self.int(process["activeProcessorCount"]) {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyActiveCPUs"), value: "\(cores)"))
        }
        return DiagnosticsSection(title: tr("diagnosticsSectionExtensionProcess"), rows: rows)
    }

    private static func thermalStateDescription(_ state: String) -> String {
        switch state {
        case "nominal": return tr("diagnosticsThermalNominal")
        case "fair": return tr("diagnosticsThermalFair")
        case "serious": return tr("diagnosticsThermalSerious")
        case "critical": return tr("diagnosticsThermalCritical")
        default: return state.capitalized
        }
    }

    // MARK: Routing table

    private func routingTableSection(_ diagnostics: [String: Any]) -> DiagnosticsSection {
        guard let routes = diagnostics["routes"] as? [[String: Any]] else {
            return DiagnosticsSection(title: tr("diagnosticsSectionSystemRoutingTable"), rows: [DiagnosticsRow(key: tr("diagnosticsKeyRoutingTable"), value: tr("diagnosticsUnavailable"))])
        }
        let tunnelName = Self.string(diagnostics["interfaceName"])
        var rows: [DiagnosticsRow] = []
        var shown = 0
        var hidden = 0
        for route in routes {
            guard let destination = Self.string(route["destination"]) else { continue }
            // Multicast and link-local IPv6 entries exist per interface and add little.
            if destination.hasPrefix("ff") || destination.hasPrefix("224.0.0") || destination.hasPrefix("fe80:") {
                continue
            }
            if shown >= maxRoutingTableRows {
                hidden += 1
                continue
            }
            var parts: [String] = []
            let gateway = Self.string(route["gateway"]) ?? ""
            parts.append(gateway.isEmpty ? tr("diagnosticsRouteDirect") : tr(format: "diagnosticsRouteVia (%@)", gateway))
            if let flags = Self.string(route["flags"]), !flags.isEmpty {
                parts.append(flags)
            }
            if let interface = Self.string(route["interface"]), !interface.isEmpty {
                parts.append(interface == tunnelName ? "\(interface) ★" : interface)
            }
            if let mtu = Self.int(route["mtu"]) {
                parts.append("mtu \(mtu)")
            }
            rows.append(DiagnosticsRow(key: destination, value: parts.joined(separator: " · ")))
            shown += 1
        }
        if hidden > 0 {
            rows.append(DiagnosticsRow(key: "…", value: tr(format: "diagnosticsRoutesHidden (%d)", hidden)))
        }
        if rows.isEmpty {
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyRoutingTable"), value: tr("diagnosticsEmpty")))
        }
        return DiagnosticsSection(title: tr("diagnosticsSectionSystemRoutingTableTunnel"), rows: rows)
    }

    // MARK: Static configuration (tunnel not running)

    private func configuredSections() -> [DiagnosticsSection] {
        var sections: [DiagnosticsSection] = []
        guard let proto = tunnel.tunnelProvider.protocolConfiguration as? NETunnelProviderProtocol else { return sections }
        let providerConfig = proto.providerConfiguration ?? [:]

        switch tunnel.groupKind {
        case .some(.failover):
            let names = providerConfig[ProviderConfigurationKeys.failoverConfigNames] as? [String] ?? []
            var rows = names.enumerated().map { index, name in
                DiagnosticsRow(key: index == 0 ? tr("failoverGroupRolePrimary") : tr(format: "failoverGroupRoleFallback (%d)", index), value: name)
            }
            if let data = providerConfig[ProviderConfigurationKeys.failoverSettings] as? Data,
               let settings = try? JSONDecoder().decode(FailoverSettings.self, from: data) {
                rows.append(DiagnosticsRow(key: tr("failoverGroupFieldTrafficTimeout"), value: tr(format: "failoverGroupValueSeconds (%d)", Int(settings.trafficTimeout))))
                rows.append(DiagnosticsRow(key: tr("failoverGroupFieldHealthCheckInterval"), value: tr(format: "failoverGroupValueSeconds (%d)", Int(settings.healthCheckInterval))))
                rows.append(DiagnosticsRow(key: tr("failoverGroupFieldFailbackProbeInterval"), value: tr(format: "failoverGroupValueSeconds (%d)", Int(settings.failbackProbeInterval))))
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyAutoFailback"), value: settings.autoFailback ? tr("actionYes") : tr("actionNo")))
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyBackgroundProbes"), value: settings.useBackgroundProbes ? tr("actionYes") : tr("actionNo")))
                rows.append(DiagnosticsRow(key: tr("failoverGroupFieldHotSpare"), value: settings.hotSpare ? tr("actionYes") : tr("actionNo")))
            }
            sections.append(DiagnosticsSection(title: tr("diagnosticsSectionFailoverConfiguration"), rows: rows))
        case .some(.tunnelInTunnel):
            let rows = [
                DiagnosticsRow(key: tr("diagnosticsKeyOuterServerA"), value: providerConfig[ProviderConfigurationKeys.titOuterName] as? String ?? "—"),
                DiagnosticsRow(key: tr("diagnosticsKeyInnerServerB"), value: providerConfig[ProviderConfigurationKeys.titInnerName] as? String ?? "—")
            ]
            sections.append(DiagnosticsSection(title: tr("diagnosticsSectionTunnelChain"), rows: rows))
        case .none:
            break
        }

        guard let config = tunnel.tunnelConfiguration else { return sections }
        let interface = config.interface
        var interfaceRows: [DiagnosticsRow] = [
            DiagnosticsRow(key: tr("diagnosticsKeyPublicKey"), value: interface.privateKey.publicKey.base64Key)
        ]
        if !interface.addresses.isEmpty {
            interfaceRows.append(DiagnosticsRow(key: tr("diagnosticsKeyAddresses"), value: interface.addresses.map { $0.stringRepresentation }.joined(separator: ", ")))
        }
        interfaceRows.append(DiagnosticsRow(key: tr("diagnosticsKeyListenPort"), value: interface.listenPort.map { "\($0)" } ?? tr("diagnosticsEphemeral")))
        interfaceRows.append(DiagnosticsRow(key: tr("diagnosticsKeyMTU"), value: interface.mtu.map { "\($0)" } ?? tr("diagnosticsAutomatic")))
        if !interface.dns.isEmpty {
            interfaceRows.append(DiagnosticsRow(key: tr("diagnosticsKeyDNSServers"), value: interface.dns.map { $0.stringRepresentation }.joined(separator: ", ")))
        }
        if !interface.dnsSearch.isEmpty {
            interfaceRows.append(DiagnosticsRow(key: tr("diagnosticsKeyDNSSearch"), value: interface.dnsSearch.joined(separator: ", ")))
        }
        sections.append(DiagnosticsSection(title: tunnel.groupKind == .failover ? tr("diagnosticsSectionPrimaryInterfaceConfigured") : tr("diagnosticsSectionInterfaceConfigured"), rows: interfaceRows))

        for (index, peer) in config.peers.enumerated() {
            var rows: [DiagnosticsRow] = [DiagnosticsRow(key: tr("diagnosticsKeyPublicKey"), value: peer.publicKey.base64Key)]
            if let endpoint = peer.endpoint {
                rows.append(DiagnosticsRow(key: tr("diagnosticsKeyEndpoint"), value: endpoint.stringRepresentation))
            }
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyAllowedIPs"), value: peer.allowedIPs.map { $0.stringRepresentation }.joined(separator: ", ")))
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyPersistentKeepalive"), value: peer.persistentKeepAlive.map { tr(format: "diagnosticsKeepaliveEvery (%d)", Int($0)) } ?? tr("diagnosticsOff")))
            rows.append(DiagnosticsRow(key: tr("diagnosticsKeyPresharedKey"), value: peer.preSharedKey != nil ? tr("actionYes") : tr("actionNo")))
            let title = config.peers.count == 1 ? tr("diagnosticsSectionPeerConfigured") : tr(format: "diagnosticsSectionPeerNumberedConfigured (%d)", index + 1)
            sections.append(DiagnosticsSection(title: title, rows: rows))
        }
        return sections
    }

    // MARK: - Plain-text export

    /// A copy/paste friendly rendering of every section plus the redacted UAPI dumps.
    /// Always in English, whatever the app's language: it is meant to be sent to whoever is helping.
    func plainTextReport() -> String {
        return withEnglishText { englishReport() }
    }

    private func englishReport() -> String {
        var lines: [String] = []
        lines.append("WGnext Connection Details")
        lines.append("Generated: \(FormattingHelpers.prettyDateTime(Date()))")
        lines.append("")
        for section in sections() {
            lines.append("== \(section.title) ==")
            for row in section.rows {
                lines.append("\(row.key): \(row.value)")
            }
            lines.append("")
        }
        if let diagnostics = diagnostics {
            for (key, title) in [("uapi", "Raw UAPI (redacted)"), ("outerUapi", "Outer Raw UAPI (redacted)"), ("innerUapi", "Inner Raw UAPI (redacted)")] {
                if let dump = Self.string(diagnostics[key]) {
                    lines.append("== \(title) ==")
                    lines.append(dump.trimmingCharacters(in: .whitespacesAndNewlines))
                    lines.append("")
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - JSON helpers

    private static func dict(_ value: Any?) -> [String: Any]? {
        return value as? [String: Any]
    }

    private static func dicts(_ value: Any?) -> [[String: Any]] {
        return value as? [[String: Any]] ?? []
    }

    private static func string(_ value: Any?) -> String? {
        return value as? String
    }

    private static func strings(_ value: Any?) -> [String] {
        return value as? [String] ?? []
    }

    private static func ints(_ value: Any?) -> [Int] {
        return (value as? [Any])?.compactMap { int($0) } ?? []
    }

    private static func int(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        return value as? Int
    }

    private static func uint64(_ value: Any?) -> UInt64? {
        if let number = value as? NSNumber { return number.uint64Value }
        return value as? UInt64
    }

    private static func double(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        return value as? Double
    }

    private static func bool(_ value: Any?) -> Bool? {
        if let number = value as? NSNumber { return number.boolValue }
        return value as? Bool
    }

    private static func date(_ value: Any?) -> Date? {
        guard let seconds = double(value), seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}
