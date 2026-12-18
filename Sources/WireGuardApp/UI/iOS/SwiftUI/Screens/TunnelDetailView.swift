// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import SwiftUI

/// Tunnel detail: status hero, the interface and peer tables (with live
/// handshake and data transfer), on-demand and warm spare, connection details,
/// and export/delete actions.
struct TunnelDetailView: View {
    @ObservedObject var node: TunnelNode
    @EnvironmentObject var store: TunnelStore
    @EnvironmentObject var router: AppRouter
    @EnvironmentObject var theme: AppTheme
    @ObservedObject var pro = ProEntitlement.shared

    @State private var showDeleteConfirmation = false
    @State private var discoveredIP: String?
    /// Re-read on appear: the setting can change in another tab while this
    /// screen stays on the navigation stack.
    @State private var preSharedKeyReminder = PreSharedKeyRecords.reminder

    private var configuration: TunnelConfiguration? {
        node.runtimeConfiguration ?? node.container.tunnelConfiguration
    }

    /// Rebuilt on every body evaluation so it tracks on-demand changes made
    /// elsewhere (the editor, or the Settings app).
    private var onDemandViewModel: ActivateOnDemandViewModel {
        ActivateOnDemandViewModel(tunnel: node.container)
    }

    var body: some View {
        ZStack {
            Palette.screenBackground.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    statusHero
                    preSharedKeyCheckBanner
                    discoveredIPSection
                    if let configuration = configuration {
                        interfaceSection(configuration.interface)
                        ForEach(Array(configuration.peers.enumerated()), id: \.offset) { index, peer in
                            peerSection(peer, number: index, total: configuration.peers.count)
                        }
                    }
                    onDemandSection
                    diagnosticsSection
                    actionButtons
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }
        }
        .onAppear {
            store.startPolling(node)
            discoveredIP = IPDiscoverySettings.discoveredIP
            recordUndatedPreSharedKeys()
            preSharedKeyReminder = PreSharedKeyRecords.reminder
        }
        .onDisappear { store.stopPolling(node) }
        .onReceive(node.$runtimeConfiguration) { _ in
            discoveredIP = IPDiscoverySettings.discoveredIP
        }
        .alert(tr(format: "tunnelDetailDeleteTitle (%@)", node.name), isPresented: $showDeleteConfirmation) {
            Button(tr("actionCancel"), role: .cancel) {}
            Button(tr("actionDelete"), role: .destructive) { router.delete(node) }
        } message: {
            Text(tr("tunnelDetailDeleteMessage"))
        }
    }

    // MARK: - Hero

    private var statusHero: some View {
        let accent = theme.accent.color
        return HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 6) {
                Text(node.name)
                    .font(.appSans(24, .bold))
                    .foregroundColor(Palette.primaryText)
                HStack(spacing: 6) {
                    SolidDot(color: node.isActive ? accent : Palette.idle, size: 7)
                    Text(statusText)
                        .font(.appMono(11))
                        .foregroundColor(node.isActive ? accent : Palette.mutedText)
                }
            }
            Spacer()
            Toggle("", isOn: Binding(
                get: { node.switchIsOn },
                set: { store.setActive($0, node: node) }))
                .labelsHidden()
                .tint(accent)
        }
        .padding(18)
        .background(accent.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(accent.opacity(0.24), lineWidth: 1)
        )
        .padding(.top, 8)
        .padding(.bottom, 18)
    }

    private var statusText: String {
        switch node.status {
        case .active:
            if let since = node.connectedSince {
                return tr(format: "statusConnectedFor (%@)", WGFormat.duration(Date().timeIntervalSince(since)))
            }
            return tr("statusConnected")
        case .activating, .reasserting, .restarting, .waiting: return tr("statusConnecting")
        case .deactivating: return tr("statusDisconnecting")
        case .inactive: return tr("statusInactive")
        }
    }

    // MARK: - Interface

    private func interfaceSection(_ interface: InterfaceConfiguration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: tr("tunnelDetailSectionInterface"))
            GroupedCard {
                let rows = interfaceRows(interface)
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { RowDivider() }
                    KeyValueRow(key: row.key, value: row.value,
                                copyAccent: row.copyable ? theme.accent.color : nil,
                                onCopy: row.copyable ? { router.copyToPasteboard(row.copyValue) } : nil)
                }
            }
        }
        .padding(.bottom, 18)
    }

    private struct Row {
        let key: String
        let value: String
        var copyable = false
        var copyValue = ""
    }

    private func interfaceRows(_ interface: InterfaceConfiguration) -> [Row] {
        var rows = [Row]()
        let publicKey = interface.privateKey.publicKey.base64Key
        rows.append(Row(key: tr("tunnelDetailKeyPublicKey"), value: WGFormat.abbreviatedKey(publicKey), copyable: true, copyValue: publicKey))
        if !interface.addresses.isEmpty {
            rows.append(Row(key: tr("tunnelDetailKeyAddresses"), value: interface.addresses.map { $0.stringRepresentation }.joined(separator: ", ")))
        }
        let dns = interface.dns.map { $0.stringRepresentation } + interface.dnsSearch
        if !dns.isEmpty {
            rows.append(Row(key: tr("tunnelDetailKeyDNS"), value: dns.joined(separator: ", ")))
        }
        if let mtu = interface.mtu {
            rows.append(Row(key: tr("tunnelDetailKeyMTU"), value: String(mtu)))
        }
        if let listenPort = interface.listenPort {
            rows.append(Row(key: tr("tunnelDetailKeyListenPort"), value: String(listenPort)))
        }
        if !interface.excludedIPs.isEmpty {
            rows.append(Row(key: tr("tunnelInterfaceExcludedIPs"),
                            value: interface.excludedIPs.map { $0.stringRepresentation }.joined(separator: ", ")))
        }
        if interface.excludeLocalNetwork {
            rows.append(Row(key: tr("tunnelInterfaceExcludeLocalNetwork"),
                            value: tr("tunnelInterfaceExcludeLocalNetworkEnabled")))
        }
        return rows
    }

    // MARK: - Discovered public IP

    @ViewBuilder private var discoveredIPSection: some View {
        if let discoveredIP = discoveredIP, node.isActive {
            GroupedCard {
                KeyValueRow(key: tr("tunnelDiscoveredIP"), value: discoveredIP)
            }
            .padding(.bottom, 18)
        }
    }

    // MARK: - Peer

    private func peerSection(_ peer: PeerConfiguration, number: Int, total: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                SectionHeader(title: total > 1 ? tr(format: "tunnelDetailSectionPeerNumbered (%d)", number + 1) : tr("tunnelDetailSectionPeer"))
                Spacer()
                if let handshake = peer.lastHandshakeTime {
                    Text(tr(format: "tunnelDetailHandshakeAgo (%@)", WGFormat.handshakeAgo(handshake)))
                        .font(.appMono(11))
                        .foregroundColor(Palette.healthy)
                        .padding(.bottom, 9)
                }
            }
            GroupedCard {
                let rows = peerRows(peer)
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { RowDivider() }
                    if row.isDataTransfer {
                        dataTransferRow(peer)
                    } else if row.isPreSharedKey {
                        preSharedKeyRow(peer)
                    } else {
                        KeyValueRow(key: row.key, value: row.value,
                                    copyAccent: row.copyable ? theme.accent.color : nil,
                                    onCopy: row.copyable ? { router.copyToPasteboard(row.copyValue) } : nil)
                    }
                }
            }
        }
        .padding(.bottom, 18)
    }

    private struct PeerRow {
        let key: String
        var value = ""
        var copyable = false
        var copyValue = ""
        var isDataTransfer = false
        var isPreSharedKey = false
    }

    private func peerRows(_ peer: PeerConfiguration) -> [PeerRow] {
        var rows = [PeerRow]()
        let publicKey = peer.publicKey.base64Key
        rows.append(PeerRow(key: tr("tunnelDetailKeyPublicKey"), value: WGFormat.abbreviatedKey(publicKey), copyable: true, copyValue: publicKey))
        // Always shown: "Not set" is where the app suggests adding a key.
        rows.append(PeerRow(key: tr("tunnelPeerPreSharedKey"), isPreSharedKey: true))
        if let endpoint = peer.endpoint?.stringRepresentation {
            rows.append(PeerRow(key: tr("tunnelDetailKeyEndpoint"), value: endpoint))
        }
        if !peer.allowedIPs.isEmpty {
            rows.append(PeerRow(key: tr("tunnelDetailKeyAllowedIPs"), value: peer.allowedIPs.map { $0.stringRepresentation }.joined(separator: ", ")))
        }
        if let keepAlive = peer.persistentKeepAlive {
            rows.append(PeerRow(key: tr("tunnelPeerPersistentKeepalive"),
                                value: tr(format: "tunnelPeerPersistentKeepaliveValue (%@)", String(keepAlive))))
        }
        if peer.rxBytes != nil || peer.txBytes != nil {
            rows.append(PeerRow(key: tr("tunnelDetailKeyDataTransfer"), isDataTransfer: true))
        }
        return rows
    }

    // MARK: - Checking a new preshared key

    @ViewBuilder private var preSharedKeyCheckBanner: some View {
        if let check = node.preSharedKeyCheck {
            GroupedCard {
                switch check.verdict {
                case .waiting, .unknown:
                    HStack(spacing: 10) {
                        ProgressView()
                        bannerText(tr("preSharedKeyCheckWaiting"))
                    }
                    .padding(15)
                case .accepted:
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(Palette.healthy)
                        bannerText(tr("preSharedKeyCheckAccepted"))
                    }
                    .padding(15)
                case .rejected:
                    VStack(alignment: .leading, spacing: 10) {
                        Text(tr("preSharedKeyCheckRejectedTitle"))
                            .font(.appSans(15, .semibold))
                            .foregroundColor(Palette.warning)
                        bannerText(check.previousKey == nil ? tr("preSharedKeyCheckRejectedMessageFirstKey") : tr("preSharedKeyCheckRejectedMessage"))
                        HStack(spacing: 18) {
                            Button(check.previousKey == nil ? tr("preSharedKeyCheckRemove") : tr("preSharedKeyCheckRestore")) {
                                router.restorePreviousPreSharedKey(for: node)
                            }
                            Button(tr("preSharedKeyCheckKeep")) {
                                node.endPreSharedKeyCheck()
                            }
                        }
                        .font(.appSans(14, .medium))
                        .foregroundColor(theme.accent.color)
                        .buttonStyle(.plain)
                    }
                    .padding(15)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 18)
        }
    }

    private func bannerText(_ text: String) -> some View {
        Text(text)
            .font(.appSans(13))
            .foregroundColor(Palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Pre-shared key

    /// The saved configuration's copy of `peer`. The runtime configuration,
    /// read back from the running tunnel, has no key dates, and lags behind a
    /// key saved while the tunnel is up.
    private func savedPeer(matching peer: PeerConfiguration) -> PeerConfiguration? {
        return node.container.tunnelConfiguration?.peers.first { $0.publicKey == peer.publicKey }
    }

    /// The key's row. It opens the add or replace sheet; "Add" suggests a key
    /// where there is none, and "Replace" marks one older than the reminder
    /// interval in Settings, unless the user said someone else runs the server.
    @ViewBuilder private func preSharedKeyRow(_ peer: PeerConfiguration) -> some View {
        let saved = savedPeer(matching: peer)
        let hasKey = (saved ?? peer).preSharedKey != nil
        let status = hasKey ? preSharedKeyStatus(saved) : tr("tunnelPeerPreSharedKeyNotSet")
        if let devicePublicKey = node.container.tunnelConfiguration?.interface.privateKey.publicKey {
            let isSuggestionHidden = PreSharedKeyRecords.isSuggestionHidden(interface: devicePublicKey, peer: peer.publicKey)
            let isDue = !isSuggestionHidden && isReplacementDue(saved, devicePublicKey: devicePublicKey)
            Button {
                router.presentAddPreSharedKey(for: node, peer: peer.publicKey)
            } label: {
                HStack(spacing: 12) {
                    Text(tr("tunnelPeerPreSharedKey"))
                        .font(.appSans(14))
                        .foregroundColor(Palette.secondaryText)
                    Spacer(minLength: 12)
                    Text(status)
                        .font(.appMono(12))
                        .foregroundColor(isDue ? Palette.warning : (hasKey ? Palette.primaryText : Palette.mutedText))
                    if isDue {
                        Text(tr("tunnelPeerPreSharedKeyReplace"))
                            .font(.appMono(11))
                            .foregroundColor(theme.accent.color)
                    } else if !hasKey && !isSuggestionHidden {
                        Text(tr("tunnelPeerPreSharedKeyAdd"))
                            .font(.appMono(11))
                            .foregroundColor(theme.accent.color)
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Palette.faintText)
                    }
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            KeyValueRow(key: tr("tunnelPeerPreSharedKey"), value: status, valueColor: hasKey ? Palette.primaryText : Palette.mutedText)
        }
    }

    /// Whether the saved key is older than the reminder interval. A key with no
    /// date counts from the day the app first showed it.
    private func isReplacementDue(_ saved: PeerConfiguration?, devicePublicKey: PublicKey) -> Bool {
        guard let saved = saved, saved.preSharedKey != nil else { return false }
        let day = saved.preSharedKeyCreated ?? PreSharedKeyRecords.firstSeen(interface: devicePublicKey, peer: saved.publicKey)
        return preSharedKeyReminder.isDue(setOn: day)
    }

    private func preSharedKeyStatus(_ saved: PeerConfiguration?) -> String {
        guard let created = saved?.preSharedKeyCreated else { return tr("tunnelPeerPresharedKeyEnabled") }
        return tr(format: "tunnelPeerPreSharedKeySetOn (%@)", PreSharedKeyDate.displayString(for: created))
    }

    /// Notes when the app first showed each key with no date, for the
    /// rotation reminder to count from.
    private func recordUndatedPreSharedKeys() {
        guard let saved = node.container.tunnelConfiguration else { return }
        let devicePublicKey = saved.interface.privateKey.publicKey
        for peer in saved.peers where peer.preSharedKey != nil && peer.preSharedKeyCreated == nil {
            PreSharedKeyRecords.firstSeen(interface: devicePublicKey, peer: peer.publicKey)
        }
    }

    private func dataTransferRow(_ peer: PeerConfiguration) -> some View {
        HStack(spacing: 12) {
            Text(tr("tunnelDetailKeyDataTransfer"))
                .font(.appSans(14))
                .foregroundColor(Palette.secondaryText)
            Spacer(minLength: 12)
            HStack(spacing: 6) {
                Text("↓\(WGFormat.compactBytes(peer.rxBytes ?? 0))")
                    .foregroundColor(Palette.healthy)
                Text("↑\(WGFormat.compactBytes(peer.txBytes ?? 0))")
                    .foregroundColor(theme.accent.color)
            }
            .font(.appMono(12))
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 12)
    }

    // MARK: - On-Demand and warm spare

    private var onDemandSection: some View {
        let model = onDemandViewModel
        return VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: tr("tunnelSectionTitleOnDemand"))
            GroupedCard {
                OnDemandSummaryRows(model: model)
                RowDivider()
                DisclosureRow(title: tr("warmSpareTitle"), value: warmSpareSummary) {
                    router.showWarmSpare(for: node)
                }
            }
        }
        .padding(.bottom, 18)
    }

    /// Mirrors the warm spare row's subtitle: unavailable unless the tunnel is
    /// on-demand for any interface ("Wi-Fi or cellular", any SSID).
    private var warmSpareSummary: String {
        guard node.container.onDemandOption.supportsWarmSpare else {
            return tr("warmSpareSummaryRequiresAlwaysOn")
        }
        let isEnabled = store.manager.warmSpareSettings(for: node.container)?.enabled == true
        if !isEnabled && !pro.isUnlocked {
            // Store builds: turning warm spare on needs the Pro unlock.
            return tr("proBadge")
        }
        return isEnabled ? tr("warmSpareSummaryOn") : tr("warmSpareSummaryOff")
    }

    // MARK: - Connection details

    private var diagnosticsSection: some View {
        GroupedCard {
            DisclosureRow(title: tr("groupDetailConnectionDetailsTitle")) {
                router.showConnectionDetails(for: node)
            }
        }
        .padding(.bottom, 18)
    }

    // MARK: - Actions

    private var actionButtons: some View {
        HStack(spacing: 10) {
            Button {
                router.exportConfig(for: node)
            } label: {
                Text(tr("tunnelDetailExportConfigButtonTitle"))
                    .font(.appSans(14, .medium))
                    .foregroundColor(Palette.primaryText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Palette.cardSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.cardBorder, lineWidth: 1))
            }
            .buttonStyle(.plain)

            Button {
                showDeleteConfirmation = true
            } label: {
                Text(tr("actionDelete"))
                    .font(.appSans(14, .medium))
                    .foregroundColor(Palette.danger)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Palette.danger.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.danger.opacity(0.25), lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 6)
    }
}
