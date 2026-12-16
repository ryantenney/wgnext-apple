// SPDX-License-Identifier: MIT AND GPL-3.0-or-later
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.
// Portions Copyright © 2026 Ryan Tenney.

import UIKit

class MainViewController: UISplitViewController {

    var tunnelsManager: TunnelsManager?
    /// Work waiting for the tunnels manager (cold-launch file opens, quick
    /// actions, restoration). Several can queue up at launch.
    private var pendingTunnelsManagerActions: [(TunnelsManager) -> Void] = []
    var homeHost: TunnelsHomeHostingController?

    init() {
        let detailNC = UINavigationController(rootViewController: EmptyDetailViewController())

        let masterVC = TunnelsHomeHostingController()
        let masterNC = UINavigationController(rootViewController: masterVC)

        homeHost = masterVC

        // Column-style split view: UIKit moves the detail stack between the
        // collapsed (single column) and expanded layouts itself, which matters
        // on devices that change width class while a detail is showing
        // (iPhone Duo folding/unfolding, Plus/Max iPhones rotating).
        super.init(style: .doubleColumn)

        setViewController(masterNC, for: .primary)
        setViewController(detailNC, for: .secondary)

        restorationIdentifier = "MainVC"
        masterNC.restorationIdentifier = "MasterNC"
        detailNC.restorationIdentifier = "DetailNC"
    }

    /// Name of the tunnel or group whose detail is on screen, if any. When
    /// collapsed, a detail the user has navigated back from doesn't count.
    var displayedDetailTunnelName: String? {
        guard hasDetailContent,
              let detailNC = viewController(for: .secondary) as? UINavigationController,
              let detailHost = detailNC.viewControllers.first as? ThemedHostingController else { return nil }
        if isCollapsed, let primaryNC = viewController(for: .primary) as? UINavigationController,
           primaryNC.topViewController === homeHost {
            return nil
        }
        return detailHost.tunnelName
    }

    /// True when the detail column holds a real screen rather than the empty placeholder.
    var hasDetailContent: Bool {
        guard let detailNC = viewController(for: .secondary) as? UINavigationController,
              let root = detailNC.viewControllers.first else { return false }
        return !(root is EmptyDetailViewController)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        delegate = self

        // When expanded, always show both columns side by side, even in portrait, like the Settings app
        preferredDisplayMode = .oneBesideSecondary
        preferredSplitBehavior = .tile
        displayModeButtonVisibility = .never

        // Create the tunnels manager, and when it's ready, hand it to the SwiftUI host.
        TunnelsManager.create { [weak self] result in
            guard let self = self else { return }

            switch result {
            case .failure(let error):
                ErrorPresenter.showErrorAlert(error: error, from: self)
            case .success(let tunnelsManager):
                self.tunnelsManager = tunnelsManager
                self.homeHost?.install(manager: tunnelsManager)

                tunnelsManager.activationDelegate = self

                let pending = self.pendingTunnelsManagerActions
                self.pendingTunnelsManagerActions = []
                pending.forEach { $0(tunnelsManager) }

                self.presentLaunchScreen(tunnelsManager: tunnelsManager, hasPendingLaunchAction: !pending.isEmpty)
            }
        }
    }

    /// What goes on top of the tunnels list at launch: first-run onboarding
    /// for a new user, otherwise Map Home if the user asked for it.
    private func presentLaunchScreen(tunnelsManager: TunnelsManager, hasPendingLaunchAction: Bool) {
        let hasTunnels = tunnelsManager.numberOfTunnels() > 0 || tunnelsManager.numberOfFailoverGroups() > 0
        if OnboardingSettings.isForcedAtLaunch {
            homeHost?.presentOnboardingAtLaunch(includesAddTunnel: true)
            return
        }
        switch OnboardingFlow.launchDecision(isCompleted: OnboardingSettings.isCompleted,
                                             hasTunnels: hasTunnels,
                                             hasPendingLaunchAction: hasPendingLaunchAction) {
        case .present:
            homeHost?.presentOnboardingAtLaunch(includesAddTunnel: true)
            return
        case .markCompleted:
            OnboardingSettings.isCompleted = true
        case .skip:
            break
        }
        if MapHomeSettings.isShownAtLaunch {
            homeHost?.presentMapHomeAtLaunch()
        }
    }

    func allTunnelNames() -> [String]? {
        guard let tunnelsManager = self.tunnelsManager else { return nil }
        return tunnelsManager.mapTunnels { $0.name }
    }
}

extension MainViewController: TunnelsManagerActivationDelegate {
    func tunnelActivationAttemptFailed(tunnel: TunnelContainer, error: TunnelsManagerActivationAttemptError) {
        ErrorPresenter.showErrorAlert(error: error, from: self)
    }

    func tunnelActivationAttemptSucceeded(tunnel: TunnelContainer) {
        // Nothing to do
    }

    func tunnelActivationFailed(tunnel: TunnelContainer, error: TunnelsManagerActivationError) {
        ErrorPresenter.showErrorAlert(error: error, from: self)
    }

    func tunnelActivationSucceeded(tunnel: TunnelContainer) {
        // Nothing to do
    }
}

extension MainViewController {
    func refreshTunnelConnectionStatuses() {
        if let tunnelsManager = tunnelsManager {
            tunnelsManager.refreshStatuses()
        }
    }

    func showTunnelDetailForTunnel(named tunnelName: String, animated: Bool, shouldToggleStatus: Bool) {
        let showTunnelDetailBlock: (TunnelsManager) -> Void = { [weak self] _ in
            guard let self = self else { return }
            self.homeHost?.showTunnelDetail(named: tunnelName, shouldToggle: shouldToggleStatus)
        }
        if let tunnelsManager = tunnelsManager {
            showTunnelDetailBlock(tunnelsManager)
        } else {
            pendingTunnelsManagerActions.append(showTunnelDetailBlock)
        }
    }

    /// Present the captive-portal sign-in sheet (WKWebView flow). Invoked when the
    /// user taps the extension's "Wi-Fi requires sign-in" notification.
    func presentCaptivePortalSignIn() {
        let presentBlock: (TunnelsManager) -> Void = { [weak self] tunnelsManager in
            guard let self = self else { return }
            // Already showing the sheet (e.g. repeat notification tap) — don't stack another.
            var topVC: UIViewController = self
            while let presented = topVC.presentedViewController {
                if let navVC = presented as? UINavigationController,
                   navVC.viewControllers.first is CaptivePortalSignInViewController {
                    return
                }
                topVC = presented
            }
            let signInVC = CaptivePortalSignInViewController(tunnelsManager: tunnelsManager)
            let signInNC = UINavigationController(rootViewController: signInVC)
            signInNC.modalPresentationStyle = .pageSheet
            topVC.present(signInNC, animated: true)
        }
        if let tunnelsManager = tunnelsManager {
            presentBlock(tunnelsManager)
        } else {
            pendingTunnelsManagerActions.append(presentBlock)
        }
    }

    func importFromDisposableFile(url: URL) {
        let importFromFileBlock: (TunnelsManager) -> Void = { [weak self] tunnelsManager in
            TunnelImporter.importFromFile(urls: [url], into: tunnelsManager, sourceVC: self, errorPresenterType: ErrorPresenter.self) {
                _ = FileManager.deleteFile(at: url)
            }
        }
        if let tunnelsManager = tunnelsManager {
            importFromFileBlock(tunnelsManager)
        } else {
            pendingTunnelsManagerActions.append(importFromFileBlock)
        }
    }
}

extension MainViewController: UISplitViewControllerDelegate {
    func splitViewController(_ svc: UISplitViewController,
                             topColumnForCollapsingToProposedTopColumn proposedTopColumn: UISplitViewController.Column) -> UISplitViewController.Column {
        // Collapsing with nothing in the detail column: show the list, not the blank placeholder.
        return hasDetailContent ? .secondary : .primary
    }

    func splitViewController(_ svc: UISplitViewController,
                             displayModeForExpandingToProposedDisplayMode proposedDisplayMode: UISplitViewController.DisplayMode) -> UISplitViewController.DisplayMode {
        return .oneBesideSecondary
    }
}

/// Placeholder shown in the detail column when nothing is selected.
final class EmptyDetailViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
    }
}
