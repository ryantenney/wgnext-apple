// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import UIKit

/// Owns the app's single window. Apps built with the iOS 27 SDK must use the
/// scene life cycle or they fail to launch, so everything that used to hang
/// off `UIApplicationDelegate` for the UI (window creation, file opens, quick
/// actions, foreground refresh, state restoration) lives here.
class SceneDelegate: UIResponder, UIWindowSceneDelegate {

    var window: UIWindow?
    private(set) var rootTabBarVC: RootTabBarController?

    var mainVC: MainViewController? { rootTabBarVC?.mainVC }

    private static let restorationActivityType = (Bundle.main.bundleIdentifier ?? "app.wgnext") + ".restoration"
    private static let restorationTunnelNameKey = "tunnelName"

    // MARK: - Connection

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }

        let window = UIWindow(windowScene: windowScene)
        let rootTabBarVC = RootTabBarController()
        window.rootViewController = rootTabBarVC
        window.makeKeyAndVisible()
        self.window = window
        self.rootTabBarVC = rootTabBarVC

        // At cold launch these arrive here, not through the delegate methods below.
        let isLaunchedForSpecificAction = !connectionOptions.urlContexts.isEmpty || connectionOptions.shortcutItem != nil
        if !connectionOptions.urlContexts.isEmpty {
            open(urlContexts: connectionOptions.urlContexts)
        }
        if let shortcutItem = connectionOptions.shortcutItem {
            _ = handle(shortcutItem: shortcutItem)
        }
        if !isLaunchedForSpecificAction,
           let activity = session.stateRestorationActivity,
           activity.activityType == SceneDelegate.restorationActivityType,
           let tunnelName = activity.userInfo?[SceneDelegate.restorationTunnelNameKey] as? String {
            mainVC?.showTunnelDetailForTunnel(named: tunnelName, animated: false, shouldToggleStatus: false)
        }

        // A notification tapped before this scene existed.
        if let appDelegate = UIApplication.shared.delegate as? AppDelegate {
            appDelegate.sceneDidConnect(self)
        }
    }

    // MARK: - Entry points while running

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        open(urlContexts: URLContexts)
    }

    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        completionHandler(handle(shortcutItem: shortcutItem))
    }

    func presentCaptivePortalSignIn() {
        showTunnelsTab()
        mainVC?.presentCaptivePortalSignIn()
    }

    private func open(urlContexts: Set<UIOpenURLContext>) {
        guard !urlContexts.isEmpty else { return }
        showTunnelsTab()
        for context in urlContexts {
            mainVC?.importFromDisposableFile(url: context.url)
        }
    }

    private func handle(shortcutItem: UIApplicationShortcutItem) -> Bool {
        guard shortcutItem.type == QuickActionItem.type else { return false }
        showTunnelsTab()
        mainVC?.showTunnelDetailForTunnel(named: shortcutItem.localizedTitle, animated: false, shouldToggleStatus: true)
        return true
    }

    private func showTunnelsTab() {
        if let rootTabBarVC = rootTabBarVC {
            rootTabBarVC.selectedViewController = rootTabBarVC.mainVC
        }
    }

    // MARK: - Activation

    func sceneDidBecomeActive(_ scene: UIScene) {
        mainVC?.refreshTunnelConnectionStatuses()
        mainVC?.tunnelsManager?.updateWidgetStatus()
    }

    func sceneWillResignActive(_ scene: UIScene) {
        guard let allTunnelNames = mainVC?.allTunnelNames() else { return }
        UIApplication.shared.shortcutItems = QuickActionItem.createItems(allTunnelNames: allTunnelNames)
    }

    // MARK: - State restoration

    /// Remembers the tunnel or group whose detail is showing, so the next
    /// launch reopens it (the scene equivalent of the old restoration path).
    func stateRestorationActivity(for scene: UIScene) -> NSUserActivity? {
        guard let tunnelName = mainVC?.displayedDetailTunnelName else { return nil }
        let activity = NSUserActivity(activityType: SceneDelegate.restorationActivityType)
        activity.userInfo = [SceneDelegate.restorationTunnelNameKey: tunnelName]
        return activity
    }
}
