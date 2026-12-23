import SwiftUI

enum PanelTabLevel {
    case primary, secondary
}

/// The same binding backs both the visible segments and the pull-down menu.
struct PanelTabs<Value: Hashable>: NSViewRepresentable {
    @Binding private var selection: Value
    private let level: PanelTabLevel
    private let label: String
    private let values: [Value]
    private let titles: [String]

    init(_ level: PanelTabLevel = .secondary, selection: Binding<Value>, values: [Value],
         label: String = tr("Category"), title: (Value) -> String) {
        _selection = selection
        self.level = level
        self.label = label
        self.values = values
        titles = values.map(title)
    }

    init(_ level: PanelTabLevel = .secondary, section: Binding<Int>, titles: [String],
         label: String = tr("Category")) where Value == Int {
        self.init(level, selection: section, values: Array(titles.indices), label: label) { titles[$0] }
    }

    init(_ level: PanelTabLevel = .secondary, selection: Binding<Bool>, titles: (String, String),
         label: String = tr("Category")) where Value == Bool {
        self.init(level, selection: selection, values: [false, true], label: label) { $0 ? titles.1 : titles.0 }
    }

    func makeNSView(context: Context) -> PanelTabControl { PanelTabControl() }

    func updateNSView(_ view: PanelTabControl, context: Context) {
        view.configure(level: level, titles: titles, selected: values.firstIndex(of: selection), label: label,
                       moreTitle: tr("More tabs"), enabled: context.environment.isEnabled) { index in
            guard values.indices.contains(index), selection != values[index] else { return }
            selection = values[index]
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PanelTabControl, context: Context) -> CGSize? {
        CGSize(width: nsView.widthThatFits(proposal.width ?? .infinity), height: LayoutMetrics.toolbarItemHeight)
    }
}

/// Allow direct keyboard access even when Full Keyboard Access is off.
/// Once open, AppKit handles navigation, type-to-select and Escape.
final class TabOverflowButton: NSPopUpButton {
    override var acceptsFirstResponder: Bool { isEnabled && !isHidden }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
           (event.charactersIgnoringModifiers == " " || event.specialKey == .carriageReturn ||
            event.specialKey == .enter || event.specialKey == .downArrow) {
            performClick(nil)
        } else {
            super.keyDown(with: event)
        }
    }
}

/// Size the real macOS controls, including bezel and segment padding. The minimum
/// reported to PanelToolbar is the active segment plus More, not the entire strip.
final class PanelTabControl: NSView {
    let segments = NSSegmentedControl()
    let more = TabOverflowButton(frame: .zero, pullsDown: true)

    private struct Option {
        let indices: [Int]
        let segmentWidth: CGFloat
        let width: CGFloat
    }

    private var titles: [String] = []
    private var level: PanelTabLevel?
    private var selected: Int?
    private var options: [Option] = []
    private var visible: [Int] = []
    private var choose: (Int) -> Void = { _ in }

    override init(frame: NSRect) {
        super.init(frame: frame)
        segments.trackingMode = .selectOne
        segments.segmentDistribution = .fit
        segments.target = self
        segments.action = #selector(selectSegment)
        addSubview(segments)
        addSubview(more)
        more.isHidden = true
    }

    required init?(coder: NSCoder) { nil }

    func configure(level: PanelTabLevel, titles: [String], selected: Int?, label: String, moreTitle: String,
                   enabled: Bool, choose: @escaping (Int) -> Void) {
        self.choose = choose
        segments.isEnabled = enabled
        more.isEnabled = enabled
        segments.setAccessibilityLabel(label)
        more.setAccessibilityLabel(moreTitle)
        more.setAccessibilityHelp(label)
        guard self.level != level || self.titles != titles || self.selected != selected ||
              more.itemArray.first?.title != moreTitle else { return }
        if self.level != level {
            self.level = level
            // AppKit reports zero intrinsic height until the first segment exists.
            segments.segmentCount = 1
            let pointSize: CGFloat = level == .primary ? 13 : 12
            for control in [segments, more] as [NSControl] {
                control.controlSize = level == .primary ? .extraLarge : .large
                control.font = .systemFont(ofSize: pointSize / scale(for: control), weight: .medium)
            }
        }
        self.titles = titles
        self.selected = selected
        more.removeAllItems()
        more.addItem(withTitle: moreTitle)
        visible = []
        measure()
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    // The native bezels are 28 or 36 pt. Fit the larger bezel to the 32 pt toolbar
    // in both axes, including its text, hit testing and overflow measurements.
    private func scale(for control: NSControl) -> CGFloat {
        let height = control.intrinsicContentSize.height
        return level == .primary && height > 0 ? LayoutMetrics.toolbarItemHeight / height : 1
    }

    private func width(of control: NSControl) -> CGFloat {
        ceil(control.intrinsicContentSize.width * scale(for: control))
    }

    private func position(_ control: NSControl, x: CGFloat, width: CGFloat) {
        let scale = scale(for: control)
        let frame = NSRect(x: x, y: 0, width: width, height: bounds.height)
        let size = NSSize(width: width / scale, height: bounds.height / scale)
        if control.frame != frame { control.frame = frame }
        if control.bounds.size != size { control.bounds.size = size }
    }

    private func measure() {
        let all = Array(titles.indices)
        let menu = width(of: more) + Spacing.compact
        let probe = NSSegmentedControl()
        probe.controlSize = segments.controlSize
        probe.font = segments.font
        probe.segmentDistribution = .fit
        options = stride(from: all.count, through: 1, by: -1).map { count in
            var indices = Array(all.prefix(count))
            if let selected, selected >= count { indices[count - 1] = selected }
            probe.segmentCount = count
            for (position, index) in indices.enumerated() {
                probe.setLabel(titles[index], forSegment: position)
            }
            let width = width(of: probe)
            return Option(indices: indices, segmentWidth: width, width: width + (count < all.count ? menu : 0))
        }
    }

    private func option(for width: CGFloat) -> Option? {
        options.first { $0.width <= width } ?? options.min { $0.width < $1.width }
    }

    func widthThatFits(_ width: CGFloat) -> CGFloat { option(for: width)?.width ?? 0 }

    override func layout() {
        super.layout()
        guard let option = option(for: bounds.width) else {
            segments.segmentCount = 0
            more.isHidden = true
            return
        }
        if visible != option.indices {
            visible = option.indices
            segments.segmentCount = visible.count
            for (position, index) in visible.enumerated() {
                segments.setLabel(titles[index], forSegment: position)
                segments.setTag(index, forSegment: position)
            }
            segments.selectedSegment = selected.flatMap { visible.firstIndex(of: $0) } ?? -1
            if more.numberOfItems > 1 {
                for index in (1..<more.numberOfItems).reversed() { more.removeItem(at: index) }
            }
            let hidden = titles.indices.filter { !visible.contains($0) }
            for index in hidden {
                let item = NSMenuItem(title: titles[index], action: #selector(selectItem(_:)), keyEquivalent: "")
                item.tag = index
                item.target = self
                more.menu?.addItem(item)
            }
            if hidden.isEmpty, window?.firstResponder === more { window?.makeFirstResponder(segments) }
            more.isHidden = hidden.isEmpty
        }
        position(segments, x: 0, width: option.segmentWidth)
        if !more.isHidden {
            let origin = option.segmentWidth + Spacing.compact
            position(more, x: origin, width: option.width - origin)
        }
    }

    @objc private func selectSegment() {
        guard segments.isEnabled, visible.indices.contains(segments.selectedSegment) else { return }
        let requested = visible[segments.selectedSegment]
        // AppKit selects first. The binding may defer or reject this request
        // while a draft is open, so only configure() commits a new selection.
        segments.selectedSegment = selected.flatMap { visible.firstIndex(of: $0) } ?? -1
        choose(requested)
    }

    @objc private func selectItem(_ item: NSMenuItem) {
        guard more.isEnabled, item.menu === more.menu, item !== more.item(at: 0) else { return }
        choose(item.tag)
    }
}

extension View {
    /// Segmented value choices inside forms, independent of section navigation.
    func panelTabStyle() -> some View {
        pickerStyle(.segmented).labelsHidden().controlSize(.large).font(.controlLabel)
            .frame(minHeight: LayoutMetrics.buttonHeight)
    }
}
