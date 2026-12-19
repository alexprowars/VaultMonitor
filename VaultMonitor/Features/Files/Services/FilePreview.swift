import SwiftUI
import QuickLook
import UniformTypeIdentifiers

final class FilePreview: Sendable {
    let url: URL
    private let folder: URL?

    init(url: URL, folder: URL? = nil) { self.url = url; self.folder = folder }
    deinit { if let folder { try? FileManager.default.removeItem(at: folder) } }

    static func prepare(_ item: FileEntry, session: SSHSession?) async throws -> FilePreview {
        try await FileStore.perform(session) { store in
            let file = try store.stat(item.path)
            guard file.file else { throw Failure(tr("Only regular files can be read.")) }
            guard session != nil else { return FilePreview(url: URL(filePath: file.path)) }
            guard file.size <= 64 * 1024 * 1024 else { throw Failure(tr("For files over 64 MB, download a copy first.")) }
            let folder = URL.temporaryDirectory.appending(path: "VMPreview-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            let preview = FilePreview(url: folder.appending(component: file.name), folder: folder)
            let mac = try FileStore(nil)
            try store.transfer(file, to: mac, folder: folder.path) { _,_ in }
            try mac.chmod(preview.url.path, mode: 0o400)
            return preview
        }
    }
}
