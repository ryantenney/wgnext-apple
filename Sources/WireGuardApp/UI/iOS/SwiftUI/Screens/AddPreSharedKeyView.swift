// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import SwiftUI
import UniformTypeIdentifiers

/// Adds a preshared key to one peer, or replaces the one it has: either made
/// here and given to the server, or made on the server and scanned or pasted
/// here. Opened from the key's row in tunnel detail;
/// `AppRouter.presentAddPreSharedKey` supplies the actions. Nothing here assumes a particular kind of server. See
/// DESIGN-preshared-keys.md.
struct AddPreSharedKeyView: View {

    enum Source: Hashable {
        case here
        case server
    }

    /// This device's public key, which the server knows this peer by.
    let devicePublicKey: String
    /// The peer already has a key, which this one replaces.
    let isReplacing: Bool
    let currentKeyCreated: Date?
    let isSuggestionHidden: Bool
    /// Opens the scanner and passes back the key it read.
    let scan: (@escaping (PreSharedKey) -> Void) -> Void
    /// Saves the key; the completion gets alert text on failure.
    let save: (PreSharedKey, @escaping (WireGuardAppError.AlertText?) -> Void) -> Void
    let hideSuggestion: () -> Void
    let close: () -> Void

    @EnvironmentObject var theme: AppTheme

    @State private var source = Source.here
    @State private var generatedKey = PreSharedKey()
    @State private var receivedText = ""
    @State private var copiedText: String?
    @State private var isSaving = false
    @State private var saveError: SaveError?

    private struct SaveError: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    private var accent: Color { theme.accent.color }

    private var receivedKey: PreSharedKey? {
        let trimmed = receivedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == TunnelViewModel.keyLengthInBase64 else { return nil }
        return PreSharedKey(base64Key: trimmed)
    }

    private var keyToSave: PreSharedKey? {
        return source == .here ? generatedKey : receivedKey
    }

    var body: some View {
        ZStack(alignment: .top) {
            Palette.screenBackground.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    SegmentedPicker(options: [Source.here, .server],
                                    title: { $0 == .here ? tr("preSharedKeySheetSourceHere") : tr("preSharedKeySheetSourceServer") },
                                    selection: $source,
                                    accent: accent)
                        .padding(.bottom, 22)
                    if source == .here {
                        createHereSection
                    } else {
                        fromServerSection
                    }
                    saveSection
                    closeButtons
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
        }
        .alert(item: $saveError) { error in
            Alert(title: Text(error.title), message: Text(error.message), dismissButton: .default(Text(tr("actionOK"))))
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(isReplacing ? tr("preSharedKeySheetReplaceTitle") : tr("preSharedKeySheetTitle"))
                .font(.appSans(26, .bold))
                .foregroundColor(Palette.primaryText)
            paragraph(isReplacing ? tr("preSharedKeySheetReplaceExplainer") : tr("preSharedKeySheetExplainer"))
            if isReplacing, let created = currentKeyCreated {
                paragraph(tr(format: "preSharedKeySheetCurrentKeySetOn (%@)", PreSharedKeyDate.displayString(for: created)))
            }
            if !isReplacing {
                Text(tr("preSharedKeySheetLimits"))
                    .font(.appSans(12))
                    .foregroundColor(Palette.mutedText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 28)
        .padding(.bottom, 20)
    }

    // MARK: - Made here

    private var createHereSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: tr("preSharedKeySheetNewKeyHeader"))
            GroupedCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text(Self.grouped(generatedKey.base64Key))
                        .font(.appMono(15))
                        .foregroundColor(Palette.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    checkCode(generatedKey)
                    HStack(spacing: 18) {
                        Button(copiedText == generatedKey.base64Key ? tr("preSharedKeySheetCopied") : tr("preSharedKeySheetCopyKey")) {
                            copy(generatedKey.base64Key, isSecret: true)
                        }
                        Button(tr("preSharedKeySheetRegenerate")) {
                            generatedKey = PreSharedKey()
                        }
                    }
                    .font(.appSans(14, .medium))
                    .foregroundColor(accent)
                    .buttonStyle(.plain)
                    Text(tr("preSharedKeySheetCopyNote"))
                        .font(.appSans(11))
                        .foregroundColor(Palette.mutedText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(15)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.bottom, 18)

            SectionHeader(title: tr("preSharedKeySheetServerHeader"))
            paragraph(tr("preSharedKeySheetHereStep"))
            command("wg set wg0 peer \(devicePublicKey) preshared-key /dev/stdin")
            paragraph(tr("preSharedKeySheetConfigFileStep"))
            checkCodeStep
            paragraph(tr("preSharedKeySheetRouterPasteNote"))
                .padding(.top, 8)
        }
    }

    // MARK: - Made on the server

    private var fromServerSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: tr("preSharedKeySheetServerHeader"))
            paragraph(tr("preSharedKeySheetServerCreateStep"))
            command("umask 077; wg genpsk | tee psk | qrencode -t ansiutf8")
            paragraph(tr("preSharedKeySheetServerApplyStep"))
            command("wg set wg0 peer \(devicePublicKey) preshared-key psk")
            paragraph(tr("preSharedKeySheetServerConfigFileStep"))
            checkCodeStep
            paragraph(tr("preSharedKeySheetRouterCopyNote"))
                .padding(.top, 8)
                .padding(.bottom, 18)

            SectionHeader(title: tr("preSharedKeySheetReceivedHeader"))
            GroupedCard {
                VStack(alignment: .leading, spacing: 12) {
                    Button {
                        scan { key in receivedText = key.base64Key }
                    } label: {
                        Label(tr("preSharedKeySheetScan"), systemImage: "qrcode.viewfinder")
                            .font(.appSans(14, .medium))
                            .foregroundColor(accent)
                    }
                    .buttonStyle(.plain)
                    // Above the field, where the keyboard doesn't cover it.
                    if let receivedKey = receivedKey {
                        Text(tr("preSharedKeySheetKeyReady"))
                            .font(.appSans(12))
                            .foregroundColor(Palette.healthy)
                        checkCode(receivedKey)
                    } else if !receivedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(tr("preSharedKeySheetInvalidKey"))
                            .font(.appSans(12))
                            .foregroundColor(Palette.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    TextField(tr("preSharedKeySheetPastePlaceholder"), text: $receivedText)
                        .font(.appMono(13))
                        .disableAutocorrection(true)
                        .textInputAutocapitalization(.never)
                        .submitLabel(.done)
                }
                .padding(15)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - Save and close

    private var saveSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            paragraph(tr("preSharedKeySheetSaveNote"))
            Button(action: saveTapped) {
                HStack(spacing: 8) {
                    if isSaving {
                        ProgressView()
                            .tint(.white)
                    }
                    Text(isReplacing ? tr("preSharedKeySheetSaveNew") : tr("preSharedKeySheetSave"))
                        .font(.appSans(15, .semibold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(keyToSave == nil ? Palette.idle : accent))
            }
            .buttonStyle(.plain)
            .disabled(keyToSave == nil || isSaving)
        }
        .padding(.top, 22)
    }

    private var closeButtons: some View {
        VStack(spacing: 6) {
            if !isSuggestionHidden {
                Button(isReplacing ? tr("preSharedKeySheetStopReminding") : tr("preSharedKeySheetSomeoneElse"), action: hideSuggestion)
                    .font(.appSans(14, .medium))
                    .foregroundColor(Palette.secondaryText)
                    .buttonStyle(.plain)
                Text(isReplacing ? tr("preSharedKeySheetStopRemindingNote") : tr("preSharedKeySheetSomeoneElseNote"))
                    .font(.appSans(11))
                    .foregroundColor(Palette.mutedText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 10)
            }
            Button(tr("preSharedKeySheetNotNow"), action: close)
                .font(.appSans(14, .medium))
                .foregroundColor(Palette.secondaryText)
                .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
    }

    private func saveTapped() {
        guard let key = keyToSave, !isSaving else { return }
        isSaving = true
        save(key) { error in
            isSaving = false
            if let error = error {
                saveError = SaveError(title: error.title, message: error.message)
            }
        }
    }

    // MARK: - Pieces

    private func checkCode(_ key: PreSharedKey) -> some View {
        Text(tr(format: "preSharedKeySheetCheckCode (%@)", key.checkCode))
            .font(.appMono(12))
            .foregroundColor(Palette.secondaryText)
    }

    /// How to compare the server's key with this one without showing either.
    private var checkCodeStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            paragraph(tr("preSharedKeySheetCheckStep"))
                .padding(.top, 8)
            command(PreSharedKey.checkCodeCommand(devicePublicKey: devicePublicKey))
        }
    }

    private func paragraph(_ text: String) -> some View {
        Text(text)
            .font(.appSans(13))
            .foregroundColor(Palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A shell command to run on the server, with a button to copy it. It
    /// holds only this device's public key, so it is copied like any text.
    private func command(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text)
                .font(.appMono(12))
                .foregroundColor(Palette.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Button(copiedText == text ? tr("preSharedKeySheetCopied") : tr("preSharedKeySheetCopyCommand")) {
                copy(text, isSecret: false)
            }
            .font(.appMono(11))
            .foregroundColor(accent)
            .buttonStyle(.plain)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground(cornerRadius: 12)
        .padding(.vertical, 8)
    }

    /// A secret stays on this device (no Universal Clipboard) and clears
    /// itself after two minutes.
    private func copy(_ text: String, isSecret: Bool) {
        if isSecret {
            UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: text]],
                                          options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
        } else {
            UIPasteboard.general.string = text
        }
        copiedText = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if copiedText == text {
                copiedText = nil
            }
        }
    }

    /// The key in groups of four, easier to read out and type on a console.
    static func grouped(_ key: String) -> String {
        var groups = [String]()
        var index = key.startIndex
        while index < key.endIndex {
            let end = key.index(index, offsetBy: 4, limitedBy: key.endIndex) ?? key.endIndex
            groups.append(String(key[index..<end]))
            index = end
        }
        return groups.joined(separator: " ")
    }
}
