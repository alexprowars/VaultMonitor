import SwiftUI

enum Palette {
    static let canvas = adaptive(0xF7F8FB, 0x15181F)
    static let toolbar = adaptive(0xECEEF3, 0x242831)
    static let sidebar = adaptive(0xE9EBF1, 0x1D212A)
    static let panel = adaptive(0xFFFFFF, 0x21252F)
    static let field = adaptive(0xF4F5F8, 0x171B23)
    static let chrome = adaptive(0xFAFAFC, 0x323742)
    static let border = adaptive(0xD6DAE2, 0x383E4A)
    static let grid = adaptive(0xE1E4EA, 0x393F4C)
    static let track = adaptive(0xDFE2E9, 0x3B4250)
    static let muted = adaptive(0x535B6B, 0xB1BBCE)
    static let symbol = adaptive(0x3F4550, 0xCCD4E3)
    static let text = adaptive(0x111520, 0xF4F6FC)
    static let green = adaptive(0x269E32, 0x50CF6A)
    static let blue = adaptive(0x1268F4, 0x539AFF)
    static let cyan = adaptive(0x41B3FF, 0x5CDAED)
    static let purple = adaptive(0x6E55BC, 0xB8A2FF)
    static let amber = adaptive(0x9B5B00, 0xF7C37A)
    static let red = adaptive(0xC93630, 0xFF8482)
    // Retain AppKit's dynamic colors so a system accent change applies to open windows.
    static let accent = Color(nsColor: .controlAccentColor)
    static let onAccent = Color(nsColor: .alternateSelectedControlTextColor)
    static let brandLight = Color(hex: 0x7B96BA)
    static let brandDark = Color(hex: 0x506689)
    static let brandDot = Color(hex: 0x577196)
    static let selection = LinearGradient(colors: [accent.mix(with: .white, by: 0.09), accent],
                                          startPoint: .top, endPoint: .bottom)

    private static func adaptive(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { style in
            let rgb = style.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16 & 255) / 255,
                           green: CGFloat(rgb >> 8 & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}

extension Color {
    init(hex: Int) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}
