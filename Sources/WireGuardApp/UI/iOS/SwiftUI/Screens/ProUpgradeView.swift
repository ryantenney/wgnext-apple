// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import SwiftUI
import UIKit

/// What the upgrade sheet's buttons do. A class so the SwiftUI view can reach
/// the hosting controller that is created after it.
final class ProUpgradeActions {
    weak var host: UIViewController?
    /// Run after the sheet closes on "Continue", when it was shown because the
    /// user tried to use a Pro feature.
    var onContinue: (() -> Void)?

    var hasContinuation: Bool { onContinue != nil }

    func purchase() {
        ProEntitlement.shared.purchase(from: host)
    }

    func redeemCode() {
        guard let scene = host?.view.window?.windowScene else { return }
        ProEntitlement.shared.redeemOfferCode(in: scene)
    }

    func close() {
        host?.dismiss(animated: true)
    }

    func finish() {
        let next = onContinue
        host?.dismiss(animated: true) { next?() }
    }
}

/// The WGnext Pro sheet: what the purchase unlocks, the price, and restore.
/// Only reachable in builds compiled with `STORE_GATING`.
struct ProUpgradeView: View {
    let highlighted: ProFeature?
    let accent: Color
    let actions: ProUpgradeActions
    @ObservedObject var pro = ProEntitlement.shared

    init(highlighted: ProFeature?, accent: Color, actions: ProUpgradeActions) {
        self.highlighted = highlighted
        self.accent = accent
        self.actions = actions
    }

    var body: some View {
        ZStack(alignment: .top) {
            Palette.screenBackground.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    VStack(spacing: 12) {
                        ForEach(ProFeature.allCases, id: \.self) { feature in
                            featureCard(feature)
                        }
                    }
                    .padding(.bottom, 22)
                    statusBlock
                    Text(tr("proFootnoteExisting"))
                        .font(.appSans(12))
                        .foregroundColor(Palette.mutedText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 18)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
        }
        .onAppear {
            pro.clearNotice()
            pro.loadProduct()
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Text(tr("proTitle"))
                    .font(.appSans(26, .bold))
                    .foregroundColor(Palette.primaryText)
                Spacer(minLength: 12)
                Button {
                    actions.close()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Palette.secondaryText)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Palette.segmentTrack))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("proDoneButton"))
            }
            .padding(.top, 28)
            Text(tr("proUpgradeSubtitle"))
                .font(.appSans(14))
                .foregroundColor(Palette.secondaryText)
                .padding(.top, 4)
                .padding(.bottom, 22)
        }
    }

    // MARK: - Features

    private func featureCard(_ feature: ProFeature) -> some View {
        let isHighlighted = feature == highlighted
        return HStack(alignment: .top, spacing: 15) {
            Image(systemName: feature.symbolName)
                .font(.system(size: 19))
                .foregroundColor(isHighlighted ? .white : Palette.secondaryText)
                .frame(width: 46, height: 46)
                .background(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(isHighlighted ? accent : Palette.segmentTrack)
                )
            VStack(alignment: .leading, spacing: 3) {
                Text(feature.title)
                    .font(.appSans(16, .semibold))
                    .foregroundColor(Palette.primaryText)
                Text(feature.detail)
                    .font(.appSans(12))
                    .foregroundColor(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(17)
        .cardBackground(cornerRadius: 18)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(isHighlighted ? accent.opacity(0.55) : Color.clear, lineWidth: 1.5)
        )
    }

    // MARK: - Status and purchase

    @ViewBuilder private var statusBlock: some View {
        switch pro.access {
        case .unlocked(.purchased):
            statusNote(symbol: "checkmark.seal.fill", color: Palette.healthy, text: tr("proStatusPurchased"))
            closingButton
        case .unlocked(.testBuild):
            statusNote(symbol: "hammer.fill", color: Palette.warning, text: tr("proStatusTestBuild"))
            // The purchase stays available so it can be tested (and reviewed)
            // in builds that do not need it.
            purchaseControls
        case .unlocked(.ungatedBuild):
            statusNote(symbol: "lock.open.fill", color: Palette.healthy, text: tr("proStatusUngated"))
            closingButton
        case .locked:
            purchaseControls
        }
    }

    private func statusNote(symbol: String, color: Color, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 15))
                .foregroundColor(color)
            Text(text)
                .font(.appSans(14))
                .foregroundColor(Palette.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.bottom, 16)
    }

    /// "Continue" into the feature the user was after, or plain "Done".
    private var closingButton: some View {
        primaryButton(title: tr(actions.hasContinuation ? "proContinueButton" : "proDoneButton"), showsProgress: false) {
            if actions.hasContinuation {
                actions.finish()
            } else {
                actions.close()
            }
        }
    }

    @ViewBuilder private var purchaseControls: some View {
        if pro.purchaseState == .pending {
            statusNote(symbol: "hourglass", color: Palette.warning, text: tr("proStatusPending"))
        }
        if case .notice(let message) = pro.purchaseState {
            statusNote(symbol: "exclamationmark.circle", color: Palette.danger, text: message)
        }

        switch pro.productState {
        case .loaded(let displayPrice):
            primaryButton(title: tr(format: "proPurchaseButton (%@)", displayPrice),
                          showsProgress: pro.purchaseState == .inProgress) {
                actions.purchase()
            }
        case .unavailable:
            statusNote(symbol: "wifi.slash", color: Palette.secondaryText, text: tr("proProductUnavailable"))
            primaryButton(title: tr("proRetryButton"), showsProgress: false) {
                pro.loadProduct()
            }
        case .notLoaded, .loading:
            primaryButton(title: "", showsProgress: true) {}
        }

        secondaryButton(title: tr("proRestoreButton")) {
            pro.restore()
        }
        .padding(.top, 6)

        // Comped unlocks are handed out as offer codes.
        if ProEntitlement.canRedeemOfferCode {
            secondaryButton(title: tr("proRedeemCodeButton")) {
                actions.redeemCode()
            }
        }
    }

    private func secondaryButton(title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.appSans(14, .medium))
                .foregroundColor(accent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        }
        .buttonStyle(.plain)
        .disabled(pro.purchaseState == .inProgress)
    }

    private func primaryButton(title: String, showsProgress: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Text(title)
                    .font(.appSans(16, .semibold))
                    .foregroundColor(.white)
                    .opacity(showsProgress ? 0 : 1)
                if showsProgress {
                    ProgressView()
                        .tint(.white)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(accent))
        }
        .buttonStyle(.plain)
        .disabled(showsProgress)
    }
}

/// Hosts `ProUpgradeView` as a sheet over any UIKit screen.
final class ProUpgradeViewController: UIHostingController<ProUpgradeView> {
    init(highlighting feature: ProFeature?, accent: UIColor, onContinue: (() -> Void)?) {
        // The root view keeps `actions` alive.
        let actions = ProUpgradeActions()
        actions.onContinue = onContinue
        super.init(rootView: ProUpgradeView(highlighted: feature, accent: Color(uiColor: accent), actions: actions))
        actions.host = self
        modalPresentationStyle = .formSheet
        sheetPresentationController?.prefersGrabberVisible = true
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Show the sheet. `feature` is drawn highlighted; `onContinue` runs if the
    /// user unlocks Pro and taps Continue.
    static func present(from presenter: UIViewController, highlighting feature: ProFeature? = nil, onContinue: (() -> Void)? = nil) {
        let controller = ProUpgradeViewController(highlighting: feature, accent: presenter.view.tintColor, onContinue: onContinue)
        presenter.present(controller, animated: true)
    }
}
