import Foundation
import Darwin

/// Perform blocking Foundation/SFTP I/O outside the main actor. Each operation
/// owns its channel, so cancelling a transfer cannot interrupt another pane.
struct FileStore {
    private let remote: SFTP?
    private let manager = FileManager.default
    private enum Handle { case local(FileHandle), sftp(Data) }

    init(_ connection: SSHSession?) throws {
        remote = try connection.map { try SFTP($0) }
    }

    @concurrent static func perform<T: Sendable>(_ session: SSHSession?,
                     _ work: @Sendable (FileStore) throws -> T) async throws -> T {
        try Task.checkCancellation()
        return try work(FileStore(session))
    }

    func stat(_ path: String) throws -> FileEntry {
        if let remote { return try remote.stat(path) }
        var attrs = Darwin.stat()
        guard path.withCString({ lstat($0, &attrs) }) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        return FileEntry(path: path, size: UInt64(max(0, attrs.st_size)), mode: UInt32(attrs.st_mode),
                         modified: Date(timeIntervalSince1970: Double(attrs.st_mtimespec.tv_sec)),
                         uid: attrs.st_uid, gid: attrs.st_gid)
    }

    func target(_ item: FileEntry) throws -> FileEntry {
        guard item.link else { return item }
        let path = try remote?.canonical(item.path) ?? URL(filePath: item.path).resolvingSymlinksInPath().path
        let actual = try stat(path)
        guard actual.file || actual.directory else { throw Failure(tr("Cannot transfer a link or special file.")) }
        return actual
    }

    func canonicalFolder(_ path: String) throws -> String {
        if let remote { return try remote.canonical(path) }
        return URL(filePath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }

    func list(_ path: String) throws -> DirectorySnapshot {
        guard !path.isEmpty, !path.utf8.contains(0) else { throw Failure(tr("Invalid path.")) }
        if let remote {
            let folder = try remote.canonical(path)
            return try DirectorySnapshot(path: folder, entries: remote.list(folder))
        }
        let url = URL(filePath: (path as NSString).expandingTildeInPath).standardizedFileURL.resolvingSymlinksInPath()
        let folder = url.path
        let rows = try manager.contentsOfDirectory(atPath: folder).compactMap { name -> FileEntry? in
            do { return try stat(FilePath.join(folder, name)) }
            catch POSIXError.ENOENT { return nil } // An entry disappeared during enumeration.
        }
        return DirectorySnapshot(path: folder, entries: rows)
    }

    func mkdir(_ path: String) throws {
        if let remote { try remote.mkdir(path) }
        else { try manager.createDirectory(atPath: path, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]) }
    }

    func symlink(_ target: FileEntry, at path: String) throws {
        guard path.hasPrefix("/"), !path.utf8.contains(0), target.path.hasPrefix("/"),
              !target.path.utf8.contains(0), try stat(target.path) == target else { throw Failure(tr("Invalid path.")) }
        try FilePath.validate((path as NSString).lastPathComponent)
        if let remote { try remote.symlink(target.path, at: path) }
        else { try manager.createSymbolicLink(atPath: path, withDestinationPath: target.path) }
    }

    func attributes(_ item: FileEntry, uid: UInt32, gid: UInt32, mode: UInt32) throws {
        guard mode <= 0o777, uid != UInt32.max, gid != UInt32.max, item.file || item.directory,
              try stat(item.path) == item else { throw Failure(tr("The source changed while reading.")) }
        if item.uid != uid || item.gid != gid {
            if let remote { try remote.owner(item.path, uid: uid, gid: gid) }
            else if lchown(item.path, uid, gid) != 0 { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        }
        if mode != item.mode & 0o777 { try chmod(item.path, mode: mode) }
    }

    func chmod(_ path: String, mode: UInt32) throws {
        guard !(try stat(path)).link, mode <= 0o777 else { throw Failure(tr("Invalid permissions or symbolic link.")) }
        if let remote { try remote.chmod(path, mode: mode) }
        else { try manager.setAttributes([.posixPermissions: Int(mode)], ofItemAtPath: path) }
    }

    func remove(_ entry: FileEntry) throws {
        guard entry.path != "/", entry.path.hasPrefix("/") else { throw Failure(tr("Invalid path.")) }
        let current = try stat(entry.path)
        guard current.mode == entry.mode, current.modified == entry.modified, current.size == entry.size else {
            throw Failure(tr("The source changed while reading."))
        }
        if let remote { try remote.remove(entry.path, directory: entry.directory) }
        else { try manager.trashItem(at: URL(filePath: entry.path), resultingItemURL: nil) }
    }

    func move(_ source: String, to destination: String, replace: Bool = false) throws {
        if let remote { try remote.move(source, to: destination, replace: replace) }
        else if replace {
            guard Darwin.rename(source, destination) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        } else if renamex_np(source, destination, UInt32(RENAME_EXCL)) != 0 {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
    }

    private func open(_ path: String, writing: Bool) throws -> Handle {
        if let remote { return .sftp(try remote.open(path, writing: writing)) }
        let flags = (writing ? O_WRONLY | O_CREAT | O_EXCL : O_RDONLY) | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK
        let fd = Darwin.open(path, flags, 0o600)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        return .local(FileHandle(fileDescriptor: fd, closeOnDealloc: true))
    }

    private func close(_ handle: Handle) throws {
        switch handle {
        case .local(let local): try local.close()
        case .sftp(let handle): try remote!.close(handle)
        }
    }

    private func chunks(_ entry: FileEntry, _ consume: (Data, UInt64) throws -> Void) throws {
        guard entry.file, (try stat(entry.path)).file else { throw Failure(tr("Only regular files can be read.")) }
        let handle = try open(entry.path, writing: false)
        defer { try? close(handle) }
        var offset: UInt64 = 0
        while offset < entry.size {
            try Task.checkCancellation()
            let size = Int(min(32768, entry.size - offset))
            let data: Data
            switch handle {
            case .local(let file): data = try file.read(upToCount: size) ?? Data()
            case .sftp(let handle): data = try remote!.read(handle, offset: offset, count: UInt32(size))
            }
            guard !data.isEmpty else { throw Failure(tr("The source changed while reading.")) }
            try consume(data, offset)
            offset += UInt64(data.count)
        }
        let end = try stat(entry.path)
        guard end.file, end.size == entry.size, end.modified == entry.modified else { throw Failure(tr("The source changed while reading.")) }
    }

    func document(_ path: String) throws -> OpenDocument {
        let entry = try stat(path)
        guard entry.size <= OpenDocument.maxBytes else { throw Failure(tr("The editor supports text files up to 2 MB.")) }
        var bytes = Data()
        try chunks(entry) { part, _ in bytes.append(part) }
        guard !bytes.contains(0), String(data: bytes, encoding: .utf8) != nil else {
            throw Failure(tr("The editor requires a UTF-8 text file."))
        }
        return OpenDocument(path: path, original: bytes, remote: remote != nil)
    }

    /// Exclusive staging in the destination directory. Publish only after a
    /// successful close and a second check of the editor's original bytes.
    /// Return the bytes acknowledged while flushing the last SFTP writes.
    @discardableResult
    private func stage(_ path: String, mode: UInt32, expected: Data? = nil, pipelined: Bool = false,
                       checkpoint: () throws -> Void = {},
                       producer: (_ append: (Data, UInt64) throws -> UInt64) throws -> Void) throws -> UInt64 {
        let temporary = FilePath.join(FilePath.parent(path), ".vaultmonitor-\(UUID().uuidString)")
        let handle = try open(temporary, writing: true)
        var published = false
        var tail: UInt64 = 0
        defer {
            if !published {
                if let remote { try? remote.remove(temporary, directory: false) }
                else { try? manager.removeItem(atPath: temporary) }
            }
        }
        do {
            switch handle {
            case .local(let file):
                try producer { data, _ in
                    try file.write(contentsOf: data)
                    return UInt64(data.count)
                }
            case .sftp(let handle):
                tail = try remote!.writeFile(handle, pipelined: pipelined, producer: producer)
            }
        } catch { try? close(handle); throw error }
        try close(handle)
        if let expected {
            guard try document(path).original == expected else {
                throw Failure(tr("The file changed on disk. Reopen it before saving."))
            }
            let original = try stat(path)
            guard original.file, original.mode & 0o7000 == 0 else { throw Failure(tr("Cannot replace this file safely.")) }
            if let remote { try remote.restoreOwner(temporary, original: original) }
            else {
                let staged = try stat(temporary)
                guard staged.uid == original.uid, let gid = original.gid,
                      staged.gid == gid || chown(temporary, uid_t.max, gid) == 0 else {
                    throw Failure(tr("Cannot replace this file safely."))
                }
                let flags = copyfile_flags_t(COPYFILE_ACL | COPYFILE_XATTR | COPYFILE_NOFOLLOW)
                guard copyfile(path, temporary, nil, flags) == 0 else {
                    throw POSIXError(.init(rawValue: errno) ?? .EIO)
                }
            }
            try chmod(temporary, mode: original.mode & 0o777)
        } else { try chmod(temporary, mode: mode & 0o777) }
        try Task.checkCancellation()
        try checkpoint()
        try move(temporary, to: path, replace: expected != nil)
        published = true
        return tail
    }

    func save(_ path: String, data: Data, expected: Data?) throws {
        guard data.count <= OpenDocument.maxBytes, !data.contains(0) else {
            throw Failure(tr("The editor supports text files up to 2 MB."))
        }
        try stage(path, mode: 0o600, expected: expected) { append in
            for index in stride(from: 0, to: data.count, by: 32768) {
                _ = try append(data.subdata(in: index..<min(index + 32768, data.count)), UInt64(index))
            }
        }
    }

    struct Plan {
        let item: FileEntry
        let children: [Plan]
        let bytes: UInt64
    }

    /// Take one snapshot per directory for both progress and execution.
    func plan(_ item: FileEntry, depth: Int = 0, checkpoint: () throws -> Void) throws -> Plan {
        try checkpoint()
        try FilePath.validate(item.name)
        guard depth < 80, !item.link, item.directory || item.file else {
            throw Failure(tr("Cannot transfer a link or special file.") + " " + item.path)
        }
        guard item.directory else { return Plan(item: item, children: [], bytes: item.size) }
        let contents = try list(item.path)
        // Foundation can shorten /private/tmp to /tmp on macOS. Compare canonical
        // directory names, but never let a file turn into a symlink mid-transfer.
        let original = try remote == nil ? canonicalFolder(item.path) : item.path
        guard contents.path == original, try stat(item.path).directory else {
            throw Failure(tr("The source changed while reading."))
        }
        let children = try contents.entries.map { try plan($0, depth: depth + 1, checkpoint: checkpoint) }
        var total: UInt64 = 0
        for child in children {
            let (next, overflow) = total.addingReportingOverflow(child.bytes)
            guard !overflow else { throw Failure(tr("Directory is too large.")) }
            total = next
        }
        return Plan(item: item, children: children, bytes: total)
    }

    func transfer(_ item: FileEntry, to target: FileStore, folder: String, progress: (String, UInt64) -> Void) throws {
        let plan = try plan(item) { try Task.checkCancellation() }
        try copy(plan, to: target, path: FilePath.join(folder, item.name),
                 checkpoint: { try Task.checkCancellation() }, progress: progress)
    }

    func copy(_ plan: Plan, to target: FileStore, path: String, checkpoint: () throws -> Void,
              progress: (String, UInt64) -> Void) throws {
        try checkpoint()
        let item = plan.item
        if item.directory {
            guard try stat(item.path).directory else { throw Failure(tr("The source changed while reading.")) }
            try target.mkdir(path)
            for child in plan.children {
                try copy(child, to: target, path: FilePath.join(path, child.item.name), checkpoint: checkpoint, progress: progress)
            }
        } else {
            let tail = try target.stage(path, mode: item.mode & 0o700, pipelined: remote == nil, checkpoint: checkpoint) { append in
                try chunks(item) { data, offset in
                    try checkpoint()
                    let confirmed = try append(data, offset)
                    if confirmed > 0 { progress(item.name, confirmed) }
                }
                try checkpoint()
            }
            if tail > 0 { progress(item.name, tail) }
        }
    }
}
