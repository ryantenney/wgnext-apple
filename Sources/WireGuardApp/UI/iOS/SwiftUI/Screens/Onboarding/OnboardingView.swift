// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import SwiftUI
import UIKit

/// A way of adding a tunnel offered on the last onboarding page.
enum OnboardingAddTunnelRoute {
    case scanQRCode
    case importFile
    case createFromScratch
    case pasteFromClipboard
}

/// How the onboarding flow ended.
enum OnboardingOutcome {
    /// Finished or skipped.
    case finished
    /// Finished by choosing a way to add the first tunnel.
    case addTunnel(OnboardingAddTunnelRoute)
}

/// First-run setup. The user picks which topics to set up and the flow shows
/// one page per pick (see `OnboardingFlow`), ending with adding a tunnel.
/// Every page writes straight to the same stores as Settings, so skipping
/// part-way keeps what was already chosen.
struct OnboardingView: View {
    @EnvironmentObject var theme: AppTheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var flow: OnboardingFlow
    private let onFinish: (OnboardingOutcome) -> Void

    init(flow: OnboardingFlow, onFinish: @escaping (OnboardingOutcome) -> Void) {
        _flow = State(initialValue: flow)
        self.onFinish = onFinish
    }

    var body: some View {
        ZStack {
            Palette.screenBackground.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                ZStack {
                    page
                        .id(flow.current)
                        .transition(.opacity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                bottomBar
            }
            .frame(maxWidth: 560)
        }
        .tint(theme.accent.color)
    }

    // MARK: - Pages

    @ViewBuilder private var page: some View {
        let accent = theme.accent.color
        switch flow.current {
        case .welcome:
            OnboardingWelcomePage(accent: accent)
        case .chooseTopics:
            OnboardingTopicsPage(topics: flow.configuration.topics,
                                 selection: flow.selectedTopics,
                                 accent: accent) { topic in
                update { $0.toggle(topic) }
            }
        case .topic(.appearance):
            OnboardingAppearancePage()
        case .topic(.notifications):
            OnboardingNotificationsPage(accent: accent)
        case .topic(.failover):
            OnboardingFailoverPage(accent: accent)
        case .topic(.mapHome):
            OnboardingMapHomePage(accent: accent)
        case .topic(.privacy):
            OnboardingPrivacyPage(accent: accent)
        case .addTunnel:
            OnboardingAddTunnelPage(accent: accent) { route in
                onFinish(.addTunnel(route))
            }
        }
    }

    // MARK: - Chrome

    private var topBar: some View {
        HStack(spacing: 6) {
            Button {
                update { _ = $0.goBack() }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(Palette.secondaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("onboardingBack"))
            .opacity(flow.isFirstStep ? 0 : 1)
            .disabled(flow.isFirstStep)
            .accessibilityHidden(flow.isFirstStep)

            progressBar

            Button {
                onFinish(.finished)
            } label: {
                Text(tr("onboardingSkip"))
                    .font(.appSans(15, .medium))
                    .foregroundColor(Palette.secondaryText)
                    .padding(.horizontal, 10)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(flow.isLastStep ? 0 : 1)
            .disabled(flow.isLastStep)
            .accessibilityHidden(flow.isLastStep)
        }
        .padding(.horizontal, 8)
        .padding(.top, 6)
    }

    private var progressBar: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.segmentTrack)
                Capsule()
                    .fill(theme.accent.color)
                    .frame(width: max(proxy.size.height, proxy.size.width * CGFloat(flow.progress)))
            }
        }
        .frame(height: 5)
        .accessibilityElement()
        .accessibilityLabel(tr(format: "onboardingProgress (%1$d of %2$d)", flow.currentIndex + 1, flow.steps.count))
    }

    private var bottomBar: some View {
        Group {
            if flow.current == .addTunnel {
                Button {
                    onFinish(.finished)
                } label: {
                    Text(tr("onboardingAddTunnelLater"))
                        .font(.appSans(15, .medium))
                        .foregroundColor(theme.accent.color)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .contentShape(Rectangle())
                }
            } else {
                Button {
                    continueTapped()
                } label: {
                    Text(primaryButtonTitle)
                        .font(.appSans(16, .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(theme.accent.color))
                        .contentShape(Rectangle())
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 14)
    }

    private var primaryButtonTitle: String {
        if flow.isFirstStep {
            return tr("onboardingGetStarted")
        }
        return flow.isLastStep ? tr("onboardingDone") : tr("onboardingContinue")
    }

    // MARK: - Navigation

    private func continueTapped() {
        if flow.isLastStep {
            onFinish(.finished)
        } else {
            update { _ = $0.advance() }
        }
    }

    /// Applies a change to the flow, cross-fading when it changes the page and
    /// remembering the topic selection for a later replay.
    private func update(_ change: (inout OnboardingFlow) -> Void) {
        var updated = flow
        change(&updated)
        let pageChanged = updated.current != flow.current
        if updated.selectedTopics != flow.selectedTopics {
            OnboardingSettings.selectedTopics = updated.selectedTopics
        }
        if pageChanged && !reduceMotion {
            withAnimation(.easeInOut(duration: 0.22)) { flow = updated }
        } else {
            flow = updated
        }
        if pageChanged {
            // Send VoiceOver to the top of the new page.
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
    }
}

// MARK: - Page scaffold

/// Shared layout of an onboarding page: icon badge, title, subtitle, then the
/// page's own controls, all in a scroll view so small screens still reach
/// everything.
struct OnboardingPage<Content: View>: View {
    let icon: String
    let title: String
    let subtitle: String
    var accent: Color
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: icon)
                    .font(.system(size: 26, weight: .medium))
                    .foregroundColor(accent)
                    .frame(width: 58, height: 58)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(accent.opacity(0.14)))
                    .accessibilityHidden(true)
                    .padding(.top, 18)
                Text(title)
                    .font(.appSans(28, .bold))
                    .foregroundColor(Palette.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 18)
                Text(subtitle)
                    .font(.appSans(15))
                    .foregroundColor(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                VStack(alignment: .leading, spacing: 0) {
                    content
                }
                .padding(.top, 24)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
    }
}

/// Small print under a page's controls.
struct OnboardingFootnote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.appSans(12))
            .foregroundColor(Palette.mutedText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
            .padding(.top, 12)
    }
}

/// Shown when the user turned something on but iOS has the permission it
/// needs switched off: says so and links to the app's page in Settings.
struct OnboardingPermissionNote: View {
    let message: String
    var accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message)
                .font(.appSans(13))
                .foregroundColor(Palette.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                Text(tr("mapHomeOpenSettings"))
                    .font(.appSans(13, .semibold))
                    .foregroundColor(accent)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.warning.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.warning.opacity(0.35), lineWidth: 1))
        .padding(.top, 14)
    }
}
