// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import UIKit

/// Exported configurations hold private and preshared keys, so the file
/// handed to the Files picker exists only until the picker is done with it.
/// It lives in its own folder under the temporary directory, which is never
/// backed up, and the folder is removed when the picker finishes or is
/// cancelled. A folder a picker never reported back on is removed at the
/// next launch.
enum SensitiveExport {

    private static let folderPrefix = "export-"
    private static var cleanerKey: UInt8 = 0

    /// A new, empty folder to write one export into.
    static func makeFolder() -> URL? {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(folderPrefix + UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            wg_log(.error, message: "Export: could not create a temporary folder: \(error)")
            return nil
        }
        return folder
    }

    /// A picker that copies `file` to wherever the user chooses, then
    /// removes `folder`, which holds it.
    static func picker(exporting file: URL, in folder: URL) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
        let cleaner = FolderCleaner(folder: folder)
        picker.delegate = cleaner
        // The picker holds its delegate weakly, so it keeps the cleaner alive.
        objc_setAssociatedObject(picker, &cleanerKey, cleaner, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return picker
    }

    /// Removes exports an earlier run left behind, including the archive
    /// that earlier versions wrote to Documents, which is included in
    /// backups. Call at launch, before any export can be in progress.
    static func removeLeftovers() {
        let fileManager = FileManager.default
        if let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first {
            let oldArchive = documents.appendingPathComponent("wireguard-export.zip")
            if fileManager.fileExists(atPath: oldArchive.path) {
                remove(oldArchive)
            }
        }
        let temporary = fileManager.temporaryDirectory
        let contents = (try? fileManager.contentsOfDirectory(atPath: temporary.path)) ?? []
        for name in contents where name.hasPrefix(folderPrefix) {
            remove(temporary.appendingPathComponent(name, isDirectory: true))
        }
    }

    fileprivate static func remove(_ url: URL) {
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            wg_log(.error, message: "Export: could not remove \(url.lastPathComponent): \(error)")
        }
    }
}

private final class FolderCleaner: NSObject, UIDocumentPickerDelegate {
    private let folder: URL

    init(folder: URL) {
        self.folder = folder
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        SensitiveExport.remove(folder)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        SensitiveExport.remove(folder)
    }
}
