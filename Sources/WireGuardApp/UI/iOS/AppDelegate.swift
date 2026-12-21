// SPDX-License-Identifier: MIT AND GPL-3.0-or-later
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.
// Portions Copyright © 2026 Ryan Tenney.

import UIKit
import UserNotifications
import os.log

@main
class AppDelegate: UIResponder, UIApplicationDelegate {

    /// Shows Ukrainian on devices set to Russian; must run before UIKit starts.
    static func main() {
        LanguageRedirect.applyToProcess()
        _ = UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(AppDelegate.self))
    }

    /// Set when a captive-portal notification is tapped before the window
    /// scene has connected; the scene picks it up in `sceneDidConnect(_:)`.
    private var pendingCaptivePortalSignIn = false

    func application(_ application: UIApplication, willFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        Logger.configureGlobal(tagged: "APP", withFilePath: FileManager.logFileURL?.path)

        SpotlightIndexer.indexAppIfNeeded()
        SensitiveExport.removeLeftovers()
        PrivacySettings.startMonitoring()

        // Store builds only; a no-op without the STORE_GATING condition.
        ProEntitlement.shared.start()
        ProEntitlement.shared.resolveTestEnvironment { isTestEnvironment in
            DebugLanguage.reconcile(isMenuAvailable: isTestEnvironment)
        }

        let notificationCenter = UNUserNotificationCenter.current()
        notificationCenter.delegate = self
        // No custom actions — the category exists so taps can be routed to the sign-in sheet.
        let captivePortalCategory = UNNotificationCategory(
            identifier: NotificationSettings.captivePortalCategoryIdentifier,
            actions: [], intentIdentifiers: [])
        notificationCenter.setNotificationCategories([captivePortalCategory])

        // The window, file opens, quick actions and state restoration live in SceneDelegate.
        return true
    }

    /// Mirrors the Info.plist scene manifest, so the scene delegate is found
    /// even if the manifest's class name fails to resolve.
    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }

    /// The app's single window scene, once connected.
    private var sceneDelegate: SceneDelegate? {
        UIApplication.shared.connectedScenes.lazy.compactMap { $0.delegate as? SceneDelegate }.first
    }

    func sceneDidConnect(_ sceneDelegate: SceneDelegate) {
        if pendingCaptivePortalSignIn {
            pendingCaptivePortalSignIn = false
            sceneDelegate.presentCaptivePortalSignIn()
        }
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // Show extension-posted notifications even while the app is foregrounded.
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.notification.request.content.categoryIdentifier == NotificationSettings.captivePortalCategoryIdentifier {
            if let sceneDelegate = sceneDelegate {
                sceneDelegate.presentCaptivePortalSignIn()
            } else {
                pendingCaptivePortalSignIn = true
            }
        }
        completionHandler()
    }
}
