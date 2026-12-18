// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Cocoa

/// The Mac's sheet for adding a preshared key to one peer, or replacing the
/// one it has: made here and given to the server, or made on the server and
/// pasted here (the Mac has no scanner). The iOS counterpart is
/// `AddPreSharedKeyView`. See DESIGN-preshared-keys.md.
final class PreSharedKeyViewController: NSViewController, NSTextFieldDelegate {

    private let tunnelsManager: TunnelsManager
    private let tunnel: TunnelContainer
    private let peer: PublicKey
    private let devicePublicKey: PublicKey
    private let isReplacing: Bool
    private let currentKeyCreated: Date?
    private let isSuggestionHidden: Bool
    /// Called after a save or after hiding the suggestion, to refresh the detail.
    var onFinished: (() -> Void)?

    private var generatedKey = PreSharedKey()

    private static let width: CGFloat = 520

    private lazy var sourceControl: NSSegmentedControl = {
        let control = NSSegmentedControl(labels: [tr("preSharedKeySheetSourceHere"), tr("preSharedKeySheetSourceServer")],
                                         trackingMode: .selectOne, target: self, action: #selector(sourceChanged))
        control.selectedSegment = 0
        return control
    }()
    private let hereStack = PreSharedKeyViewController.verticalStack()
    private let serverStack = PreSharedKeyViewController.verticalStack()
    private let keyLabel = PreSharedKeyViewController.monospaceLabel(size: 14)
    private let keyCheckCodeLabel = PreSharedKeyViewController.monospaceLabel(size: 11, color: .secondaryLabelColor)
    private lazy var copyKeyButton = NSButton(title: tr("preSharedKeySheetCopyKey"), target: self, action: #selector(copyKey))
    private let pasteField: NSTextField = {
        let field = NSTextField()
        field.placeholderString = tr("macPreSharedKeyPastePlaceholder")
        field.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        return field
    }()
    private let pasteStatusLabel = PreSharedKeyViewController.wrappingLabel("", size: 11)
    private lazy var saveButton: NSButton = {
        let button = NSButton(title: isReplacing ? tr("preSharedKeySheetSaveNew") : tr("preSharedKeySheetSave"),
                              target: self, action: #selector(save))
        button.keyEquivalent = "\r"
        return button
    }()

    init(tunnelsManager: TunnelsManager, tunnel: TunnelContainer, peer: PublicKey) {
        self.tunnelsManager = tunnelsManager
        self.tunnel = tunnel
        self.peer = peer
        let saved = tunnel.tunnelConfiguration
        devicePublicKey = saved?.interface.privateKey.publicKey ?? peer
        let current = saved?.peers.first { $0.publicKey == peer }
        isReplacing = current?.preSharedKey != nil
        currentKeyCreated = current?.preSharedKeyCreated
        isSuggestionHidden = PreSharedKeyRecords.isSuggestionHidden(interface: devicePublicKey, peer: peer)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Layout

    override func loadView() {
        let content = Self.verticalStack(spacing: 12)
        content.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)

        let title = NSTextField(labelWithString: isReplacing ? tr("preSharedKeySheetReplaceTitle") : tr("preSharedKeySheetTitle"))
        title.font = NSFont.boldSystemFont(ofSize: 15)
        content.addArrangedSubview(title)
        content.addArrangedSubview(Self.wrappingLabel(isReplacing ? tr("preSharedKeySheetReplaceExplainer") : tr("preSharedKeySheetExplainer")))
        if isReplacing, let created = currentKeyCreated {
            content.addArrangedSubview(Self.wrappingLabel(tr(format: "preSharedKeySheetCurrentKeySetOn (%@)", PreSharedKeyDate.displayString(for: created))))
        }
        if !isReplacing {
            content.addArrangedSubview(Self.wrappingLabel(tr("preSharedKeySheetLimits"), size: 11, color: .secondaryLabelColor))
        }
        content.addArrangedSubview(sourceControl)

        buildHereStack()
        buildServerStack()
        content.addArrangedSubview(hereStack)
        content.addArrangedSubview(serverStack)
        serverStack.isHidden = true

        content.addArrangedSubview(Self.wrappingLabel(tr("preSharedKeySheetSaveNote"), size: 11, color: .secondaryLabelColor))
        content.addArrangedSubview(buttonRow())

        content.translatesAutoresizingMaskIntoConstraints = false
        content.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        view = content
        showGeneratedKey()
        updatePasteStatus()
    }

    private func buildHereStack() {
        keyLabel.isSelectable = false
        hereStack.addArrangedSubview(keyLabel)
        hereStack.addArrangedSubview(keyCheckCodeLabel)
        let newKeyButton = NSButton(title: tr("preSharedKeySheetRegenerate"), target: self, action: #selector(regenerate))
        hereStack.addArrangedSubview(Self.horizontalStack([copyKeyButton, newKeyButton]))
        hereStack.addArrangedSubview(Self.wrappingLabel(tr("preSharedKeySheetCopyNote"), size: 11, color: .secondaryLabelColor))
        hereStack.addArrangedSubview(Self.wrappingLabel(tr("preSharedKeySheetHereStep")))
        hereStack.addArrangedSubview(command("wg set wg0 peer \(devicePublicKey.base64Key) preshared-key /dev/stdin"))
        hereStack.addArrangedSubview(Self.wrappingLabel(tr("preSharedKeySheetConfigFileStep")))
        addCheckCodeStep(to: hereStack)
        hereStack.addArrangedSubview(Self.wrappingLabel(tr("preSharedKeySheetRouterPasteNote")))
    }

    private func buildServerStack() {
        serverStack.addArrangedSubview(Self.wrappingLabel(tr("macPreSharedKeyServerCreateStep")))
        serverStack.addArrangedSubview(command("umask 077; wg genpsk | tee psk"))
        serverStack.addArrangedSubview(Self.wrappingLabel(tr("preSharedKeySheetServerApplyStep")))
        serverStack.addArrangedSubview(command("wg set wg0 peer \(devicePublicKey.base64Key) preshared-key psk"))
        serverStack.addArrangedSubview(Self.wrappingLabel(tr("preSharedKeySheetServerConfigFileStep")))
        addCheckCodeStep(to: serverStack)
        serverStack.addArrangedSubview(Self.wrappingLabel(tr("preSharedKeySheetRouterCopyNote")))
        pasteField.delegate = self
        serverStack.addArrangedSubview(pasteField)
        pasteField.widthAnchor.constraint(equalToConstant: Self.width - 40).isActive = true
        serverStack.addArrangedSubview(pasteStatusLabel)
    }

    private func addCheckCodeStep(to stack: NSStackView) {
        stack.addArrangedSubview(Self.wrappingLabel(tr("preSharedKeySheetCheckStep")))
        stack.addArrangedSubview(command(PreSharedKey.checkCodeCommand(devicePublicKey: devicePublicKey.base64Key)))
    }

    private func buttonRow() -> NSView {
        let notNow = NSButton(title: tr("preSharedKeySheetNotNow"), target: self, action: #selector(close))
        notNow.keyEquivalent = "\u{1b}"
        var views: [NSView] = [notNow]
        if isSuggestionHidden {
            views.append(NSButton(title: tr("preSharedKeySheetShowSuggestion"), target: self, action: #selector(showSuggestion)))
        } else {
            views.append(NSButton(title: isReplacing ? tr("preSharedKeySheetStopReminding") : tr("preSharedKeySheetSomeoneElse"),
                                  target: self, action: #selector(hideSuggestion)))
        }
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        views += [spacer, saveButton]
        let row = Self.horizontalStack(views)
        row.widthAnchor.constraint(equalToConstant: Self.width - 40).isActive = true
        return row
    }

    /// A shell command for the server, selectable and with a copy button. It
    /// holds only this device's public key, so it is copied like any text.
    private func command(_ text: String) -> NSView {
        let label = Self.monospaceLabel(size: 11)
        label.stringValue = text
        label.isSelectable = true
        label.lineBreakMode = .byCharWrapping
        label.preferredMaxLayoutWidth = Self.width - 40
        let copy = NSButton(title: tr("preSharedKeySheetCopyCommand"), target: self, action: #selector(copyCommand(_:)))
        copy.identifier = NSUserInterfaceItemIdentifier(text)
        copy.controlSize = .small
        return Self.verticalStack(spacing: 4, views: [label, copy])
    }

    // MARK: - Actions

    @objc private func sourceChanged() {
        let isHere = sourceControl.selectedSegment == 0
        hereStack.isHidden = !isHere
        serverStack.isHidden = isHere
        updateSaveButton()
    }

    @objc private func regenerate() {
        generatedKey = PreSharedKey()
        showGeneratedKey()
    }

    /// A secret stays on this Mac (no Universal Clipboard), is marked
    /// concealed for clipboard managers, and clears itself after two minutes.
    @objc private func copyKey() {
        let pasteboard = NSPasteboard.general
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        pasteboard.setString(generatedKey.base64Key, forType: .string)
        pasteboard.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        let changeCount = pasteboard.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) {
            if pasteboard.changeCount == changeCount {
                pasteboard.clearContents()
            }
        }
        copyKeyButton.title = tr("preSharedKeySheetCopied")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.copyKeyButton.title = tr("preSharedKeySheetCopyKey")
        }
    }

    @objc private func copyCommand(_ sender: NSButton) {
        guard let text = sender.identifier?.rawValue else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func save() {
        guard let key = keyToSave else { return }
        saveButton.isEnabled = false
        tunnelsManager.setPreSharedKey(key, created: nil, peer: peer, of: tunnel) { [weak self] error in
            guard let self = self else { return }
            if let error = error {
                self.saveButton.isEnabled = true
                ErrorPresenter.showErrorAlert(error: error, from: self)
                return
            }
            self.presentingViewController?.dismiss(self)
            self.onFinished?()
        }
    }

    @objc private func hideSuggestion() {
        PreSharedKeyRecords.setSuggestionHidden(true, interface: devicePublicKey, peer: peer)
        presentingViewController?.dismiss(self)
        onFinished?()
    }

    @objc private func showSuggestion() {
        PreSharedKeyRecords.setSuggestionHidden(false, interface: devicePublicKey, peer: peer)
        presentingViewController?.dismiss(self)
        onFinished?()
    }

    @objc private func close() {
        presentingViewController?.dismiss(self)
    }

    func controlTextDidChange(_ obj: Notification) {
        updatePasteStatus()
    }

    // MARK: - State

    private var receivedKey: PreSharedKey? {
        let text = pasteField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count == TunnelViewModel.keyLengthInBase64 else { return nil }
        return PreSharedKey(base64Key: text)
    }

    private var keyToSave: PreSharedKey? {
        return sourceControl.selectedSegment == 0 ? generatedKey : receivedKey
    }

    private func showGeneratedKey() {
        keyLabel.stringValue = generatedKey.groupedBase64Key
        keyCheckCodeLabel.stringValue = tr(format: "preSharedKeySheetCheckCode (%@)", generatedKey.checkCode)
    }

    private func updatePasteStatus() {
        if let key = receivedKey {
            pasteStatusLabel.stringValue = tr("preSharedKeySheetKeyReady") + " " + tr(format: "preSharedKeySheetCheckCode (%@)", key.checkCode)
            pasteStatusLabel.textColor = .systemGreen
        } else if pasteField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pasteStatusLabel.stringValue = ""
        } else {
            pasteStatusLabel.stringValue = tr("preSharedKeySheetInvalidKey")
            pasteStatusLabel.textColor = .systemRed
        }
        updateSaveButton()
    }

    private func updateSaveButton() {
        saveButton.isEnabled = keyToSave != nil
    }

    // MARK: - View helpers

    private static func verticalStack(spacing: CGFloat = 8, views: [NSView] = []) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        return stack
    }

    private static func horizontalStack(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = 8
        return stack
    }

    private static func wrappingLabel(_ text: String, size: CGFloat = 12, color: NSColor = .labelColor) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = NSFont.systemFont(ofSize: size)
        label.textColor = color
        label.preferredMaxLayoutWidth = width - 40
        return label
    }

    private static func monospaceLabel(size: CGFloat, color: NSColor = .labelColor) -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.font = NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        label.textColor = color
        return label
    }
}
