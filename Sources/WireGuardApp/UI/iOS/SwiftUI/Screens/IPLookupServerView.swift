// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import SwiftUI

/// Settings > Privacy > IP lookup server: the server public IP discovery
/// asks, icanhazip.com unless the user picks another (`IPDiscoverySettings`).
struct IPLookupServerView: View {
    @EnvironmentObject var router: AppRouter
    @EnvironmentObject var theme: AppTheme

    let onChange: () -> Void

    @State private var text = IPDiscoverySettings.customDiscoveryURL?.absoluteString ?? ""
    @State private var isInvalid = false

    var body: some View {
        ZStack {
            Palette.screenBackground.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    GroupedCard {
                        TextField(IPDiscoverySettings.defaultDiscoveryURL.absoluteString, text: $text)
                            .font(.appMono(14))
                            .foregroundColor(Palette.primaryText)
                            .keyboardType(.URL)
                            .textContentType(.URL)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                            .submitLabel(.done)
                            .onSubmit(save)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 13)
                    }
                    if isInvalid {
                        note(tr("ipLookupServerInvalid"), color: Palette.primaryText)
                    }
                    note(tr("ipLookupServerFooter"), color: Palette.mutedText)
                        .padding(.bottom, 18)

                    GroupedCard {
                        actionRow(tr("ipLookupServerSave"), action: save)
                        RowDivider()
                        actionRow(tr("ipLookupServerUseDefault"), action: useDefault)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
        }
    }

    private func save() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            useDefault()
            return
        }
        guard let url = IPDiscoverySettings.validatedDiscoveryURL(from: trimmed) else {
            isInvalid = true
            return
        }
        finish(with: url)
    }

    private func useDefault() {
        finish(with: nil)
    }

    private func finish(with url: URL?) {
        isInvalid = false
        IPDiscoverySettings.customDiscoveryURL = url
        // A new server hasn't answered yet; don't keep showing the old one's reply.
        IPDiscoverySettings.discoveredIP = nil
        onChange()
        router.popSettings()
    }

    private func note(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.appSans(11))
            .foregroundColor(color)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            .padding(.top, 8)
    }

    private func actionRow(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.appSans(15))
                    .foregroundColor(theme.accent.color)
                Spacer()
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
