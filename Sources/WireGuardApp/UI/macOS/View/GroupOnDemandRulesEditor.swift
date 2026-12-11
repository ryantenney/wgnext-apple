// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Cocoa

/// The "advanced rules" area of the macOS group editors (failover and
/// tunnel-in-tunnel). Groups have no config text of their own, so this is a
/// small text editor that takes only `[OnDemand]` sections, in the same syntax
/// and with the same highlighting as a tunnel's config. While the text has a
/// section, its rules replace the simple on-demand controls, as in the tunnel
/// editor; empty text means the simple controls apply.
/// See DESIGN-on-demand-rules.md, Groups.
class GroupOnDemandRulesEditor: NSStackView {

    let titleLabel: NSTextField = {
        let label = NSTextField(labelWithString: tr("macGroupOnDemandRulesLabel"))
        label.font = NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)
        return label
    }()

    let textView: ConfTextView = {
        let textView = ConfTextView()
        let minWidth: CGFloat = 120
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.autoresizingMask = [.width]
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        if let textContainer = textView.textContainer {
            textContainer.size = NSSize(width: minWidth, height: CGFloat.greatestFiniteMagnitude)
            textContainer.widthTracksTextView = true
        }
        NSLayoutConstraint.activate([
            textView.widthAnchor.constraint(greaterThanOrEqualToConstant: minWidth)
        ])
        return textView
    }()

    let scrollView: NSScrollView = {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .bezelBorder
        let preferredHeight = scrollView.heightAnchor.constraint(equalToConstant: 120)
        preferredHeight.priority = .defaultLow
        NSLayoutConstraint.activate([
            scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 80),
            preferredHeight
        ])
        return scrollView
    }()

    let hintLabel: NSTextField = {
        let label = NSTextField(wrappingLabelWithString: tr("macGroupOnDemandRulesHint"))
        label.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = 460
        return label
    }()

    /// Names members whose own `[OnDemand]` sections are ignored in the group.
    let memberRulesLabel: NSTextField = {
        let label = NSTextField(wrappingLabelWithString: "")
        label.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = 460
        label.isHidden = true
        return label
    }()

    private var hasOnDemandSectionsObservationToken: AnyObject?
    private var hasErrorObservationToken: AnyObject?

    /// `rules` are the group's current custom rules, written into the text.
    init(rules: [OnDemandRule]?) {
        super.init(frame: .zero)
        scrollView.documentView = textView
        textView.string = rules.map { OnDemandRule.wgQuickSections($0) } ?? ""

        orientation = .vertical
        alignment = .leading
        spacing = 4
        setViews([titleLabel, scrollView, hintLabel, memberRulesLabel], in: .top)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Hides the simple controls while the text has sections, and disables
    /// Save while the highlighter reports an error, as the tunnel editor does.
    func bind(onDemandControlsRow: OnDemandControlsRow, saveButton: NSButton) {
        onDemandControlsRow.isOverriddenByConfigText = textView.hasOnDemandSections
        hasOnDemandSectionsObservationToken = textView.observe(\.hasOnDemandSections) { [weak onDemandControlsRow] textView, _ in
            onDemandControlsRow?.isOverriddenByConfigText = textView.hasOnDemandSections
        }
        saveButton.isEnabled = !textView.hasError
        hasErrorObservationToken = textView.observe(\.hasError) { [weak saveButton] textView, _ in
            saveButton?.isEnabled = !textView.hasError
        }
    }

    /// The rules in the text; nil when it has no sections, so the simple
    /// controls apply.
    func parseRules() -> Result<[OnDemandRule]?, OnDemandRule.SectionsParseError> {
        do {
            return .success(try OnDemandRule.rules(fromWgQuickSections: textView.string))
        } catch let error as OnDemandRule.SectionsParseError {
            return .failure(error)
        } catch {
            fatalError("Unexpected error parsing on-demand rules: \(error)")
        }
    }

    func setMemberNamesWithOwnRules(_ names: [String]) {
        memberRulesLabel.stringValue = names.isEmpty ? "" : tr(format: "groupOnDemandMemberRulesIgnored (%@)", names.joined(separator: ", "))
        memberRulesLabel.isHidden = names.isEmpty
    }

    func setEditable(_ isEditable: Bool) {
        textView.isEditable = isEditable
    }
}
