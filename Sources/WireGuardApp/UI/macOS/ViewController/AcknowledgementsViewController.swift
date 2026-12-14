// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Cocoa

/// WGnext > Acknowledgements…: every notice from `Acknowledgement.loadAll()` in
/// one scrolling, selectable text view. WGnext's own GPL notice comes first.
class AcknowledgementsViewController: NSViewController {

    override func loadView() {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        if let textView = scrollView.documentView as? NSTextView {
            textView.isEditable = false
            textView.isSelectable = true
            textView.textContainerInset = NSSize(width: 16, height: 16)
            textView.textStorage?.setAttributedString(Self.document(for: Acknowledgement.loadAll()))
        }
        scrollView.frame = NSRect(x: 0, y: 0, width: 620, height: 640)
        view = scrollView
    }

    static func document(for entries: [Acknowledgement]) -> NSAttributedString {
        let body: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
            .foregroundColor: NSColor.labelColor
        ]
        let title: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: NSFont.systemFontSize + 3),
            .foregroundColor: NSColor.labelColor
        ]
        let subtitle: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        let document = NSMutableAttributedString()
        for (index, entry) in entries.enumerated() {
            if index > 0 {
                document.append(NSAttributedString(string: "\n\n", attributes: body))
            }
            document.append(NSAttributedString(string: entry.title + "\n", attributes: title))
            document.append(NSAttributedString(string: entry.subtitle + "\n\n", attributes: subtitle))
            document.append(NSAttributedString(string: entry.text, attributes: body))
        }
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            for match in detector.matches(in: document.string, range: NSRange(location: 0, length: document.length)) {
                if let url = match.url {
                    document.addAttribute(.link, value: url, range: match.range)
                }
            }
        }
        return document
    }
}

/// Owns the single Acknowledgements window, reachable from the app menu and
/// the status menu (the app is often running without a Dock icon).
enum AcknowledgementsWindow {
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let newWindow = NSWindow(contentViewController: AcknowledgementsViewController())
            newWindow.title = tr("macWindowTitleAcknowledgements")
            newWindow.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            newWindow.isReleasedWhenClosed = false
            newWindow.setFrameAutosaveName(NSWindow.FrameAutosaveName("AcknowledgementsWindow"))
            newWindow.center()
            window = newWindow
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// The short legal notice for the About panel's credits area.
    static func aboutPanelCredits() -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ]
        let credits = NSMutableAttributedString(string: tr("macAboutLegalNotice") + "\n", attributes: attributes)
        var link = attributes
        link[.link] = Acknowledgement.sourceCodeURL
        credits.append(NSAttributedString(string: Acknowledgement.sourceCodeURL.absoluteString, attributes: link))
        return credits
    }
}

extension AppDelegate {
    @objc func acknowledgementsClicked() {
        AcknowledgementsWindow.show()
    }
}
