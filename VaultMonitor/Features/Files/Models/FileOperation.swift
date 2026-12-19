import Foundation

enum FileOperation: Sendable {
    case file, folder, rename, symlink, remove, zip, gzip, extract
    var archive: FileArchive? {
        switch self {
        case .zip: .zip
        case .gzip: .gzip
        case .extract: .extract
        default: nil
        }
    }
    var title: String {
        switch self {
        case .file: tr("New file")
        case .folder: tr("New folder")
        case .rename: tr("Rename")
        case .symlink: tr("Create symbolic link")
        case .remove: tr("Delete")
        case .zip: tr("Create ZIP")
        case .gzip: tr("Create TAR.GZ")
        case .extract: tr("Extract into folder")
        }
    }

    func process(_ items: [FileEntry], name: String, folder: String, session: SSHSession?) async throws -> OpenDocument? {
        if let archive {
            try await archive.process(items, name: name, session: session)
            return nil
        }
        return try await FileStore.perform(session) { store -> OpenDocument? in
            if self != .remove && self != .symlink { try FilePath.validate(name) }
            let dest = FilePath.join(folder, name)
            switch self {
            case .zip, .gzip, .extract: break
            case .folder: try store.mkdir(dest)
            case .file:
                try store.save(dest, data: Data(), expected: nil)
                return try store.document(dest)
            case .rename: if let item = items.first { try store.move(item.path, to: dest) }
            case .symlink:
                if !name.hasPrefix("/") { try FilePath.validate(name) }
                if let item = items.first { try store.symlink(item, at: name.hasPrefix("/") ? name : dest) }
            case .remove:
                for item in items { try Task.checkCancellation(); try store.remove(item) }
            }
            return nil
        }
    }
}
