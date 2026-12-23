import SwiftUI

enum CommandPlacement {
    case standard, toolbar, row, field

    var size: CGFloat {
        switch self {
        case .standard: LayoutMetrics.iconButtonSize
        case .toolbar: LayoutMetrics.toolbarItemHeight
        case .row: LayoutMetrics.rowActionSize
        case .field: LayoutMetrics.fieldHeight
        }
    }
}

extension EnvironmentValues {
    @Entry var commandPlacement: CommandPlacement = .standard
}

extension View {
    func commandIcon(size: CGFloat, hovered: Bool) -> some View {
        frame(width: size, height: size)
            .contentShape(Rectangle())
            .foregroundStyle(hovered ? Palette.text : Palette.muted)
            .background(Palette.text.opacity(hovered ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 7))
    }
}

struct CommandDivider: View {
    var body: some View {
        Divider().frame(height: 16).accessibilityHidden(true)
    }
}

struct CreateButton: View {
    let title: String
    let primary: Bool
    let action: () -> Void

    init(_ title: String, primary: Bool = true, action: @escaping () -> Void) {
        self.title = title
        self.primary = primary
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "plus")
        }.buttonStyle(ActionStyle(primary: primary)).fixedSize()
    }
}

struct ActionStyle: ButtonStyle {
    var primary = false
    var destructive = false
    @Environment(\.commandPlacement) private var placement
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.controlLabel).lineLimit(1)
            .padding(.horizontal, placement == .row ? Spacing.control : 13)
            .frame(height: placement == .standard ? LayoutMetrics.buttonHeight : placement.size)
            .foregroundStyle(primary ? Palette.onAccent : destructive ? Palette.red : Palette.text)
            .background(primary ? Palette.accent : hovered ? Palette.track : Palette.chrome,
                        in: RoundedRectangle(cornerRadius: LayoutMetrics.buttonRadius))
            .overlay(RoundedRectangle(cornerRadius: LayoutMetrics.buttonRadius).strokeBorder(primary ? .clear : Palette.border))
            .brightness(primary && hovered ? 0.06 : 0)
            .opacity(enabled ? configuration.isPressed ? 0.6 : 1 : 0.4)
            .onHover { hovered = $0 }
    }
}

struct IconButton: View {
    let symbol: String
    let label: String
    let size: CGFloat?
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.commandPlacement) private var placement

    init(_ symbol: String, _ label: String, subject: String? = nil, size: CGFloat? = nil, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = subject.map { label + " · " + $0 } ?? label
        self.size = size
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.smallSymbol)
                .commandIcon(size: size ?? placement.size, hovered: hovered && enabled)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }.help(label).accessibilityLabel(label).opacity(enabled ? 1 : 0.35)
    }
}
