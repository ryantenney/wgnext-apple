// SPDX-License-Identifier: MIT AND GPL-3.0-or-later
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.
// Portions Copyright © 2026 Ryan Tenney.

import Foundation

class TunnelImporter {
    /// How one kind of group fared in an import. Creating groups needs Pro in
    /// store builds; `TunnelsManager` refuses them at save time, the tunnels
    /// are imported either way, and the summary alert says why groups were not.
    private struct GroupImportCount {
        var imported = 0
        var neededPro = 0
    }

    static func importFromFile(urls: [URL], into tunnelsManager: TunnelsManager, sourceVC: AnyObject?, errorPresenterType: ErrorPresenterProtocol.Type, completionHandler: (() -> Void)? = nil) {
        guard !urls.isEmpty else {
            completionHandler?()
            return
        }
        let dispatchGroup = DispatchGroup()
        var configs = [TunnelConfiguration?]()
        var failoverGroups = [FailoverGroupConfig]()
        var tunnelInTunnelGroups = [TunnelInTunnelGroupConfig]()
        var lastFileImportErrorText: (title: String, message: String)?
        for url in urls {
            if url.pathExtension.lowercased() == "zip" {
                dispatchGroup.enter()
                ZipImporter.importConfigFiles(from: url) { result in
                    switch result {
                    case .failure(let error):
                        lastFileImportErrorText = error.alertText
                    case .success(let importResult):
                        configs.append(contentsOf: importResult.tunnelConfigurations)
                        failoverGroups.append(contentsOf: importResult.failoverGroups)
                        tunnelInTunnelGroups.append(contentsOf: importResult.tunnelInTunnelGroups)
                    }
                    dispatchGroup.leave()
                }
            } else { /* if it is not a zip, we assume it is a conf */
                let fileName = url.lastPathComponent
                let fileBaseName = url.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
                dispatchGroup.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    let fileContents: String
                    do {
                        fileContents = try String(contentsOf: url)
                    } catch let error {
                        DispatchQueue.main.async {
                            if let cocoaError = error as? CocoaError, cocoaError.isFileError {
                                lastFileImportErrorText = (title: tr("alertCantOpenInputConfFileTitle"), message: error.localizedDescription)
                            } else {
                                lastFileImportErrorText = (title: tr("alertCantOpenInputConfFileTitle"), message: tr(format: "alertCantOpenInputConfFileMessage (%@)", fileName))
                            }
                            configs.append(nil)
                            dispatchGroup.leave()
                        }
                        return
                    }
                    var parseError: Error?
                    var tunnelConfiguration: TunnelConfiguration?
                    do {
                        tunnelConfiguration = try TunnelConfiguration(fromWgQuickConfig: fileContents, called: fileBaseName)
                    } catch let error {
                        parseError = error
                    }
                    DispatchQueue.main.async {
                        if parseError != nil {
                            if let parseError = parseError as? WireGuardAppError {
                                lastFileImportErrorText = parseError.alertText
                            } else {
                                lastFileImportErrorText = (title: tr("alertBadConfigImportTitle"), message: tr(format: "alertBadConfigImportMessage (%@)", fileName))
                            }
                        }
                        configs.append(tunnelConfiguration)
                        dispatchGroup.leave()
                    }
                }
            }
        }
        dispatchGroup.notify(queue: .main) {
            tunnelsManager.addMultiple(tunnelConfigurations: configs.compactMap { $0 }) { numberSuccessful, lastAddError in
                // After tunnels are imported, import failover groups, then tunnel-in-tunnel groups
                importFailoverGroups(failoverGroups, into: tunnelsManager) { failoverCount in
                    importTunnelInTunnelGroups(tunnelInTunnelGroups, into: tunnelsManager) { titCount in
                        let groupsImported = failoverCount.imported
                        let titGroupsImported = titCount.imported
                        let allGroupsOK = groupsImported == failoverGroups.count && titGroupsImported == tunnelInTunnelGroups.count
                        // Groups the save-time Pro check refused; the tunnels were imported regardless.
                        let groupsNeedPro = failoverCount.neededPro + titCount.neededPro > 0
                        if !configs.isEmpty && numberSuccessful == configs.count && allGroupsOK {
                            completionHandler?()
                            return
                        }
                        let alertText: (title: String, message: String)?
                        if urls.count == 1 {
                            if urls.first!.pathExtension.lowercased() == "zip" && !configs.isEmpty {
                                var message = tr(format: "alertImportedFromZipMessage (%1$d of %2$d)", numberSuccessful, configs.count)
                                if !failoverGroups.isEmpty {
                                    message += "\n" + tr(format: "alertImportedFailoverGroupsMessage (%1$d of %2$d)", groupsImported, failoverGroups.count)
                                }
                                if !tunnelInTunnelGroups.isEmpty {
                                    message += "\n" + tr(format: "alertImportedTunnelInTunnelGroupsMessage (%1$d of %2$d)", titGroupsImported, tunnelInTunnelGroups.count)
                                }
                                if groupsNeedPro {
                                    message += "\n" + tr("alertImportedGroupsNeedProMessage")
                                }
                                alertText = (title: tr(format: "alertImportedFromZipTitle (%d)", numberSuccessful),
                                             message: message)
                            } else {
                                alertText = lastFileImportErrorText ?? lastAddError?.alertText
                            }
                        } else {
                            var message = tr(format: "alertImportedFromMultipleFilesMessage (%1$d of %2$d)", numberSuccessful, configs.count)
                            if groupsNeedPro {
                                message += "\n" + tr("alertImportedGroupsNeedProMessage")
                            }
                            alertText = (title: tr(format: "alertImportedFromMultipleFilesTitle (%d)", numberSuccessful),
                                         message: message)
                        }
                        if let alertText = alertText {
                            errorPresenterType.showErrorAlert(title: alertText.title, message: alertText.message, from: sourceVC, onPresented: completionHandler)
                        } else {
                            completionHandler?()
                        }
                    }
                }
            }
        }
    }

    private static func importTunnelInTunnelGroups(_ groups: [TunnelInTunnelGroupConfig], into tunnelsManager: TunnelsManager, completionHandler: @escaping (GroupImportCount) -> Void) {
        guard !groups.isEmpty else {
            completionHandler(GroupImportCount())
            return
        }
        var count = GroupImportCount()
        var remaining = groups.count
        for group in groups {
            // A member's .conf may have failed to import (or be absent from the
            // zip); creating the group anyway would silently reference nothing.
            let missing = [group.outerTunnelName, group.innerTunnelName].filter { tunnelsManager.tunnel(named: $0) == nil }
            guard missing.isEmpty else {
                wg_log(.error, message: "Cannot import tunnel-in-tunnel group '\(group.name)': missing member tunnel(s) \(missing.joined(separator: ", "))")
                remaining -= 1
                if remaining == 0 {
                    completionHandler(count)
                }
                continue
            }
            tunnelsManager.addTiTGroup(
                name: group.name,
                outerTunnelName: group.outerTunnelName,
                innerTunnelName: group.innerTunnelName,
                onDemandActivation: OnDemandActivation()
            ) { result in
                switch result {
                case .success:
                    count.imported += 1
                case .failure(.proFeatureLocked):
                    count.neededPro += 1
                case .failure(let error):
                    wg_log(.error, message: "Failed to import tunnel-in-tunnel group '\(group.name)': \(error)")
                }
                remaining -= 1
                if remaining == 0 {
                    completionHandler(count)
                }
            }
        }
    }

    private static func importFailoverGroups(_ groups: [FailoverGroupConfig], into tunnelsManager: TunnelsManager, completionHandler: @escaping (GroupImportCount) -> Void) {
        guard !groups.isEmpty else {
            completionHandler(GroupImportCount())
            return
        }
        var count = GroupImportCount()
        var remaining = groups.count

        for group in groups {
            // A member's .conf may have failed to import (or be absent from the
            // zip); creating the group with a silently shrunken member list
            // would misreport success.
            let missing = group.tunnelNames.filter { tunnelsManager.tunnel(named: $0) == nil }
            guard missing.isEmpty else {
                wg_log(.error, message: "Cannot import failover group '\(group.name)': missing member tunnel(s) \(missing.joined(separator: ", "))")
                remaining -= 1
                if remaining == 0 {
                    completionHandler(count)
                }
                continue
            }

            let settings = FailoverSettings(
                trafficTimeout: group.trafficTimeout ?? 30,
                healthCheckInterval: group.healthCheckInterval ?? 10,
                failbackProbeInterval: group.failbackProbeInterval ?? 300,
                autoFailback: group.autoFailback ?? true,
                useBackgroundProbes: group.useBackgroundProbes ?? true,
                hotSpare: group.hotSpare ?? false,
                persistentKeepaliveOverride: group.persistentKeepaliveOverride,
                confirmBeforeFailover: group.confirmBeforeFailover ?? true,
                confirmationTimeout: group.confirmationTimeout ?? 15,
                linkDownHoldTime: group.linkDownHoldTime ?? 300,
                adaptiveSensitivity: group.adaptiveSensitivity ?? true,
                pathChangeGrace: group.pathChangeGrace ?? 15
            )

            tunnelsManager.addFailoverGroup(
                name: group.name,
                tunnelNames: group.tunnelNames,
                settings: settings,
                onDemandActivation: OnDemandActivation()
            ) { result in
                switch result {
                case .success:
                    count.imported += 1
                case .failure(.proFeatureLocked):
                    count.neededPro += 1
                case .failure(let error):
                    wg_log(.error, message: "Failed to import failover group '\(group.name)': \(error)")
                }
                remaining -= 1
                if remaining == 0 {
                    completionHandler(count)
                }
            }
        }
    }
}
