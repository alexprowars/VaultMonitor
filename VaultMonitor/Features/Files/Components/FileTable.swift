import SwiftUI
import UniformTypeIdentifiers

private final class FileListTable: RecordTableView {
    var preview: (() -> Bool)?
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
           preview?() == true { return }
        super.keyDown(with: event)
    }
    var contextual: ((IndexSet) -> NSMenu?)?
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0 else { return nil }
        if !selectedRowIndexes.contains(row) { selectRowIndexes([row], byExtendingSelection: false) }
        return contextual?(selectedRowIndexes)
    }
}

struct FileTable: NSViewRepresentable {
    let rows: [FileEntry]
    @Binding var selection: Set<String>
    let remote: Bool
    let folder: String?
    let connection: SSHSession
    let queue: TransferQueue
    let preview: ((FileEntry) -> Void)?
    let open: (FileEntry) -> Void
    let menu: ([FileEntry]) -> NSMenu
    @Environment(\.locale) private var locale

    init(rows: [FileEntry], selection: Binding<Set<String>>, remote: Bool, folder: String?, connection: SSHSession,
         queue: TransferQueue, preview: ((FileEntry) -> Void)? = nil, open: @escaping (FileEntry) -> Void, menu: @escaping ([FileEntry]) -> NSMenu) {
        self.rows = rows
        self._selection = selection
        self.remote = remote
        self.folder = folder
        self.connection = connection
        self.queue = queue
        self.preview = preview
        self.open = open
        self.menu = menu
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = FileListTable()
        table.allowsMultipleSelection = true
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        for (i, width) in [160.0, 83.0, 59.0].enumerated() {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(String(i)))
            column.minWidth = i == 0 ? 72 : width
            column.width = width
            column.headerCell.alignment = i == 1 ? .right : .left
            column.resizingMask = i == 0 ? [.autoresizingMask, .userResizingMask] : []
            table.addTableColumn(column)
        }
        let delegate = context.coordinator
        table.dataSource = delegate
        table.delegate = delegate
        table.target = delegate
        table.doubleAction = #selector(Coordinator.activate(_:))
        table.preview = { [weak delegate, weak table] in
            guard let delegate, let table, table.numberOfSelectedRows == 1,
                  let item = delegate.items(table.selectedRowIndexes).first, item.file else { return false }
            guard let preview = delegate.owner.preview else { return false }
            preview(item)
            return true
        }
        table.contextual = { [weak delegate] indexes in
            guard let delegate else { return nil }
            return delegate.owner.menu(delegate.items(indexes))
        }
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.setDraggingSourceOperationMask(.copy, forLocal: true)
        let promised: [NSPasteboard.PasteboardType] = NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
        table.registerForDraggedTypes([.fileURL] + promised)
        return table.makeScrollView()
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? FileListTable else { return }
        let coordinator = context.coordinator
        let refresh = coordinator.first || coordinator.owner.rows != rows || coordinator.language != locale
        coordinator.owner = self
        coordinator.first = false
        coordinator.updating = true
        defer { coordinator.updating = false }
        if refresh {
            coordinator.language = locale
            for (column, title) in zip(table.tableColumns, [tr("Name"), tr("Size"), tr("Mode")]) { column.title = title }
            table.reloadData()
        }
        let positions = IndexSet(rows.indices.filter { selection.contains(rows[$0].path) })
        if table.selectedRowIndexes != positions { table.selectRowIndexes(positions, byExtendingSelection: false) }
    }

    @MainActor final class Coordinator: NSObject, NSTableViewDelegate, NSTableViewDataSource {
        var owner: FileTable
        var first = true, updating = false
        var language: Locale?
        var dragged = [FileEntry]()
        init(_ value: FileTable) { owner = value }

        func items(_ indices: IndexSet) -> [FileEntry] {
            indices.compactMap { owner.rows.indices.contains($0) ? owner.rows[$0] : nil }
        }
        @objc func activate(_ sender: NSTableView) {
            if owner.rows.indices.contains(sender.clickedRow) { owner.open(owner.rows[sender.clickedRow]) }
        }
        func numberOfRows(in tableView: NSTableView) -> Int { owner.rows.count }
        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updating, let table = notification.object as? NSTableView else { return }
            owner.selection = Set(items(table.selectedRowIndexes).map(\.path))
        }
        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            RecordTableRow()
        }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let column, owner.rows.indices.contains(row) else { return nil }
            let item = owner.rows[row], name = column.identifier.rawValue == "0"
            let cell: NSTableCellView
            if let existing = tableView.makeView(withIdentifier: column.identifier, owner: self) as? NSTableCellView {
                cell = existing
            } else {
                cell = NSTableCellView()
                cell.identifier = column.identifier
                let field = NSTextField(labelWithString: "")
                field.font = name ? .systemFont(ofSize: 13, weight: .medium) : .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
                field.alignment = column.headerCell.alignment
                field.lineBreakMode = .byTruncatingMiddle
                field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                field.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(field)
                cell.textField = field
                NSLayoutConstraint.activate([
                    field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: name ? Spacing.row + 16 + Spacing.small : Spacing.small),
                    field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -Spacing.small),
                    field.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
                ])
                if name {
                    let icon = NSImageView()
                    icon.translatesAutoresizingMaskIntoConstraints = false
                    cell.addSubview(icon)
                    cell.imageView = icon
                    NSLayoutConstraint.activate([icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: Spacing.row),
                        icon.widthAnchor.constraint(equalToConstant: 16), icon.heightAnchor.constraint(equalToConstant: 16),
                        icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
                }
            }
            if name {
                cell.imageView?.image = NSImage(systemSymbolName: item.icon, accessibilityDescription: nil)
                cell.imageView?.contentTintColor = item.directory ? .controlAccentColor : .secondaryLabelColor
                cell.textField?.stringValue = item.name
                cell.toolTip = item.path
            } else {
                cell.textField?.stringValue = column.identifier.rawValue == "1" ?
                    (item.directory ? "—" : Format.bytes(Double(item.size))) : item.permissions
            }
            return cell
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            let item = owner.rows[row]
            guard item.file || item.directory else { return nil }
            if !owner.remote { return NSURL(fileURLWithPath: item.path, isDirectory: item.directory) }
            return FinderExport(item, session: owner.connection, queue: owner.queue).provider()
        }
        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint,
                       forRowIndexes rowIndexes: IndexSet) {
            dragged = items(rowIndexes).filter { $0.directory || $0.file }
        }
        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint,
                       operation: NSDragOperation) { dragged = [] }
        private func origin(_ info: NSDraggingInfo) -> Coordinator? {
            (info.draggingSource as? NSTableView)?.dataSource as? Coordinator
        }
        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                       proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
            guard owner.folder != nil, !owner.remote || !owner.connection.profile.readOnly else { return [] }
            if let start = origin(info) {
                guard start !== self, start.owner.queue === owner.queue, !start.dragged.isEmpty else { return [] }
            } else if info.draggingPasteboard.types?.contains(.fileURL) != true { return [] }
            let folder = op == .on && owner.rows.indices.contains(row) && owner.rows[row].directory
            tableView.setDropRow(folder ? row : -1, dropOperation: .on)
            return .copy
        }
        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                       dropOperation op: NSTableView.DropOperation) -> Bool {
            guard let root = owner.folder else { return false }
            let folder = op == .on && owner.rows.indices.contains(row) && owner.rows[row].directory ? owner.rows[row].path : root
            return enqueue(from: origin(info), pasteboard: info.draggingPasteboard, folder: folder)
        }
        func enqueue(from start: Coordinator?, pasteboard: NSPasteboard, folder: String) -> Bool {
            guard !owner.remote || !owner.connection.profile.readOnly else { return false }
            let paths: [String], fromServer: Bool
            if let start {
                guard start !== self, start.owner.queue === owner.queue else { return false }
                fromServer = start.owner.remote
                paths = start.dragged.map(\.path)
            } else {
                fromServer = false
                let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
                paths = (urls ?? []).filter(\.isFileURL).map(\.path)
            }
            for path in paths {
                let target = FilePath.join(folder, (path as NSString).lastPathComponent)
                owner.queue.enqueue(TransferRequest(source: path, destination: target, fromServer: fromServer, toServer: owner.remote),
                                    session: owner.connection)
            }
            return !paths.isEmpty
        }
    }
}
