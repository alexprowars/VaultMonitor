import Foundation

enum FileArchive: String, Sendable {
    case zip, gzip, extract

    static func supports(_ path: String) -> Bool {
        [".zip", ".tar", ".tar.gz", ".tgz", ".tar.bz2", ".tar.xz"].contains { path.lowercased().hasSuffix($0) }
    }

    func suggested(_ items: [FileEntry]) -> String {
        let base = items.count == 1 ? items[0].name : "Archive"
        switch self {
        case .zip: return base + ".zip"
        case .gzip: return base + ".tar.gz"
        case .extract:
            let short = (base as NSString).deletingPathExtension
            return short.lowercased().hasSuffix(".tar") ? (short as NSString).deletingPathExtension : short
        }
    }

    func process(_ items: [FileEntry], name: String, session: SSHSession?) async throws {
        try FilePath.validate(name)
        guard let first = items.first, !items.contains(where: { $0.link || !($0.directory || $0.file) }),
              self != .extract || (items.count == 1 && first.file && Self.supports(first.name)) else {
            throw Failure(tr("Unsupported archive or file type."))
        }
        let folder = FilePath.parent(first.path)
        for item in items {
            try FilePath.validate(item.name)
            guard FilePath.parent(item.path) == folder else { throw Failure(tr("Invalid path.")) }
        }
        if let session {
            let input = try JSONSerialization.data(withJSONObject: [
                "mode": rawValue, "folder": folder, "output": name, "names": items.map(\.name)
            ])
            _ = try await session.execute(RemoteTool.python(.archive), timeout: 1800, input: input)
            return
        }
        let stage = FilePath.join(folder, ".vaultmonitor-archive-" + UUID().uuidString)
        let destination = FilePath.join(folder, name)
        try FileManager.default.createDirectory(atPath: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(atPath: stage) }
        let target: String
        let args: [String]
        if self == .extract {
            target = stage
            args = ["-xkf", first.path, "--no-same-owner", "--no-same-permissions", "-C", stage]
        } else {
            target = stage + "/package"
            try await FileStore.perform(nil) { store in
                for item in items { _ = try store.plan(item) { try Task.checkCancellation() } }
            }
            args = (self == .zip ? ["-c", "--format=zip", "-f"] : ["-czf"]) +
                    [target, "-C", folder] + items.map { "./" + $0.name }
        }
        _ = try await Command("/usr/bin/tar", args, environment: ["COPYFILE_DISABLE": "1"]).result(timeout: 1800).checked()
        try await FileStore.perform(nil) { store in
            if self == .extract {
                _ = try store.plan(store.stat(stage)) { try Task.checkCancellation() }
            }
            try store.move(target, to: destination)
        }
    }
}
