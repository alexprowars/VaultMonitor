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

extension EnvironmentValues {
    @Entry var useLiquidGlass = true
}

struct AppTheme: ViewModifier {
    @AppStorage("appearance") var appearance: Appearance = .system
    @AppStorage(Preferences.glassKey) private var glass = true

    func body(content: Content) -> some View {
        content.preferredColorScheme(appearance.scheme)
            .environment(\.useLiquidGlass, glass)
            .environment(\.locale, Localization.shared.selection.locale)
    }
}
