import SwiftUI

enum Appearance: String, CaseIterable, Identifiable {
    case light, dark, system
    var id: String { rawValue }
    var title: String {
        switch self {
        case .light: tr("Light")
        case .dark: tr("Dark")
        case .system: tr("System Default")
        }
    }
    var icon: String {
        switch self {
        case .light: "sun.max"
        case .dark: "moon"
        case .system: "circle.lefthalf.filled"
        }
    }
    var scheme: ColorScheme? {
        switch self {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

struct AppTheme: ViewModifier {
    @AppStorage("appearance") var appearance: Appearance = .system

    func body(content: Content) -> some View {
        content.preferredColorScheme(appearance.scheme).tint(Palette.blue)
            .environment(\.locale, Localization.shared.selection.locale)
    }
}
