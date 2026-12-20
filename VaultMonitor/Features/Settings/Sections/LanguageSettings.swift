import SwiftUI

struct LanguageSettings: View {
    var body: some View {
        let current = Localization.shared.selection
        SettingsGroup(title: tr("App Language"),
                      detail: tr("Applies immediately. Server output, commands and logs keep their original language.")) {
            ForEach(AppLanguage.allCases) { choice in
                if choice != .system { Palette.grid.frame(height: 1) }
                Button { Localization.shared.save(choice) } label: {
                    HStack(spacing: Spacing.row) {
                        Group {
                            if choice == .system {
                                Image(systemName: "globe").font(.system(size: 15))
                            } else {
                                Text(choice.rawValue.uppercased()).font(.system(size: 11, weight: .semibold))
                            }
                        }.frame(width: 30, height: 26).foregroundStyle(Palette.symbol).panel(Palette.field, radius: 6)
                        Text(choice.nativeName).font(.itemLabel)
                        if choice == .system {
                            Text(current.language == .system ? current.resolved.nativeName : choice.resolved().nativeName)
                                .foregroundStyle(Palette.muted)
                        }
                        Spacer()
                        if current.language == choice {
                            Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.accent)
                        }
                    }.frame(height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(current.language == choice ? .isSelected : [])
                .accessibilityIdentifier("language.\(choice.rawValue)")
            }
        }
    }
}
