// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Combine
import SwiftUI

/// Settings: appearance (theme + live accent), failover defaults, notifications,
/// privacy (strict privacy, IP discovery, what is recorded), data/logs, and
/// version info.
struct SettingsView: View {
    @EnvironmentObject var router: AppRouter
    @EnvironmentObject var theme: AppTheme
    @ObservedObject var pro = ProEntitlement.shared

    @State private var notifyOnDisconnect = NotificationSettings.isDisconnectNotificationEnabled
    @State private var notifyOnFailover = NotificationSettings.isFailoverNotificationEnabled
    @State private var notifyOnCaptivePortal = NotificationSettings.isCaptivePortalNotificationEnabled
    @State private var ipDiscovery = IPDiscoverySettings.isPreferenceEnabled
    @State private var ipLookupHost = IPDiscoverySettings.discoveryURL.host ?? ""
    @State private var strictPrivacy = PrivacySettings.isStrict
    @State private var strictPrivacyManaged = PrivacySettings.isManaged
    @State private var recordSpeedTestContext = PrivacySettings.speedTestContextPreference
    @State private var backgroundProbeDefault = FailoverDefaults.useBackgroundProbes
    @State private var defaultSensitivity = FailoverDefaults.sensitivity
    @State private var recordSessionHistory = SessionHistoryStore.isRecordingPreferenceEnabled
    @State private var mapHomeAtLaunch = MapHomeSettings.isShownAtLaunch
    @State private var preSharedKeyReminder = PreSharedKeyRecords.reminder
    @State private var versionTaps = 0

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
                    securitySection
                    privacySection
                    mapHomeSection
                    dataAndLogsSection
                    aboutSection
                    if router.isDebugMenuRevealed && DebugMenu.isAvailable {
                        debugSection
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: PrivacySettings.didChangeNotification)) { _ in
            strictPrivacy = PrivacySettings.isStrict
            strictPrivacyManaged = PrivacySettings.isManaged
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
        section(tr("settingsViewSectionAppearance")) {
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
                    AccentSwatchPicker(selection: $theme.accent)
                    Text(tr("settingsViewAccentFooter"))
                        .font(.appSans(11))
                        .foregroundColor(Palette.mutedText)
                }
                .padding(15)
            }
        }
    }

    // MARK: - Failover defaults

    private var failoverDefaultsSection: some View {
        section(tr("settingsViewSectionFailoverDefaults")) {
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

    // MARK: - Security

    private var securitySection: some View {
        section(tr("settingsSectionSecurity")) {
            GroupedCard {
                Menu {
                    ForEach(PreSharedKeyReminder.allCases, id: \.self) { option in
                        Button(Self.displayName(of: option)) {
                            preSharedKeyReminder = option
                            PreSharedKeyRecords.reminder = option
                        }
                    }
                } label: {
                    settingsValueRow(title: tr("settingsPreSharedKeyReminder"), value: Self.displayName(of: preSharedKeyReminder))
                }
            }
            Text(tr("settingsPreSharedKeyReminderFooter"))
                .font(.appSans(12))
                .foregroundColor(Palette.mutedText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
                .padding(.top, 8)
        }
    }

    private static func displayName(of reminder: PreSharedKeyReminder) -> String {
        switch reminder {
        case .off: return tr("settingsPreSharedKeyReminderOff")
        case .days30: return tr("settingsPreSharedKeyReminder30")
        case .days90: return tr("settingsPreSharedKeyReminder90")
        case .days180: return tr("settingsPreSharedKeyReminder180")
        case .days365: return tr("settingsPreSharedKeyReminder365")
        }
    }

    // MARK: - Notifications

    private var notificationsSection: some View {
        section(tr("settingsSectionTitleNotifications")) {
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
        NotificationAuthorization.request { granted in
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

    // MARK: - Privacy

    private var privacySection: some View {
        section(tr("settingsSectionPrivacy")) {
            GroupedCard {
                ToggleRow(title: tr("privacyStrictTitle"),
                          subtitle: strictPrivacyManaged ? tr("privacyStrictManaged") : tr("privacyStrictDetail"),
                          isOn: Binding(
                            get: { strictPrivacy },
                            set: { strictPrivacy = $0; PrivacySettings.isStrictPreferenceEnabled = $0 }),
                          accent: theme.accent.color)
                    .disabled(strictPrivacyManaged)
            }
            footnote(strictPrivacy ? tr("privacyStrictOnFooter") : tr("privacyStrictOffFooter"))
                .padding(.bottom, 12)
            VStack(alignment: .leading, spacing: 0) {
                GroupedCard {
                    ToggleRow(title: tr("settingsViewDiscoverPublicIP"),
                              isOn: Binding(
                                get: { ipDiscovery && !strictPrivacy },
                                set: { ipDiscovery = $0; IPDiscoverySettings.isPreferenceEnabled = $0 }),
                              accent: theme.accent.color)
                    RowDivider()
                    DisclosureRow(title: tr("privacyIPLookupServer"), value: ipLookupHost) {
                        router.showIPLookupServer { ipLookupHost = IPDiscoverySettings.discoveryURL.host ?? "" }
                    }
                    RowDivider()
                    ToggleRow(title: tr("settingsSessionHistoryRecording"),
                              isOn: Binding(
                                get: { recordSessionHistory && !strictPrivacy },
                                set: { recordSessionHistory = $0; SessionHistoryStore.isRecordingPreferenceEnabled = $0 }),
                              accent: theme.accent.color)
                    RowDivider()
                    ToggleRow(title: tr("privacySpeedTestContextTitle"),
                              subtitle: tr("privacySpeedTestContextDetail"),
                              isOn: Binding(
                                get: { recordSpeedTestContext && !strictPrivacy },
                                set: { recordSpeedTestContext = $0; PrivacySettings.speedTestContextPreference = $0 }),
                              accent: theme.accent.color)
                }
                footnote(tr("privacyIPDiscoveryFooter"))
            }
            .disabled(strictPrivacy)
            .opacity(strictPrivacy ? 0.5 : 1)
        }
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.appSans(11))
            .foregroundColor(Palette.mutedText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            .padding(.top, 8)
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
        section(tr("settingsViewSectionDataAndLogs")) {
            GroupedCard {
                DisclosureRow(title: tr("settingsViewExportTunnels"), value: ".zip") { router.exportAllConfigurations() }
                RowDivider()
                DisclosureRow(title: tr("settingsViewViewLog")) { router.viewLog() }
                RowDivider()
                DisclosureRow(title: tr("settingsViewSessionHistory")) { router.showSessionHistory() }
            }
        }
    }

    // MARK: - About

    private var aboutSection: some View {
        section(tr("settingsSectionTitleAbout")) {
            GroupedCard {
                KeyValueRow(key: tr("settingsViewVersion"), value: appVersion, onCopy: countVersionTap)
                RowDivider()
                KeyValueRow(key: tr("settingsViewGoBackend"), value: WIREGUARD_GO_VERSION)
                RowDivider()
                DisclosureRow(title: tr("settingsViewSetupGuide")) { router.presentOnboarding() }
                RowDivider()
                DisclosureRow(title: tr("settingsAcknowledgementsButtonTitle")) { router.showAcknowledgements() }
            }
        }
    }

    // MARK: - Debug (test installs only)

    private var debugSection: some View {
        section("Debug") {
            GroupedCard {
                DisclosureRow(title: "Debug menu") { router.showDebugMenu() }
            }
        }
    }

    private func countVersionTap() {
        guard DebugMenu.isAvailable, !router.isDebugMenuRevealed else { return }
        versionTaps += 1
        if versionTaps >= DebugMenu.tapsToReveal {
            versionTaps = 0
            router.isDebugMenuRevealed = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }

    private var appVersion: String {
        var version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? tr("appVersionUnknown")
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
