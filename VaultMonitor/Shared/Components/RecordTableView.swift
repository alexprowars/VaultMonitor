import AppKit

/// Use the shared list appearance while preserving AppKit file selection and drag and drop.
class RecordTableView: NSTableView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        style = .plain
        usesAlternatingRowBackgroundColors = false
        backgroundColor = .clear
        rowSizeStyle = .custom
        usesAutomaticRowHeights = false
        rowHeight = LayoutMetrics.rowHeight
        intercellSpacing = .zero
        allowsColumnReordering = false
        headerView = RecordHeader(frame: NSRect(x: 0, y: 0, width: 0, height: LayoutMetrics.tableHeaderHeight))
    }

    required init?(coder: NSCoder) { nil }

    func makeScrollView() -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.documentView = self
        return scroll
    }
}

private final class RecordHeader: NSTableHeaderView {
    override func draw(_ dirtyRect: NSRect) {
        guard let table = tableView else { return }
        NSColor.tertiarySystemFill.setFill()
        bounds.fill()
        for (index, column) in table.tableColumns.enumerated() {
            let frame = headerRect(ofColumn: index)
            guard frame.intersects(dirtyRect) else { continue }
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            paragraph.alignment = column.headerCell.alignment
            let title = NSAttributedString(string: column.title, attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: paragraph
            ])
            let height = ceil(title.size().height)
            let rect = frame.insetBy(dx: index == 0 ? Spacing.row : Spacing.small, dy: (frame.height - height) / 2)
            title.draw(in: rect)
        }
    }
}

final class RecordTableRow: NSTableRowView {
    private var hovered = false { didSet { needsDisplay = true } }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInActiveApp],
                                       owner: self))
    }

    required init?(coder: NSCoder) { nil }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func drawBackground(in dirtyRect: NSRect) {
        if hovered && !isSelected {
            NSColor.tertiarySystemFill.setFill()
            bounds.fill()
        }
        guard let table = superview as? NSTableView, table.row(for: self) < table.numberOfRows - 1 else { return }
        let pixel = 1 / (window?.backingScaleFactor ?? 1)
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: bounds.maxY - pixel, width: bounds.width, height: pixel).fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.controlAccentColor.withAlphaComponent(0.14).setFill()
        bounds.fill()
        NSColor.controlAccentColor.setFill()
        let marker = NSRect(x: 2, y: Spacing.tight, width: 3, height: bounds.height - 2 * Spacing.tight)
        NSBezierPath(roundedRect: marker, xRadius: 1.5, yRadius: 1.5).fill()
    }
}
