// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import UIKit
import SwiftUI
import MobileCoreServices
import NetworkExtension

/// Bridges the SwiftUI screens to UIKit navigation and to the existing UIKit
/// flows that the redesign does not (yet) cover: tunnel/group editors, the QR
/// scanner, file import, the log viewer, session history, connection details,
/// warm spare and Map Home. It is also where Pro features are gated in store
/// builds (`requirePro`). SwiftUI views call these methods through
/// `@EnvironmentObject`.
final class AppRouter: NSObject, ObservableObject {
    let theme: AppTheme
    @Published var store: TunnelStore?
    @Published var isDebugMenuRevealed = DebugMenu.isRevealed {
        didSet { DebugMenu.isRevealed = isDebugMenuRevealed }
    }

    weak var hostController: UIViewController?
    weak var splitViewController: UISplitViewController?
    /// Navigation controller of the Settings tab; Settings-originated pushes
    /// (log, session history) land here so they stay on the Settings tab.
    weak var settingsNavigationController: UINavigationController?
    /// The onboarding flow while it is on screen.
    private weak var onboardingController: UIViewController?
    /// The exported file waiting for the document picker; deleted when the
    /// picker finishes either way. Held here because the picker's delegate is weak.
    private var pendingExport: TemporaryExport?

    init(theme: AppTheme) {
        self.theme = theme
        super.init()
    }

    private var manager: TunnelsManager? { store?.manager }
    private var masterNavigationController: UINavigationController? { hostController?.navigationController }

    // MARK: - Hosting helpers

    /// Wrap a SwiftUI screen with the shared environment objects.
    private func wrap<Content: View>(_ view: Content) -> some View {
        view
            .environmentObject(theme)
            .environmentObject(self)
            .modifier(OptionalStoreEnvironment(store: store))
    }

    private func makeDetailHost<Content: View>(_ view: Content, title: String) -> ThemedHostingController {
        let controller = ThemedHostingController(rootView: AnyView(wrap(view)))
        controller.navigationItem.title = title
        controller.tunnelName = title
        return controller
    }

    // MARK: - Primary navigation

    func showDetail(for node: TunnelNode) {
        if node.isFailoverGroup {
            showFailoverGroup(node)
        } else if node.isTiTGroup {
            showTiTGroup(node)
        } else {
            showTunnelDetail(node)
        }
    }

    func showTunnelDetail(_ node: TunnelNode) {
        let host = makeDetailHost(TunnelDetailView(node: node), title: node.name)
        host.navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .edit,
            primaryAction: UIAction { [weak self] _ in self?.editTunnel(node) }, menu: nil)
        push(host)
    }

    func showFailoverGroup(_ node: TunnelNode) {
        let host = makeDetailHost(FailoverGroupView(node: node), title: node.name)
        host.navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .edit,
            primaryAction: UIAction { [weak self] _ in self?.editFailoverGroup(node) }, menu: nil)
        push(host)
    }

    func showTiTGroup(_ node: TunnelNode) {
        let host = makeDetailHost(TunnelInTunnelDetailView(node: node), title: node.name)
        host.navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .edit,
            primaryAction: UIAction { [weak self] _ in self?.editTiTGroup(node) }, menu: nil)
        push(host)
    }

    /// Clear the detail column (e.g. after deleting the tunnel it showed) and
    /// return to the list when collapsed.
    func dismissDetail() {
        guard let split = splitViewController else {
            masterNavigationController?.popToRootViewController(animated: true)
            return
        }
        // Pop back to the list first so the placeholder never shows on its own.
        if split.isCollapsed {
            split.show(.primary)
        }
        let detailNC = UINavigationController(rootViewController: EmptyDetailViewController())
        detailNC.restorationIdentifier = "DetailNC"
        split.setViewController(detailNC, for: .secondary)
    }

    /// Install a screen as the split view's detail. The split view decides
    /// where it appears: the secondary column when expanded, pushed over the
    /// list when collapsed. Routing every detail through the secondary column
    /// (instead of pushing onto the list's stack when collapsed) keeps it in
    /// the right place when the width class changes while it is on screen.
    private func push(_ viewController: UIViewController) {
        guard let split = splitViewController else {
            masterNavigationController?.pushViewController(viewController, animated: true)
            return
        }
        viewController.navigationItem.largeTitleDisplayMode = .never
        let navigation = UINavigationController(rootViewController: viewController)
        navigation.restorationIdentifier = "DetailNC"
        split.setViewController(navigation, for: .secondary)
        split.show(.secondary)
    }

    private func present(_ viewController: UIViewController) {
        let presenter = visibleTopViewController ?? masterNavigationController?.topViewController ?? hostController
        presenter?.present(viewController, animated: true)
    }

    /// The view controller currently on screen, regardless of which tab is
    /// selected, so modals present from the visible tab (e.g. exporting from
    /// the Settings tab) rather than an off-screen one.
    private var visibleTopViewController: UIViewController? {
        let window = hostController?.view.window ?? settingsNavigationController?.view.window
        guard let root = window?.rootViewController else { return nil }
        return AppRouter.topMost(of: root)
    }

    private static func topMost(of viewController: UIViewController) -> UIViewController {
        if let presented = viewController.presentedViewController {
            return topMost(of: presented)
        }
        switch viewController {
        case let tab as UITabBarController:
            if let selected = tab.selectedViewController { return topMost(of: selected) }
        case let navigation as UINavigationController:
            if let top = navigation.topViewController { return topMost(of: top) }
        case let split as UISplitViewController:
            if let last = split.viewControllers.last { return topMost(of: last) }
        default:
            break
        }
        return viewController
    }

    // MARK: - Add tunnel routes

    func presentAddTunnel() {
        let sheet = AddTunnelSheet()
        let host = ThemedHostingController(rootView: AnyView(wrap(sheet)))
        host.modalPresentationStyle = .formSheet
        host.sheetPresentationController?.prefersGrabberVisible = true
        present(host)
    }

    func createTunnelFromScratch() {
        guard let manager = manager else { return }
        dismissPresented {
            let editVC = TunnelEditTableViewController(tunnelsManager: manager)
            let editNC = UINavigationController(rootViewController: editVC)
            editNC.modalPresentationStyle = .fullScreen
            self.present(editNC)
        }
    }

    func importFile() {
        dismissPresented {
            let documentTypes = ["com.wireguard.config.quick", String(kUTTypeText), String(kUTTypeZipArchive)]
            let picker = UIDocumentPickerViewController(documentTypes: documentTypes, in: .import)
            picker.delegate = self
            self.present(picker)
        }
    }

    func scanQRCode() {
        dismissPresented {
            let scanVC = QRScanViewController()
            scanVC.delegate = self
            let scanNC = UINavigationController(rootViewController: scanVC)
            scanNC.modalPresentationStyle = .fullScreen
            self.present(scanNC)
        }
    }

    func pasteFromClipboard() {
        guard let manager = manager else { return }
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            showSimpleError(title: tr("alertBadConfigImportTitle"),
                            message: tr("addTunnelClipboardInvalidMessage"))
            return
        }
        do {
            let config = try TunnelConfiguration(fromWgQuickConfig: text, called: "Imported")
            dismissPresented {
                manager.add(tunnelConfiguration: config) { [weak self] result in
                    if case .failure(let error) = result {
                        self?.showError(error)
                    }
                }
            }
        } catch {
            showSimpleError(title: tr("alertBadConfigImportTitle"),
                            message: tr("addTunnelClipboardInvalidMessage"))
        }
    }

    func createFailoverGroup() {
        guard let manager = manager else { return }
        requirePro(.failoverGroups) {
            self.dismissPresented {
                let editVC = FailoverGroupEditTableViewController(tunnelsManager: manager, groupTunnel: nil)
                editVC.delegate = self
                let editNC = UINavigationController(rootViewController: editVC)
                editNC.modalPresentationStyle = .formSheet
                self.present(editNC)
            }
        }
    }

    func createTiTGroup() {
        guard let manager = manager else { return }
        requirePro(.tunnelInTunnel) {
            self.dismissPresented {
                let editVC = TunnelInTunnelEditTableViewController(tunnelsManager: manager, groupTunnel: nil)
                editVC.delegate = self
                let editNC = UINavigationController(rootViewController: editVC)
                editNC.modalPresentationStyle = .formSheet
                self.present(editNC)
            }
        }
    }

    // MARK: - WGnext Pro

    /// The upgrade sheet, opened from Settings.
    func showProUpgrade() {
        presentProUpgrade(highlighting: nil, onContinue: nil)
    }

    /// True when Pro features may be configured. Otherwise shows the upgrade
    /// sheet and returns false, so a caller can simply drop the change.
    @discardableResult
    func requirePro(_ feature: ProFeature) -> Bool {
        guard !ProEntitlement.isUnlocked else { return true }
        presentProUpgrade(highlighting: feature, onContinue: nil)
        return false
    }

    /// Runs `action` when Pro features may be configured. Otherwise shows the
    /// upgrade sheet, and runs `action` if the user unlocks Pro from there.
    private func requirePro(_ feature: ProFeature, then action: @escaping () -> Void) {
        guard !ProEntitlement.isUnlocked else {
            action()
            return
        }
        presentProUpgrade(highlighting: feature, onContinue: action)
    }

    private func presentProUpgrade(highlighting feature: ProFeature?, onContinue: (() -> Void)?) {
        dismissPresented {
            guard let presenter = self.visibleTopViewController ?? self.hostController else { return }
            ProUpgradeViewController.present(from: presenter, highlighting: feature, onContinue: onContinue)
        }
    }

    // MARK: - Onboarding

    /// Presents the first-run setup flow: at launch for a new user, or again
    /// from Settings. The "add your first tunnel" page is only part of it
    /// while there are no tunnels, unless `includesAddTunnel` says otherwise.
    func presentOnboarding(includesAddTunnel: Bool? = nil, animated: Bool = true) {
        if let showing = onboardingController, showing.presentingViewController != nil { return }
        guard let presenter = visibleTopViewController ?? hostController else { return }
        let hasNoTunnels = store?.isEmpty ?? false
        let flow = OnboardingFlow(selectedTopics: OnboardingSettings.selectedTopics,
                                  includesAddTunnel: includesAddTunnel ?? hasNoTunnels)
        let onboarding = OnboardingView(flow: flow) { [weak self] outcome in
            self?.finishOnboarding(outcome)
        }
        let host = ThemedHostingController(rootView: AnyView(wrap(onboarding)))
        // Leaving is explicit (Skip / Done), so a stray swipe can't end setup.
        host.isModalInPresentation = true
        let isCompact = presenter.view.window?.traitCollection.horizontalSizeClass == .compact
        host.modalPresentationStyle = isCompact ? .fullScreen : .formSheet
        onboardingController = host
        presenter.present(host, animated: animated)
    }

    private func finishOnboarding(_ outcome: OnboardingOutcome) {
        OnboardingSettings.isCompleted = true
        switch outcome {
        case .finished:
            onboardingController?.dismiss(animated: true)
        case .addTunnel(let route):
            // The new tunnel shows up in the list, so end up there even when
            // the flow was replayed from the Settings tab.
            if let split = splitViewController {
                split.tabBarController?.selectedViewController = split
            }
            // Each route dismisses the flow before presenting its own screen.
            switch route {
            case .scanQRCode: scanQRCode()
            case .importFile: importFile()
            case .createFromScratch: createTunnelFromScratch()
            case .pasteFromClipboard: pasteFromClipboard()
            }
        }
    }

    // MARK: - Detail actions

    func editTunnel(_ node: TunnelNode) {
        guard let manager = manager else { return }
        let editVC = TunnelEditTableViewController(tunnelsManager: manager, tunnel: node.container)
        let editNC = UINavigationController(rootViewController: editVC)
        editNC.modalPresentationStyle = .fullScreen
        present(editNC)
    }

    func editFailoverGroup(_ node: TunnelNode) {
        guard let manager = manager else { return }
        requirePro(.failoverGroups) {
            let editVC = FailoverGroupEditTableViewController(tunnelsManager: manager, groupTunnel: node.container)
            editVC.delegate = self
            let editNC = UINavigationController(rootViewController: editVC)
            editNC.modalPresentationStyle = .formSheet
            self.present(editNC)
        }
    }

    func editTiTGroup(_ node: TunnelNode) {
        guard let manager = manager else { return }
        requirePro(.tunnelInTunnel) {
            let editVC = TunnelInTunnelEditTableViewController(tunnelsManager: manager, groupTunnel: node.container)
            editVC.delegate = self
            let editNC = UINavigationController(rootViewController: editVC)
            editNC.modalPresentationStyle = .formSheet
            self.present(editNC)
        }
    }

    func exportConfig(for node: TunnelNode) {
        guard let configuration = node.container.tunnelConfiguration else { return }
        PrivateDataConfirmation.confirmAccess(to: tr("iosExportPrivateData")) { [weak self] in
            guard let self = self, let export = TemporaryExport.make() else { return }
            let contents = configuration.asWgQuickConfig()
            let url = export.directory.appendingPathComponent("\(node.name).conf")
            do {
                try contents.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                export.remove()
                return
            }
            self.presentExport(of: url, from: export) { UIDocumentPickerViewController(forExporting: [$0]) }
        }
    }

    func copyToPasteboard(_ string: String) {
        UIPasteboard.general.string = string
    }

    /// Delete a tunnel or group, then clear the detail if it was showing.
    func delete(_ node: TunnelNode) {
        store?.remove(node) { [weak self] error in
            guard let self = self else { return }
            if let error = error {
                self.showError(error)
                return
            }
            self.dismissDetail()
        }
    }

    // MARK: - Settings actions

    func exportAllConfigurations() {
        guard let manager = manager else { return }
        PrivateDataConfirmation.confirmAccess(to: tr("iosExportPrivateData")) { [weak self] in
            guard let self = self else { return }
            // Older builds left the archive in Documents, where it stayed and
            // went into backups.
            if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                _ = FileManager.deleteFile(at: documents.appendingPathComponent("wireguard-export.zip"))
            }
            guard let export = TemporaryExport.make() else { return }
            let destinationURL = export.directory.appendingPathComponent("wireguard-export.zip")

            let count = manager.numberOfTunnels()
            let tunnelConfigurations = (0 ..< count).compactMap { manager.tunnel(at: $0).tunnelConfiguration }

            var failoverGroups = [(name: String, config: String)]()
            for index in 0 ..< manager.numberOfFailoverGroups() {
                let groupTunnel = manager.failoverGroup(at: index)
                if let proto = groupTunnel.tunnelProvider.protocolConfiguration as? NETunnelProviderProtocol,
                   let providerConfig = proto.providerConfiguration,
                   let configString = FailoverGroupConfig.configString(from: providerConfig) {
                    failoverGroups.append((name: groupTunnel.name, config: configString))
                }
            }
            let tunnelInTunnelGroups = titGroupPersistence.loadGroups().map {
                (name: $0.name, config: TunnelInTunnelGroupConfig.configString(from: $0))
            }

            ZipExporter.exportConfigFiles(tunnelConfigurations: tunnelConfigurations,
                                          failoverGroups: failoverGroups,
                                          tunnelInTunnelGroups: tunnelInTunnelGroups,
                                          to: destinationURL) { [weak self] error in
                guard let self = self else {
                    export.remove()
                    return
                }
                if let error = error {
                    export.remove()
                    self.showError(error)
                    return
                }
                self.presentExport(of: destinationURL, from: export) {
                    UIDocumentPickerViewController(url: $0, in: .exportToService)
                }
            }
        }
    }

    /// Presents a picker for a file in `export`, which is deleted once the
    /// picker is done with it: the file holds private keys in plain text.
    private func presentExport(of url: URL, from export: TemporaryExport,
                               makePicker: (URL) -> UIDocumentPickerViewController) {
        pendingExport?.remove()
        pendingExport = export
        let picker = makePicker(url)
        export.onFinish = { [weak self] in
            if self?.pendingExport === export {
                self?.pendingExport = nil
            }
        }
        picker.delegate = export
        present(picker)
    }

    func viewLog() {
        pushOnSettings(LogViewController())
    }

    func showSessionHistory() {
        pushOnSettings(SessionHistoryViewController())
    }

    /// Licence and copyright notices for WGnext and the components it ships.
    func showAcknowledgements() {
        pushOnSettings(AcknowledgementsViewController())
    }

    /// The server public IP discovery asks. `onChange` runs after a save.
    func showIPLookupServer(onChange: @escaping () -> Void) {
        let view = IPLookupServerView(onChange: onChange)
        let controller = ThemedHostingController(rootView: AnyView(wrap(view)))
        controller.navigationItem.title = tr("ipLookupServerTitle")
        pushOnSettings(controller)
    }

    /// Hidden settings for testers; see `DebugMenu`.
    func showDebugMenu() {
        let controller = ThemedHostingController(rootView: AnyView(wrap(DebugMenuView())))
        controller.navigationItem.title = "Debug"
        pushOnSettings(controller)
    }

    func hideDebugMenu() {
        isDebugMenuRevealed = false
        settingsNavigationController?.popToRootViewController(animated: true)
    }

    // MARK: - Detail-screen routes

    /// The "nerd view", pushed from a tunnel, failover group or TiT detail screen.
    func showConnectionDetails(for node: TunnelNode) {
        guard let manager = manager else { return }
        pushOnDetail(ConnectionDiagnosticsTableViewController(tunnelsManager: manager, tunnel: node.container))
    }

    /// Warm spare cellular failover settings for a single tunnel.
    func showWarmSpare(for node: TunnelNode) {
        guard let manager = manager else { return }
        pushOnDetail(WarmSpareViewController(tunnelsManager: manager, tunnel: node.container))
    }

    /// Read-only list of the SSIDs an on-demand rule is scoped to.
    func showSSIDDetail(title: String, ssids: [String]) {
        pushOnDetail(SSIDOptionDetailTableViewController(title: title, ssids: ssids))
    }

    /// Map Home, presented modally over whichever screen is showing.
    func presentMapHome() {
        (hostController as? TunnelsHomeHostingController)?.presentMapHome(animated: true)
    }

    /// Push onto the navigation stack the user is currently looking at, so a
    /// screen opened from a detail view stacks on top of it rather than
    /// replacing the split view's detail column.
    private func pushOnDetail(_ viewController: UIViewController) {
        viewController.navigationItem.largeTitleDisplayMode = .never
        if let navigation = visibleTopViewController?.navigationController {
            navigation.pushViewController(viewController, animated: true)
        } else {
            push(viewController)
        }
    }

    /// Pop the top screen of the Settings tab.
    func popSettings() {
        (settingsNavigationController ?? masterNavigationController)?.popViewController(animated: true)
    }

    /// Push a UIKit screen onto the Settings tab. Only the Settings root uses a
    /// large title.
    private func pushOnSettings(_ viewController: UIViewController) {
        viewController.navigationItem.largeTitleDisplayMode = .never
        let navigation = settingsNavigationController ?? masterNavigationController
        navigation?.pushViewController(viewController, animated: true)
    }

    // MARK: - Helpers

    private func dismissPresented(_ completion: @escaping () -> Void) {
        if let presented = hostController?.presentedViewController {
            presented.dismiss(animated: true, completion: completion)
        } else {
            completion()
        }
    }

    private func showError(_ error: Error) {
        guard let presenter = hostController else { return }
        if let appError = error as? WireGuardAppError {
            ErrorPresenter.showErrorAlert(error: appError, from: presenter)
        } else {
            showSimpleError(title: tr("alertBadConfigImportTitle"), message: error.localizedDescription)
        }
    }

    private func showSimpleError(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: tr("actionOK"), style: .default))
        present(alert)
    }
}

// MARK: - Import / QR delegates

extension AppRouter: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let manager = manager, let presenter = hostController else { return }
        TunnelImporter.importFromFile(urls: urls, into: manager, sourceVC: presenter, errorPresenterType: ErrorPresenter.self)
    }
}

extension AppRouter: QRScanViewControllerDelegate {
    func addScannedQRCode(tunnelConfiguration: TunnelConfiguration, qrScanViewController: QRScanViewController, completionHandler: (() -> Void)?) {
        manager?.add(tunnelConfiguration: tunnelConfiguration) { result in
            switch result {
            case .failure(let error):
                ErrorPresenter.showErrorAlert(error: error, from: qrScanViewController, onDismissal: completionHandler)
            case .success:
                completionHandler?()
            }
        }
    }
}

// MARK: - Edit delegates (table updates flow through the group list delegate → store)

extension AppRouter: FailoverGroupEditDelegate {
    func failoverGroupSaved(_ tunnel: TunnelContainer) {}
    func failoverGroupDeleted(_ tunnel: TunnelContainer) {}
}

extension AppRouter: TunnelInTunnelEditDelegate {
    func titGroupSaved(_ tunnel: TunnelContainer) {}
    func titGroupDeleted(_ tunnel: TunnelContainer) {}
}

// MARK: - Hosting controller

/// Hosting controller for the redesign's SwiftUI screens. Titles and bar
/// buttons go on `navigationItem` so the system owns bar placement.
final class ThemedHostingController: UIHostingController<AnyView> {
    /// The tunnel or group a detail screen shows; used for scene state restoration.
    var tunnelName: String?
}

/// Injects the store into the SwiftUI environment only once it exists.
private struct OptionalStoreEnvironment: ViewModifier {
    let store: TunnelStore?

    func body(content: Content) -> some View {
        if let store = store {
            content.environmentObject(store)
        } else {
            content
        }
    }
}

// MARK: - Temporary export files

/// A private folder in the temporary directory for one export, removed when
/// the document picker finishes or is cancelled.
private final class TemporaryExport: NSObject, UIDocumentPickerDelegate {
    let directory: URL
    var onFinish: (() -> Void)?

    private init(directory: URL) {
        self.directory = directory
    }

    private static let prefix = "export-"

    static func make() -> TemporaryExport? {
        let temporary = FileManager.default.temporaryDirectory
        // Folders left behind if the app was killed with a picker open.
        let leftovers = (try? FileManager.default.contentsOfDirectory(at: temporary, includingPropertiesForKeys: nil)) ?? []
        for url in leftovers where url.lastPathComponent.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: url)
        }
        let directory = temporary.appendingPathComponent(prefix + UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                    attributes: [.protectionKey: FileProtectionType.complete])
        } catch {
            return nil
        }
        return TemporaryExport(directory: directory)
    }

    func remove() {
        try? FileManager.default.removeItem(at: directory)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        finish()
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        finish()
    }

    private func finish() {
        remove()
        onFinish?()
        onFinish = nil
    }
}
