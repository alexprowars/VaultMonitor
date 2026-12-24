import AppKit
import Observation
import UniformTypeIdentifiers

@MainActor
enum EditorApplication {
    static let key = "externalEditor"
    static let edits = URL.applicationSupportDirectory.appending(path: "VaultMonitor/Edits")
    static var fallback: URL { URL(filePath: "/System/Applications/TextEdit.app") }
    static func url(_ path: String) -> URL { path.isEmpty ? fallback : URL(filePath: path) }
    static func choose() async -> URL? {
        let picker = NSOpenPanel()
        picker.directoryURL = URL(filePath: "/Applications")
        picker.allowedContentTypes = [.applicationBundle]
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        picker.prompt = tr("Choose editor")
        return await picker.begin() == .OK ? picker.url : nil
    }
    static func open(_ file: URL, using application: URL) async throws {
        let config = NSWorkspace.OpenConfiguration()
        config.addsToRecentItems = false
        _ = try await NSWorkspace.shared.open([file], withApplicationAt: application, configuration: config)
    }
}

/// Watch the path, not the inode. Many editors replace the entire file on save.
/// Wait for two matching reads before uploading and serialize writes per document.
@MainActor @Observable
final class ExternalDocument: Identifiable {
    let path: String
    let url: URL
    let id = UUID()
    private var base: Data
    private var candidate: Data?
    private var monitor: Task<Void, Never>?
    private(set) var uploading = false
    private(set) var lastSent: Date?
    private(set) var error: String?

    init(_ doc: OpenDocument, root: URL = EditorApplication.edits) throws {
        path = doc.path
        base = doc.original
        try FilePath.validate(doc.name)
        let dir = root.appending(component: UUID().uuidString)
        url = dir.appending(component: doc.name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileStore(nil).save(url.path, data: doc.original, expected: nil)
    }

    func watch(_ connection: SSHSession, access: AppLock, onSave: @escaping () -> Void) {
        monitor?.cancel()
        error = nil
        candidate = nil
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .milliseconds(750))
                    guard let self, connection.connected else { return }
                    if access.locked { continue }
                    if try await self.check(connection, access: access) { onSave() }
                } catch {
                    if !Task.isCancelled { self?.error = error.localizedDescription }
                    return
                }
            }
        }
    }

    func check(_ connection: SSHSession, access: AppLock) async throws -> Bool {
        let local = url.path
        let bytes = try await FileStore.perform(nil) { try $0.document(local).original }
        try Task.checkCancellation()
        guard bytes != base, !access.locked else { candidate = nil; return false }
        guard candidate == bytes else { candidate = bytes; return false }
        let expected = base, serverPath = path
        uploading = true
        defer { uploading = false }
        try connection.requireWrite()
        try await access.verifyChange(tr("Save") + " · " + path)
        try Task.checkCancellation()
        try await FileStore.perform(connection) { store in
            try store.save(serverPath, data: bytes, expected: expected)
        }
        base = bytes
        candidate = nil
        lastSent = Date()
        return true
    }

    /// Keep a recovery copy on conflicts, interrupted writes or pending local changes.
    @discardableResult func stop() -> Bool {
        monitor?.cancel()
        monitor = nil
        guard !uploading, error == nil, (try? FileStore(nil).document(url.path).original) == base else { return false }
        do {
            try FileManager.default.removeItem(at: url)
            _ = rmdir(url.deletingLastPathComponent().path)
            return true
        } catch { return false }
    }
}
