import Foundation

enum FilePath {
    static func validate(_ name: String) throws {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.utf8.contains(0),
              name.utf8.count <= 255 else { throw Failure(tr("Invalid file name.")) }
    }

    static func join(_ folder: String, _ name: String) -> String {
        folder + (folder.hasSuffix("/") ? "" : "/") + name
    }

    static func parent(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
}
