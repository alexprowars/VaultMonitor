import SwiftUI

/// Keep both groups (in particular the focused search field) mounted when
/// switching between one and two lines. Controls set their own minimum widths.
struct PanelToolbar<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        AdaptivePairLayout {
            HStack(spacing: Spacing.control, content: leading)
            HStack(spacing: Spacing.control, content: trailing)
        }
        .environment(\.commandPlacement, .toolbar)
    }
}

/// A toolbar can shrink both groups. A labeled row wraps the label first,
/// then gives a wide control a line of its own.
struct AdaptivePairLayout: Layout {
    var minimumLabelWidth: CGFloat?

    private struct Placement {
        let size: CGSize
        let first: CGRect
        let second: CGRect
    }

    private func placement(width proposed: CGFloat?, subviews: Subviews) -> Placement {
        let first = subviews[0], second = subviews[1]
        let minimum = ProposedViewSize(width: 0, height: nil)
        let left = first.sizeThatFits(minimum).width
        let right = second.sizeThatFits(minimum).width
        let gap = right == 0 && second.sizeThatFits(.unspecified).width == 0 ? 0 : Spacing.control
        let offered = proposed ?? .infinity
        let width = offered.isFinite ? max(left, right, offered) :
            first.sizeThatFits(.unspecified).width + gap + second.sizeThatFits(.unspecified).width
        let labelWidth = minimumLabelWidth.map { min($0, first.sizeThatFits(.unspecified).width) } ?? left
        let controlWidth = minimumLabelWidth == nil ? right : second.sizeThatFits(.unspecified).width
        let wraps = max(left, labelWidth) + gap + controlWidth > width
        let a = first.sizeThatFits(.init(width: wraps ? width : width - gap - controlWidth, height: nil))
        let remaining = minimumLabelWidth == nil ? max(0, width - gap - a.width) : controlWidth
        let b = second.sizeThatFits(.init(width: wraps ? width : remaining, height: nil))
        let height = wraps ? a.height + gap + b.height : max(a.height, b.height)
        return Placement(
            size: CGSize(width: width, height: height),
            first: CGRect(origin: CGPoint(x: 0, y: wraps ? 0 : (height - a.height) / 2), size: a),
            second: CGRect(origin: CGPoint(x: wraps ? 0 : width - b.width,
                                           y: wraps ? a.height + gap : (height - b.height) / 2), size: b)
        )
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        placement(width: proposal.width, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = placement(width: bounds.width, subviews: subviews)
        for (view, frame) in zip(subviews, [layout.first, layout.second]) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }
}
