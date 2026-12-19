import Foundation

struct FileEntry: Identifiable, Sendable, Equatable {
    let path: String
    let size: UInt64
    let mode: UInt32
    let modified: Date?
    let uid, gid: UInt32?
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var directory: Bool { mode & 0o170000 == 0o040000 }
    var file: Bool { mode & 0o170000 == 0o100000 }
    var link: Bool { mode & 0o170000 == 0o120000 }
    var permissions: String { String(format: "%03o", mode & 0o777) }
    var icon: String { directory ? "folder.fill" : link ? "link" : "doc.text" }
}

struct DirectorySnapshot: Sendable {
    let path: String
    let entries: [FileEntry]
}
