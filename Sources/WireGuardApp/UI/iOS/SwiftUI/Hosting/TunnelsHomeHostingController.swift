// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import UIKit
import SwiftUI
import Combine

/// SwiftUI root shown until the tunnels manager finishes loading.
private struct RootView: View {
    @EnvironmentObject var router: AppRouter
    @EnvironmentObject var theme: AppTheme

    var body: some View {
        ZStack {
            Palette.screenBackground.ignoresSafeArea()
            if let store = router.store {
                TunnelsHomeView()
                    .environmentObject(store)
            } else {
                ProgressView()
            }
        }
        .tint(theme.accent.color)
    }
}

/// The master-column root: hosts the SwiftUI Home, owns the theme/router/store,
/// and exposes the shim methods `MainViewController`/`SceneDelegate` call.
final class TunnelsHomeHostingController: UIHostingController<AnyView> {
    let theme: AppTheme
    let router: AppRouter
    private var cancellables = Set<AnyCancellable>()
    /// Set when open-at-launch fires before this controller is in a window.
    private var pendingMapHomeAtLaunch = false
    /// Set when first-run onboarding is due before this controller is in a
    /// window; the value is whether to include the "add a tunnel" page.
    private var pendingOnboardingAtLaunch: Bool?

    init() {
        let theme = AppTheme()
        let router = AppRouter(theme: theme)
        self.theme = theme
        self.router = router
        let root = RootView()
            .environmentObject(theme)
            .environmentObject(router)
        super.init(rootView: AnyView(root))
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        router.hostController = self
        navigationItem.title = tr("homeTitleTunnels")
        navigationItem.backButtonTitle = tr("homeTitleTunnels")
        navigationItem.largeTitleDisplayMode = .always
        // System bar items rather than buttons drawn in the SwiftUI content, so
        // they follow the system's bar placement (e.g. the vertical side bars
        // on iPhone Duo).
        let addItem = UIBarButtonItem(
            image: UIImage(systemName: "plus"),
            primaryAction: UIAction { [weak self] _ in self?.router.presentAddTunnel() })
        addItem.accessibilityLabel = tr("homeButtonAddTunnel")
        let mapItem = UIBarButtonItem(
            image: UIImage(systemName: "globe.americas.fill"),
            primaryAction: UIAction { [weak self] _ in self?.router.presentMapHome() })
        mapItem.accessibilityLabel = tr("homeButtonMapHome")
        navigationItem.rightBarButtonItems = [addItem, mapItem]
        observeTheme()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.navigationBar.prefersLargeTitles = true
        applyTheme()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let includesAddTunnel = pendingOnboardingAtLaunch {
            pendingOnboardingAtLaunch = nil
            router.presentOnboarding(includesAddTunnel: includesAddTunnel)
        } else if pendingMapHomeAtLaunch {
            pendingMapHomeAtLaunch = false
            presentMapHome(animated: false)
        }
    }

    // MARK: - Installation

    func install(manager: TunnelsManager) {
        router.splitViewController = splitViewController
        if router.store == nil {
            router.store = TunnelStore(manager: manager)
        }
    }

    // MARK: - Shims used by MainViewController / SceneDelegate

    func allTunnelNames() -> [String] {
        router.store?.allTunnelNames() ?? []
    }

    func refreshStatuses() {
        router.store?.refreshStatuses()
    }

    /// Presents first-run onboarding as soon as this controller is in a window.
    func presentOnboardingAtLaunch(includesAddTunnel: Bool) {
        if viewIfLoaded?.window != nil {
            router.presentOnboarding(includesAddTunnel: includesAddTunnel)
        } else {
            pendingOnboardingAtLaunch = includesAddTunnel
        }
    }

    /// Presents the Map Home landing page as soon as this controller is in a
    /// window (called at launch when the user has enabled "Open at launch").
    func presentMapHomeAtLaunch() {
        if viewIfLoaded?.window != nil {
            presentMapHome(animated: false)
        } else {
            pendingMapHomeAtLaunch = true
        }
    }

    /// Presents Map Home. Called by `AppRouter` for the globe button on Home,
    /// and by `presentMapHomeAtLaunch()` for the open-at-launch setting.
    func presentMapHome(animated: Bool) {
        guard let manager = router.store?.manager else { return }
        guard presentedViewController == nil else { return }
        present(MapHomeViewController(tunnelsManager: manager), animated: animated)
    }

    func showTunnelDetail(named name: String, shouldToggle: Bool) {
        guard let store = router.store, let node = store.node(named: name) else { return }
        router.showDetail(for: node)
        if shouldToggle {
            store.toggle(node)
        }
    }

    // MARK: - Theme application to UIKit chrome

    private func observeTheme() {
        theme.$accent
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.applyTheme() }
            .store(in: &cancellables)
        theme.$appearance
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.applyTheme() }
            .store(in: &cancellables)
    }

    private func applyTheme() {
        let window = view.window ?? splitViewController?.view.window
        window?.tintColor = theme.accent.uiColor
        window?.overrideUserInterfaceStyle = theme.appearance.userInterfaceStyle
    }
}
