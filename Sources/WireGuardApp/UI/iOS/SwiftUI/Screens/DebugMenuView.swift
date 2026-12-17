// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import SwiftUI
import WidgetKit

/// Whether Settings offers the debug menu: only in test installs (TestFlight,
/// development, simulator), and only after tapping the version row seven times.
///
/// TestFlight's internal and external groups and the App Store all receive the
/// same binary, so this cannot tell one tester group from another.
enum DebugMenu {
    static let tapsToReveal = 7

    private static let revealedKey = "wgnext.debug.menuRevealed"

    static var isAvailable: Bool { ProEntitlement.shared.isTestEnvironment }

    /// Whether the taps were done; the menu also has to be available.
    static var isRevealed: Bool {
        get { UserDefaults.standard.bool(forKey: revealedKey) }
        set { UserDefaults.standard.set(newValue, forKey: revealedKey) }
    }
}

/// Hidden settings for testers. Deliberately English only and not in the string
/// tables, so it can be read whatever language was picked by mistake.
struct DebugMenuView: View {
    @EnvironmentObject var router: AppRouter
    @EnvironmentObject var theme: AppTheme

    @State private var selection = DebugLanguage.selection()
    @State private var isRestartAlertShown = false

    private struct Language: Identifiable {
        let id: String
        let name: String
        let englishName: String
    }

    private let languages: [Language] = {
        let english = Locale(identifier: "en")
        let codes = Set(Bundle.main.localizations).subtracting(["Base"]).union(["en"])
        return codes.map { code in
            let englishName = english.localizedString(forIdentifier: code) ?? code
            let locale = Locale(identifier: code)
            let name = locale.localizedString(forIdentifier: code)?.capitalized(with: locale) ?? englishName
            return Language(id: code, name: name, englishName: englishName)
        }
        .sorted { $0.englishName < $1.englishName }
    }()

    var body: some View {
        ZStack {
            Palette.screenBackground.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SectionHeader(title: "App language")
                    GroupedCard {
                        languageRow(title: "Same as device", subtitle: nil, code: nil)
                        ForEach(languages) { language in
                            RowDivider()
                            languageRow(title: language.name, subtitle: language.englishName, code: language.id)
                        }
                    }
                    footer("Changes after WGnext is closed and reopened. The widget and notifications follow too; "
                        + "a running tunnel does not need to be restarted. iOS permission prompts may keep the device's language.")

                    GroupedCard {
                        DisclosureRow(title: "Hide debug menu") { router.hideDebugMenu() }
                    }
                    footer("Tap the version number in Settings \(DebugMenu.tapsToReveal) times to bring it back. "
                        + "The language you picked stays in use.")
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
        }
        .alert("Close WGnext now?", isPresented: $isRestartAlertShown) {
            Button("Close WGnext") { closeApp() }
            Button("Later", role: .cancel) {}
        } message: {
            Text("The new language is used the next time you open the app. Active tunnels stay connected.")
        }
    }

    private func languageRow(title: String, subtitle: String?, code: String?) -> some View {
        Button {
            guard code != selection else { return }
            DebugLanguage.select(code)
            selection = code
            WidgetCenter.shared.reloadAllTimelines()
            isRestartAlertShown = true
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.appSans(15))
                        .foregroundColor(Palette.primaryText)
                    if let subtitle = subtitle, subtitle != title {
                        Text(subtitle)
                            .font(.appSans(11))
                            .foregroundColor(Palette.mutedText)
                    }
                }
                Spacer(minLength: 12)
                if code == selection {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(theme.accent.color)
                }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(code == selection ? .isSelected : [])
    }

    private func footer(_ text: String) -> some View {
        Text(text)
            .font(.appSans(11))
            .foregroundColor(Palette.mutedText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
            .padding(.top, 9)
            .padding(.bottom, 18)
    }

    /// The system picks the language at launch, so a restart is the only way.
    private func closeApp() {
        UserDefaults.standard.synchronize()
        exit(0)
    }
}
