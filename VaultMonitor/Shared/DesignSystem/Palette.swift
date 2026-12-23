import SwiftUI

enum Palette {
    static let canvas = Color(nsColor: .windowBackgroundColor)
    static let field = Color(nsColor: .textBackgroundColor)
    static let text = Color(nsColor: .labelColor)
    static let muted = Color(nsColor: .secondaryLabelColor)
    static let symbol = Color(nsColor: .controlTextColor)
    static let border = Color(nsColor: .separatorColor)
    static let grid = border.opacity(0.65)
    static let chrome = Color(nsColor: .secondarySystemFill)
    static let track = Color(nsColor: .systemFill)

    // Keep grouped surfaces opaque, including the inspector when it overlays a table.
    static let panel = canvas.mix(with: Color(nsColor: .textColor), by: 0.03, in: .device)
    static let sidebar = Color(Adaptive(light: panel, dark: canvas.mix(with: .black, by: 1 / 3, in: .device)))
    private static let highlight = Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
    static let selection = Color(Adaptive(light: highlight.opacity(0.85), dark: highlight.opacity(0.62)))

    static let accent = Color(nsColor: .controlAccentColor)
    static let onAccent = Color(nsColor: .alternateSelectedControlTextColor)
    static let green = legible(.systemGreen, darkenBy: 0.41)
    static let yellow = legible(.systemYellow, darkenBy: 0.30)
    static let blue = Color(nsColor: .systemBlue)
    static let cyan = legible(.systemCyan, darkenBy: 0.41)
    static let purple = Color(nsColor: .systemPurple)
    static let red = Color(nsColor: .systemRed)
    static let amber = legible(.systemOrange, darkenBy: 0.36)

    // The series colors also carry small values and symbols on light table surfaces.
    private static func legible(_ system: NSColor, darkenBy fraction: Double) -> Color {
        let color = Color(nsColor: system)
        return Color(Adaptive(light: color.mix(with: .black, by: fraction, in: .device), dark: color))
    }

    // Chart series keep their identity when the user changes the control accent.
    enum Chart {
        static let cpu = Palette.blue
        static let memory = Palette.purple
        static let disk = Palette.amber
        static let diskWrite = Palette.red
        static let network = Color(nsColor: .systemTeal)
        static let received = Palette.green
        static let sent = Palette.cyan
        static let gpu = Palette.blue
        static let requests = Palette.blue
    }

    private struct Adaptive: ShapeStyle, Hashable {
        let light: Color
        let dark: Color

        func resolve(in environment: EnvironmentValues) -> Color.Resolved {
            (environment.colorScheme == .dark ? dark : light).resolve(in: environment)
        }
    }
}
