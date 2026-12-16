// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import SwiftUI
import UserNotifications

/// Settings: appearance (theme + live accent), failover defaults, notifications,
/// IP discovery, data/logs, and version info.
struct SettingsView: View {
    @EnvironmentObject var router: AppRouter
    @EnvironmentObject var theme: AppTheme
    @ObservedObject var pro = ProEntitlement.shared

    @State private var notifyOnDisconnect = NotificationSettings.isDisconnectNotificationEnabled
    @State private var notifyOnFailover = NotificationSettings.isFailoverNotificationEnabled
    @State private var notifyOnCaptivePortal = NotificationSettings.isCaptivePortalNotificationEnabled
    @State private var ipDiscovery = IPDiscoverySettings.isEnabled
    @State private var backgroundProbeDefault = FailoverDefaults.useBackgroundProbes
    @State private var defaultSensitivity = FailoverDefaults.sensitivity
    @State private var recordSessionHistory = SessionHistoryStore.isRecordingEnabled
    @State private var mapHomeAtLaunch = MapHomeSettings.isShownAtLaunch

    var body: some View {
        ZStack {
            Palette.screenBackground.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if ProEntitlement.isGatingCompiled {
                        proSection
                    }
                    appearanceSection
                    failoverDefaultsSection
                    notificationsSection
                    mapHomeSection
                    dataAndLogsSection
                    aboutSection
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
        }
    }

    // MARK: - WGnext Pro (store builds only)

    private var proSection: some View {
        section(tr("proTitle")) {
            GroupedCard {
                DisclosureRow(title: tr("proSettingsRowTitle"), value: proStatus) { router.showProUpgrade() }
            }
        }
    }

    private var proStatus: String {
        switch pro.access {
        case .unlocked(.testBuild): return tr("proSettingsStatusTestBuild")
        case .unlocked: return tr("proSettingsStatusUnlocked")
        case .locked: return tr("proSettingsStatusLocked")
        }
    }

    // MARK: - Appearance

    private var appearanceSection: some View {
        section("Appearance") {
            GroupedCard {
                Menu {
                    ForEach(AppAppearance.allCases) { option in
                        Button(option.displayName) { theme.appearance = option }
                    }
                } label: {
                    settingsValueRow(title: tr("settingsViewTheme"), value: theme.appearance.displayName)
                }
                RowDivider()
                VStack(alignment: .leading, spacing: 13) {
                    HStack {
                        Text(tr("settingsViewAccentColor"))
                            .font(.appSans(15))
                            .foregroundColor(Palette.primaryText)
                        Spacer()
                        Text(tr("settingsViewLivePreview"))
                            .font(.appMono(11))
                            .foregroundColor(theme.accent.color)
                    }
                    HStack(spacing: 16) {
                        ForEach(AppAccent.allCases) { accent in
                            accentSwatch(accent)
                        }
                        Spacer()
                    }
                    Text(tr("settingsViewAccentFooter"))
                        .font(.appSans(11))
                        .foregroundColor(Palette.mutedText)
                }
                .padding(15)
            }
        }
    }

    private func accentSwatch(_ accent: AppAccent) -> some View {
        let isSelected = accent == theme.accent
        return Circle()
            .fill(accent.color)
            .frame(width: 40, height: 40)
            .padding(4)
            .overlay(
                Circle().strokeBorder(isSelected ? accent.color : Color.clear, lineWidth: 2)
            )
            .contentShape(Circle())
            .onTapGesture { theme.accent = accent }
    }

    // MARK: - Failover defaults

    private var failoverDefaultsSection: some View {
        section("Failover Defaults") {
            GroupedCard {
                ToggleRow(title: tr("failoverViewToggleBackgroundProbes"),
                          isOn: Binding(
                            get: { backgroundProbeDefault },
                            set: { backgroundProbeDefault = $0; FailoverDefaults.useBackgroundProbes = $0 }),
                          accent: theme.accent.color)
                RowDivider()
                Menu {
                    ForEach(FailoverSensitivity.allCases) { option in
                        Button(option.displayName) {
                            defaultSensitivity = option
                            FailoverDefaults.sensitivity = option
                        }
                    }
                } label: {
                    settingsValueRow(title: tr("settingsViewDefaultSensitivity"), value: defaultSensitivity.displayName)
                }
            }
        }
    }

    // MARK: - Notifications

    private var notificationsSection: some View {
        section("Notifications") {
            GroupedCard {
                ToggleRow(title: tr("settingsViewNotifyOnDisconnect"),
                          isOn: Binding(
                            get: { notifyOnDisconnect },
                            set: { handleNotificationToggle($0, kind: .disconnect) }),
                          accent: theme.accent.color)
                RowDivider()
                ToggleRow(title: tr("settingsViewNotifyOnFailover"),
                          isOn: Binding(
                            get: { notifyOnFailover },
                            set: { handleNotificationToggle($0, kind: .failover) }),
                          accent: theme.accent.color)
                RowDivider()
                ToggleRow(title: tr("settingsNotifyOnCaptivePortal"),
                          isOn: Binding(
                            get: { notifyOnCaptivePortal },
                            set: { handleNotificationToggle($0, kind: .captivePortal) }),
                          accent: theme.accent.color)
                RowDivider()
                ToggleRow(title: tr("settingsViewDiscoverPublicIP"),
                          isOn: Binding(
                            get: { ipDiscovery },
                            set: { ipDiscovery = $0; IPDiscoverySettings.isEnabled = $0 }),
                          accent: theme.accent.color)
            }
        }
    }

    private enum NotificationKind {
        case disconnect
        case failover
        case captivePortal
    }

    /// Enabling a notification needs authorization first; if the user denies it
    /// the toggle springs back and the preference stays off.
    private func handleNotificationToggle(_ isOn: Bool, kind: NotificationKind) {
        setToggleState(isOn, kind: kind)
        guard isOn else {
            setPreference(false, kind: kind)
            return
        }
        requestNotificationPermission { granted in
            if granted {
                setPreference(true, kind: kind)
            } else {
                setToggleState(false, kind: kind)
            }
        }
    }

    private func setToggleState(_ isOn: Bool, kind: NotificationKind) {
        switch kind {
        case .disconnect: notifyOnDisconnect = isOn
        case .failover: notifyOnFailover = isOn
        case .captivePortal: notifyOnCaptivePortal = isOn
        }
    }

    private func setPreference(_ isOn: Bool, kind: NotificationKind) {
        switch kind {
        case .disconnect: NotificationSettings.isDisconnectNotificationEnabled = isOn
        case .failover: NotificationSettings.isFailoverNotificationEnabled = isOn
        case .captivePortal: NotificationSettings.isCaptivePortalNotificationEnabled = isOn
        }
    }

    private func requestNotificationPermission(completion: @escaping (Bool) -> Void) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            DispatchQueue.main.async {
                switch settings.authorizationStatus {
                case .authorized, .provisional:
                    completion(true)
                case .notDetermined:
                    center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                        DispatchQueue.main.async { completion(granted) }
                    }
                default:
                    completion(false)
                }
            }
        }
    }

    // MARK: - Map Home

    private var mapHomeSection: some View {
        section(tr("settingsSectionMapHome")) {
            GroupedCard {
                ToggleRow(title: tr("settingsMapHomeAtLaunch"),
                          isOn: Binding(
                            get: { mapHomeAtLaunch },
                            set: { mapHomeAtLaunch = $0; MapHomeSettings.isShownAtLaunch = $0 }),
                          accent: theme.accent.color)
            }
        }
    }

    // MARK: - Data & logs

    private var dataAndLogsSection: some View {
        section("Data & Logs") {
            GroupedCard {
                DisclosureRow(title: tr("settingsViewExportTunnels"), value: ".zip") { router.exportAllConfigurations() }
                RowDivider()
                DisclosureRow(title: tr("settingsViewViewLog")) { router.viewLog() }
                RowDivider()
                DisclosureRow(title: tr("settingsViewSessionHistory")) { router.showSessionHistory() }
                RowDivider()
                ToggleRow(title: tr("settingsSessionHistoryRecording"),
                          isOn: Binding(
                            get: { recordSessionHistory },
                            set: { recordSessionHistory = $0; SessionHistoryStore.isRecordingEnabled = $0 }),
                          accent: theme.accent.color)
            }
        }
    }

    // MARK: - About

    private var aboutSection: some View {
        section("About") {
            GroupedCard {
                KeyValueRow(key: tr("settingsViewVersion"), value: appVersion)
                RowDivider()
                KeyValueRow(key: tr("settingsViewGoBackend"), value: WIREGUARD_GO_VERSION)
            }
        }
    }

    private var appVersion: String {
        var version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown"
        if let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
            version += " (\(build))"
        }
        version += " \(BUILD_COMMIT_HASH)"
        return version
    }

    // MARK: - Helpers

    private func settingsValueRow(title: String, value: String) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.appSans(15))
                .foregroundColor(Palette.primaryText)
            Spacer(minLength: 12)
            Text(value)
                .font(.appSans(14))
                .foregroundColor(Palette.secondaryText)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Palette.faintText)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }

    private func section<V: View>(_ title: String, @ViewBuilder content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: title)
            content()
        }
        .padding(.bottom, 18)
    }
}
