import SwiftUI

struct AppearanceSettings: View {
    @AppStorage("appearance") private var theme: Appearance = .system

    var body: some View {
        SettingsGroup(title: tr("Theme"), detail: tr("Choose the look of VaultMonitor or follow your Mac’s appearance.")) {
            HStack(spacing: 11) {
                ForEach(Appearance.allCases) { mode in
                    Button { theme = mode } label: {
                        VStack(spacing: Spacing.control) {
                            ZStack {
                                ThemeSample(dark: mode == .dark)
                                if mode == .system {
                                    ThemeSample(dark: true).mask(HStack(spacing: 0) { Color.clear; Color.black })
                                }
                            }.frame(height: 78).clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(mode == theme ? Palette.accent : Palette.border, lineWidth: mode == theme ? 2 : 1))
                            Label(mode.title, systemImage: mode.icon)
                                .foregroundStyle(mode == theme ? Palette.accent : Palette.text)
                        }
                    }.buttonStyle(.plain).accessibilityAddTraits(mode == theme ? .isSelected : [])
                }
            }
        }
    }
}
