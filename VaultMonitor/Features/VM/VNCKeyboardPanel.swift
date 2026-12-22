import SwiftUI

struct VNCKeyboardPanel: View {
    let viewer: VNCViewer

    var body: some View {
        GeometryReader { area in
            let metrics = Metrics(size: area.size)
            VStack(spacing: metrics.gap) {
                HStack(spacing: metrics.blockGap) {
                    HStack(spacing: metrics.gap) {
                        key(.esc, metrics)
                        ForEach(0..<3, id: \.self) { group in
                            Spacer(minLength: 0)
                            row(Array(VNCKey.functions[(group * 4)..<(group * 4 + 4)]), metrics)
                        }
                    }.frame(width: metrics.span(15))
                    row(VNCKey.controls, metrics)
                }
                HStack(spacing: metrics.blockGap) {
                    row(VNCKey.numbers, metrics)
                    row(VNCKey.upperNav, metrics)
                }
                HStack(spacing: metrics.blockGap) {
                    row(VNCKey.top, metrics)
                    row(VNCKey.lowerNav, metrics)
                }
                HStack(spacing: metrics.blockGap) {
                    row(VNCKey.home, metrics)
                    Group {
                        if viewer.keyboard.modifiers.isEmpty {
                            Color.clear
                        } else {
                            Button(tr("Send keys")) { viewer.sendModifiers() }
                                .buttonStyle(KeyStyle(width: metrics.span(3), height: metrics.height, selected: true))
                                .font(.detailLabel).lineLimit(1).minimumScaleFactor(0.75)
                                .help(tr("Send the selected modifiers together"))
                        }
                    }.frame(width: metrics.span(3), height: metrics.height)
                }
                HStack(spacing: metrics.blockGap) {
                    row(VNCKey.bottom, metrics)
                    key(.up, metrics).frame(width: metrics.span(3))
                }
                HStack(spacing: metrics.blockGap) {
                    row(VNCKey.spaceRow, metrics)
                    row(VNCKey.arrows, metrics)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.padding(.horizontal, Spacing.control).padding(.vertical, Spacing.compact)
            .background(Palette.canvas).accessibilityElement(children: .contain)
            .accessibilityLabel(tr("On-screen keyboard"))
    }

    private func row(_ keys: [VNCKey], _ metrics: Metrics) -> some View {
        HStack(spacing: metrics.gap) {
            ForEach(keys) { item in key(item, metrics) }
        }
    }

    private func key(_ item: VNCKey, _ metrics: Metrics) -> some View {
        let selected = viewer.keyboard.modifiers.contains(item)
        let label = viewer.keyboard.shifted ? item.shifted ?? item.label : item.label
        let russian = Localization.shared.selection.resolved == .ru ? item.russian : nil
        let title = metrics.title(for: item, label: label)
        return Button {
            viewer.press(item)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: metrics.compact ? 2 : 5) {
                Text(title)
                    .font(.system(size: title.count > 1 ? metrics.smallFont : metrics.font, weight: .medium))
                if let russian {
                    Text(russian).font(.system(size: metrics.smallFont, weight: .medium)).foregroundStyle(Palette.muted)
                }
            }.lineLimit(1).minimumScaleFactor(0.72)
        }.buttonStyle(KeyStyle(width: metrics.span(item.width), height: metrics.height, selected: selected))
            .accessibilityLabel(item.code == "Space" ? title : item.code)
            .accessibilityIdentifier("vnc.key." + item.code)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(item.modifier ? tr("Select modifiers, then press a key or click Send.") : item.code)
    }

    struct Metrics {
        let gap, blockGap, height, pitch: CGFloat
        let compact: Bool
        var font: CGFloat { compact ? 12 : 15 }
        var smallFont: CGFloat { compact ? 10 : 12 }

        init(size: CGSize) {
            compact = size.width < 740
            gap = compact ? 3 : 5
            blockGap = gap * 2.5
            pitch = max(1, (min(1160, size.width) - blockGap + gap * 2) / 18)
            height = max(1, (size.height - gap * 5) / 6)
        }

        func span(_ units: CGFloat) -> CGFloat { max(1, units * pitch - gap) }

        func title(for key: VNCKey, label: String) -> String {
            if key.code == "Space" { return tr("Space key") }
            guard compact else { return label }
            switch key.code {
            case "PrintScreen": return "Prt"
            case "ScrollLock": return "Scr"
            case "Pause": return "Ⅱ"
            case "Home": return "↖"
            case "End": return "↘"
            case "PageUp": return "Pg↑"
            case "PageDown": return "Pg↓"
            default: return label
            }
        }
    }

    private struct KeyStyle: ButtonStyle {
        let width, height: CGFloat
        let selected: Bool
        @State private var hovered = false

        func makeBody(configuration: Configuration) -> some View {
            let shape = RoundedRectangle(cornerRadius: height < 30 ? 4 : 7, style: .continuous)
            return configuration.label
                .padding(.horizontal, 2).frame(width: width, height: height)
                .foregroundStyle(selected ? Palette.onAccent : Palette.text)
                .background(selected ? Palette.accent : hovered ? Palette.track : Palette.chrome, in: shape)
                .overlay(shape.strokeBorder(selected ? Color.clear : Palette.border, lineWidth: 0.5))
                .opacity(configuration.isPressed ? 0.55 : 1)
                .contentShape(shape)
                .onHover { hovered = $0 }
        }
    }
}
