// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import SwiftUI

// MARK: - Topic presentation

extension OnboardingTopic {
    var icon: String {
        switch self {
        case .appearance: return "paintpalette"
        case .notifications: return "bell.badge"
        case .failover: return "arrow.triangle.branch"
        case .mapHome: return "globe.americas.fill"
        case .privacy: return "hand.raised"
        }
    }

    var title: String {
        switch self {
        case .appearance: return tr("onboardingTopicAppearanceTitle")
        case .notifications: return tr("onboardingTopicNotificationsTitle")
        case .failover: return tr("onboardingTopicFailoverTitle")
        case .mapHome: return tr("onboardingTopicMapHomeTitle")
        case .privacy: return tr("onboardingTopicPrivacyTitle")
        }
    }

    /// One line for the topic chooser.
    var summary: String {
        switch self {
        case .appearance: return tr("onboardingTopicAppearanceSummary")
        case .notifications: return tr("onboardingTopicNotificationsSummary")
        case .failover: return tr("onboardingTopicFailoverSummary")
        case .mapHome: return tr("onboardingTopicMapHomeSummary")
        case .privacy: return tr("onboardingTopicPrivacyChoicesSummary")
        }
    }
}

// MARK: - Welcome

struct OnboardingWelcomePage: View {
    var accent: Color

    var body: some View {
        OnboardingPage(icon: "lock.shield.fill",
                       title: tr("onboardingWelcomeTitle"),
                       subtitle: tr("onboardingWelcomeSubtitle"),
                       accent: accent) {
            GroupedCard {
                FeatureRow(icon: "arrow.triangle.branch",
                           title: tr("onboardingFeatureFailoverTitle"),
                           detail: tr("onboardingFeatureFailoverDetail"),
                           accent: accent)
                RowDivider()
                FeatureRow(icon: "wifi",
                           title: tr("onboardingFeatureOnDemandTitle"),
                           detail: tr("onboardingFeatureOnDemandDetail"),
                           accent: accent)
                RowDivider()
                FeatureRow(icon: "globe.americas.fill",
                           title: tr("onboardingFeatureMapTitle"),
                           detail: tr("onboardingFeatureMapDetail"),
                           accent: accent)
                RowDivider()
                FeatureRow(icon: "speedometer",
                           title: tr("onboardingFeatureSpeedTestTitle"),
                           detail: tr("onboardingFeatureSpeedTestDetail"),
                           accent: accent)
            }
            OnboardingFootnote(text: tr("onboardingWelcomeFooter"))
        }
    }
}

private struct FeatureRow: View {
    let icon: String
    let title: String
    let detail: String
    var accent: Color

    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .foregroundColor(accent)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.appSans(15, .semibold))
                    .foregroundColor(Palette.primaryText)
                Text(detail)
                    .font(.appSans(13))
                    .foregroundColor(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Choose topics

struct OnboardingTopicsPage: View {
    let topics: [OnboardingTopic]
    let selection: Set<OnboardingTopic>
    var accent: Color
    let toggle: (OnboardingTopic) -> Void

    var body: some View {
        OnboardingPage(icon: "slider.horizontal.3",
                       title: tr("onboardingTopicsTitle"),
                       subtitle: tr("onboardingTopicsSubtitle"),
                       accent: accent) {
            VStack(spacing: 10) {
                ForEach(topics, id: \.self) { topic in
                    TopicRow(topic: topic, isSelected: selection.contains(topic), accent: accent) {
                        toggle(topic)
                    }
                }
            }
            OnboardingFootnote(text: tr(selection.isEmpty ? "onboardingTopicsFooterNone" : "onboardingTopicsFooter"))
        }
    }
}

private struct TopicRow: View {
    let topic: OnboardingTopic
    let isSelected: Bool
    var accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: topic.icon)
                    .font(.system(size: 18))
                    .foregroundColor(isSelected ? accent : Palette.secondaryText)
                    .frame(width: 42, height: 42)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(isSelected ? accent.opacity(0.14) : Palette.segmentTrack)
                    )
                VStack(alignment: .leading, spacing: 3) {
                    Text(topic.title)
                        .font(.appSans(16, .semibold))
                        .foregroundColor(Palette.primaryText)
                    Text(topic.summary)
                        .font(.appSans(12))
                        .foregroundColor(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundColor(isSelected ? accent : Palette.faintText)
            }
            .padding(14)
            .cardBackground(cornerRadius: 16)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(isSelected ? accent.opacity(0.45) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Appearance

struct OnboardingAppearancePage: View {
    @EnvironmentObject var theme: AppTheme

    var body: some View {
        let accent = theme.accent.color
        OnboardingPage(icon: OnboardingTopic.appearance.icon,
                       title: tr("onboardingAppearanceTitle"),
                       subtitle: tr("onboardingAppearanceSubtitle"),
                       accent: accent) {
            SectionHeader(title: tr("settingsViewTheme"))
            SegmentedPicker(options: AppAppearance.allCases,
                            title: { $0.displayName },
                            selection: $theme.appearance,
                            accent: accent)

            SectionHeader(title: tr("settingsViewAccentColor"))
                .padding(.top, 24)
            GroupedCard {
                AccentSwatchPicker(selection: $theme.accent)
                    .padding(15)
            }

            SectionHeader(title: tr("onboardingAppearancePreview"))
                .padding(.top, 24)
            GroupedCard {
                HStack(spacing: 12) {
                    PulseDot(color: accent)
                        .padding(.horizontal, 6)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("onboardingAppearancePreviewName"))
                            .font(.appSans(15, .semibold))
                            .foregroundColor(Palette.primaryText)
                        Text(tr("onboardingAppearancePreviewStatus"))
                            .font(.appMono(11))
                            .foregroundColor(accent)
                    }
                    Spacer(minLength: 12)
                    Toggle("", isOn: .constant(true))
                        .labelsHidden()
                        .tint(accent)
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 13)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - Notifications

struct OnboardingNotificationsPage: View {
    var accent: Color

    @State private var notifyOnDisconnect = NotificationSettings.isDisconnectNotificationEnabled
    @State private var notifyOnFailover = NotificationSettings.isFailoverNotificationEnabled
    @State private var notifyOnCaptivePortal = NotificationSettings.isCaptivePortalNotificationEnabled
    @State private var permissionDenied = false

    var body: some View {
        OnboardingPage(icon: OnboardingTopic.notifications.icon,
                       title: tr("onboardingNotificationsTitle"),
                       subtitle: tr("onboardingNotificationsSubtitle"),
                       accent: accent) {
            GroupedCard {
                ToggleRow(title: tr("settingsNotifyOnDisconnect"),
                          subtitle: tr("onboardingNotifyDisconnectDetail"),
                          isOn: alertBinding($notifyOnDisconnect) { NotificationSettings.isDisconnectNotificationEnabled = $0 },
                          accent: accent)
                RowDivider()
                ToggleRow(title: tr("settingsNotifyOnFailover"),
                          subtitle: tr("onboardingNotifyFailoverDetail"),
                          isOn: alertBinding($notifyOnFailover) { NotificationSettings.isFailoverNotificationEnabled = $0 },
                          accent: accent)
                RowDivider()
                ToggleRow(title: tr("settingsNotifyOnCaptivePortal"),
                          subtitle: tr("onboardingNotifyCaptivePortalDetail"),
                          isOn: alertBinding($notifyOnCaptivePortal) { NotificationSettings.isCaptivePortalNotificationEnabled = $0 },
                          accent: accent)
            }
            if permissionDenied {
                OnboardingPermissionNote(message: tr("settingsNotificationPermissionDeniedMessage"), accent: accent)
            } else {
                OnboardingFootnote(text: tr("onboardingNotificationsFooter"))
            }
        }
    }

    /// Turning an alert on needs notification permission first; if iOS says
    /// no, the switch springs back and the preference stays off.
    private func alertBinding(_ state: Binding<Bool>, store: @escaping (Bool) -> Void) -> Binding<Bool> {
        return Binding(
            get: { state.wrappedValue },
            set: { isOn in
                state.wrappedValue = isOn
                guard isOn else {
                    store(false)
                    return
                }
                NotificationAuthorization.request { granted in
                    if granted {
                        store(true)
                        permissionDenied = false
                    } else {
                        state.wrappedValue = false
                        permissionDenied = true
                    }
                }
            })
    }
}

// MARK: - Failover

struct OnboardingFailoverPage: View {
    var accent: Color

    @State private var sensitivity = FailoverDefaults.sensitivity
    @State private var backgroundProbes = FailoverDefaults.useBackgroundProbes

    var body: some View {
        OnboardingPage(icon: OnboardingTopic.failover.icon,
                       title: tr("onboardingFailoverTitle"),
                       subtitle: tr("onboardingFailoverSubtitle"),
                       accent: accent) {
            SectionHeader(title: tr("failoverViewSensitivity"))
            SensitivityPicker(selection: Binding(
                                get: { sensitivity },
                                set: { sensitivity = $0; FailoverDefaults.sensitivity = $0 }),
                              accent: accent)
            OnboardingFootnote(text: tr(format: "onboardingFailoverSensitivityDetail (%d)", Int(sensitivity.trafficTimeout)))

            GroupedCard {
                ToggleRow(title: tr("failoverViewToggleBackgroundProbes"),
                          subtitle: tr("failoverViewToggleBackgroundProbesSubtitle"),
                          isOn: Binding(
                            get: { backgroundProbes },
                            set: { backgroundProbes = $0; FailoverDefaults.useBackgroundProbes = $0 }),
                          accent: accent)
            }
            .padding(.top, 24)
            OnboardingFootnote(text: tr("onboardingFailoverFooter"))
        }
    }
}

// MARK: - Map

struct OnboardingMapHomePage: View {
    var accent: Color

    @State private var openAtLaunch = MapHomeSettings.isShownAtLaunch
    @State private var useDeviceLocation = EndpointLocationStore.userLocationMode == .deviceLocation
    @State private var locationDenied = false
    /// Strict privacy keeps the map on the time zone estimate.
    private let isStrict = PrivacySettings.isStrict

    var body: some View {
        OnboardingPage(icon: OnboardingTopic.mapHome.icon,
                       title: tr("onboardingMapHomeTitle"),
                       subtitle: tr("onboardingMapHomeSubtitle"),
                       accent: accent) {
            GroupedCard {
                ToggleRow(title: tr("settingsMapHomeAtLaunch"),
                          subtitle: tr("onboardingMapHomeAtLaunchDetail"),
                          isOn: Binding(
                            get: { openAtLaunch },
                            set: { openAtLaunch = $0; MapHomeSettings.isShownAtLaunch = $0 }),
                          accent: accent)
                RowDivider()
                ToggleRow(title: tr("mapHomeUseCurrentLocation"),
                          subtitle: tr("onboardingMapHomeLocationDetail"),
                          isOn: Binding(
                            get: { useDeviceLocation && !isStrict },
                            set: { setUseDeviceLocation($0) }),
                          accent: accent)
                    .disabled(isStrict)
                    .opacity(isStrict ? 0.5 : 1)
            }
            if isStrict {
                OnboardingFootnote(text: tr("onboardingMapHomeStrictNote"))
            } else if locationDenied {
                OnboardingPermissionNote(message: tr("mapHomeLocationDeniedMessage"), accent: accent)
            } else {
                OnboardingFootnote(text: tr("onboardingMapHomeFooter"))
            }
        }
    }

    private func setUseDeviceLocation(_ isOn: Bool) {
        useDeviceLocation = isOn
        guard isOn else {
            restoreNonDeviceMode()
            return
        }
        EndpointLocationStore.userLocationMode = .deviceLocation
        // Asks for "when in use" permission the first time, and switches the
        // mode back if the answer is no.
        UserLocationProvider.refreshDeviceLocationIfNeeded {
            let isActive = EndpointLocationStore.userLocationMode == .deviceLocation
            useDeviceLocation = isActive
            locationDenied = !isActive
            if !isActive {
                restoreNonDeviceMode()
            }
        }
    }

    /// Back to a place the user picked earlier if there is one, otherwise the
    /// time zone estimate.
    private func restoreNonDeviceMode() {
        EndpointLocationStore.userLocationMode = EndpointLocationStore.userLocationOverride == nil ? .timeZone : .manual
    }
}

// MARK: - Privacy

struct OnboardingPrivacyPage: View {
    var accent: Color

    @State private var strictPrivacy = PrivacySettings.isStrict
    @State private var recordSessionHistory = SessionHistoryStore.isRecordingPreferenceEnabled
    @State private var discoverPublicIP = IPDiscoverySettings.isPreferenceEnabled
    @State private var recordSpeedTestContext = PrivacySettings.speedTestContextPreference
    private let isManaged = PrivacySettings.isManaged

    var body: some View {
        OnboardingPage(icon: OnboardingTopic.privacy.icon,
                       title: tr("onboardingPrivacyTitle"),
                       subtitle: tr("onboardingPrivacyChoicesSubtitle"),
                       accent: accent) {
            GroupedCard {
                ToggleRow(title: tr("privacyStrictTitle"),
                          subtitle: isManaged ? tr("privacyStrictManaged") : tr("privacyStrictDetail"),
                          isOn: Binding(
                            get: { strictPrivacy },
                            set: { strictPrivacy = $0; PrivacySettings.isStrictPreferenceEnabled = $0 }),
                          accent: accent)
                    .disabled(isManaged)
            }
            .padding(.bottom, 12)
            GroupedCard {
                ToggleRow(title: tr("settingsSessionHistoryRecording"),
                          subtitle: tr("onboardingPrivacyHistoryDetail"),
                          isOn: Binding(
                            get: { recordSessionHistory && !strictPrivacy },
                            set: { recordSessionHistory = $0; SessionHistoryStore.isRecordingPreferenceEnabled = $0 }),
                          accent: accent)
                RowDivider()
                ToggleRow(title: tr("settingsViewDiscoverPublicIP"),
                          subtitle: tr("onboardingPrivacyPublicIPDetail"),
                          isOn: Binding(
                            get: { discoverPublicIP && !strictPrivacy },
                            set: { discoverPublicIP = $0; IPDiscoverySettings.isPreferenceEnabled = $0 }),
                          accent: accent)
                RowDivider()
                ToggleRow(title: tr("privacySpeedTestContextTitle"),
                          subtitle: tr("privacySpeedTestContextDetail"),
                          isOn: Binding(
                            get: { recordSpeedTestContext && !strictPrivacy },
                            set: { recordSpeedTestContext = $0; PrivacySettings.speedTestContextPreference = $0 }),
                          accent: accent)
            }
            .disabled(strictPrivacy)
            .opacity(strictPrivacy ? 0.5 : 1)
            OnboardingFootnote(text: strictPrivacy ? tr("privacyStrictOnFooter") : tr("onboardingPrivacyFooter"))
        }
    }
}

// MARK: - Add a tunnel

struct OnboardingAddTunnelPage: View {
    var accent: Color
    let choose: (OnboardingAddTunnelRoute) -> Void

    var body: some View {
        OnboardingPage(icon: "plus",
                       title: tr("onboardingAddTunnelTitle"),
                       subtitle: tr("onboardingAddTunnelSubtitle"),
                       accent: accent) {
            VStack(spacing: 12) {
                AddTunnelOptionRow(icon: "qrcode.viewfinder", title: tr("addTunnelOptionScanTitle"),
                                   subtitle: tr("addTunnelOptionScanSubtitle")) { choose(.scanQRCode) }
                AddTunnelOptionRow(icon: "doc.text", title: tr("addTunnelOptionImportTitle"),
                                   subtitle: ".conf · .zip", mono: true) { choose(.importFile) }
                AddTunnelOptionRow(icon: "square.and.pencil", title: tr("addTunnelScratchTitle"),
                                   subtitle: tr("addTunnelScratchSubtitle")) { choose(.createFromScratch) }
                AddTunnelOptionRow(icon: "doc.on.clipboard", title: tr("addTunnelPasteButtonTitle"),
                                   subtitle: tr("onboardingAddTunnelPasteDetail")) { choose(.pasteFromClipboard) }
            }
        }
    }
}
