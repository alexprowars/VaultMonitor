import SwiftUI

struct LanguageSettings: View {
    var body: some View {
        let current = Localization.shared.selection
        SettingsGroup(title: tr("App Language"),
                      detail: tr("Applies immediately. Server output, commands and logs keep their original language.")) {
            ForEach(AppLanguage.allCases) { choice in
                Button { Localization.shared.save(choice) } label: {
                    SettingsRow {
                        HStack(spacing: Spacing.row) {
                            Group {
                                if choice == .system {
                                    Image(systemName: "globe").font(.smallSymbol)
                                } else {
                                    Text(choice.rawValue.uppercased()).font(.detailLabel)
                                }
                            }.frame(width: 30, height: 26).foregroundStyle(Palette.symbol)
                                .panel(Palette.field, radius: 6).accessibilityHidden(true)
                            Text(choice.nativeName)
                        }
                    } control: {
                        if choice == .system {
                            Text(current.language == .system ? current.resolved.nativeName : choice.resolved().nativeName)
                                .foregroundStyle(Palette.muted)
                        }
                        Image(systemName: "checkmark").font(.groupHeading).foregroundStyle(Palette.accent)
                            .opacity(current.language == choice ? 1 : 0).accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(current.language == choice ? .isSelected : [])
                .accessibilityIdentifier("language.\(choice.rawValue)")
            }
        }
    }
}
