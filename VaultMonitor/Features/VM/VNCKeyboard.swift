import Foundation

/// A normal RFB keysym and the physical key used by QEMU's extended input.
struct VNCKey: Hashable, Identifiable, Sendable {
    let code: String
    let label: String
    let symbol: Int
    let shifted: String?
    let russian: String?
    let width: CGFloat
    let modifier: Bool
    var id: String { code }

    init(_ code: String, _ label: String, _ symbol: Int, width: CGFloat = 1, modifier: Bool = false,
         shifted: String? = nil, russian: String? = nil) {
        self.code = code
        self.label = label
        self.symbol = symbol
        self.width = width
        self.modifier = modifier
        self.shifted = shifted
        self.russian = russian
    }

    private static func printable(_ code: String, _ value: Character, _ shift: Character, _ russian: Character? = nil) -> Self {
        Self(code, String(value).uppercased(), Int(value.asciiValue!), shifted: String(shift), russian: russian.map(String.init))
    }

    private static func letters(_ latin: String, _ russian: String) -> [Self] {
        zip(latin, russian).map { letter, hint in
            let upper = letter.uppercased()
            return printable("Key" + upper, letter, Character(upper), hint)
        }
    }

    static let esc = Self("Escape", "Esc", 0xff1b)
    static let functions = (1...12).map { Self("F\($0)", "F\($0)", 0xffbd + $0) }
    static let ctrl = Self("ControlLeft", "Ctrl", 0xffe3, width: 1.4, modifier: true)
    static let alt = Self("AltLeft", "Alt", 0xffe9, width: 1.2, modifier: true)
    static let delete = Self("Delete", "Del", 0xffff)

    // Fifteen units for the main block, three more for navigation.
    static let numbers: [Self] = [printable("Backquote", "\u{60}", "~", "Ё")]
        + zip("1234567890", "!@#$%^&*()").map { printable("Digit\($0)", $0, $1) }
        + [printable("Minus", "-", "_"), printable("Equal", "=", "+"), Self("Backspace", "⌫", 0xff08, width: 2)]
    static let top: [Self] = [Self("Tab", "⇥", 0xff09, width: 1.5)]
        + letters("qwertyuiop", "ЙЦУКЕНГШЩЗ")
        + [printable("BracketLeft", "[", "{", "Х"), printable("BracketRight", "]", "}", "Ъ"),
           Self("Backslash", "\\", 92, width: 1.5, shifted: "|")]
    static let home: [Self] = [Self("CapsLock", "Caps", 0xffe5, width: 1.75)]
        + letters("asdfghjkl", "ФЫВАПРОЛД")
        + [printable("Semicolon", ";", ":", "Ж"), printable("Quote", "'", "\"", "Э"),
           Self("Enter", "Enter", 0xff0d, width: 2.25)]
    static let bottom: [Self] = [Self("ShiftLeft", "Shift", 0xffe1, width: 2.25, modifier: true)]
        + letters("zxcvbnm", "ЯЧСМИТЬ")
        + [printable("Comma", ",", "<", "Б"), printable("Period", ".", ">", "Ю"), printable("Slash", "/", "?"),
           Self("ShiftRight", "Shift", 0xffe2, width: 2.75, modifier: true)]
    static let spaceRow: [Self] = [ctrl, Self("MetaLeft", "Super", 0xffeb, width: 1.4, modifier: true), alt,
        Self("Space", "Space", 0x20, width: 6), Self("AltRight", "AltGr", 0xffea, width: 1.3, modifier: true),
        Self("MetaRight", "Super", 0xffec, width: 1.3, modifier: true),
        Self("ContextMenu", "☰", 0xff67), Self("ControlRight", "Ctrl", 0xffe4, width: 1.4, modifier: true)]
    static let controls = [Self("PrintScreen", "PrtSc", 0xff61), Self("ScrollLock", "ScrLk", 0xff14), Self("Pause", "Pause", 0xff13)]
    static let upperNav = [Self("Insert", "Ins", 0xff63), Self("Home", "Home", 0xff50), Self("PageUp", "PgUp", 0xff55)]
    static let lowerNav = [delete, Self("End", "End", 0xff57), Self("PageDown", "PgDn", 0xff56)]
    static let up = Self("ArrowUp", "↑", 0xff52)
    static let arrows = [Self("ArrowLeft", "←", 0xff51), Self("ArrowDown", "↓", 0xff54), Self("ArrowRight", "→", 0xff53)]
}

/// Modifiers remain local until a whole chord is ready. An interrupted or
/// abandoned selection therefore cannot leave a modifier held in the guest.
struct VNCKeyboard {
    private(set) var modifiers: [VNCKey] = []
    var shifted: Bool { modifiers.contains { $0.code.hasPrefix("Shift") } }

    struct Stroke: Equatable {
        let code: String
        let symbol: Int
    }

    mutating func press(_ key: VNCKey) -> [Stroke] {
        if key.modifier {
            if let index = modifiers.firstIndex(of: key) { modifiers.remove(at: index) }
            else { modifiers.append(key) }
            return []
        }
        let symbol = shifted ? key.shifted?.utf8.first.map(Int.init) ?? key.symbol : key.symbol
        return takeModifiers() + [Stroke(code: key.code, symbol: symbol)]
    }

    mutating func takeModifiers() -> [Stroke] {
        defer { modifiers = [] }
        return modifiers.map { Stroke(code: $0.code, symbol: $0.symbol) }
    }
}
