import Foundation

extension FileBrowser {
    func togglePreview(_ item: FileEntry, session: SSHSession?, canPresent: @escaping @MainActor () -> Bool) {
        if self.preview != nil { self.preview = nil; return }
        run(tr("Quick Look")) {
            let prepared = try await FilePreview.prepare(item, session: session)
            try Task.checkCancellation()
            guard canPresent() else { return }
            self.preview = prepared
        }
    }

    func openExternal(_ item: FileEntry, application: URL, session: SSHSession?, access: AppLock,
                      isCurrent: @escaping @MainActor () -> Bool) {
        run(tr("Opening…")) {
            guard let connection = session else {
                try await EditorApplication.open(URL(filePath: item.path), using: application)
                return
            }
            try connection.requireWrite()
            if let existing = self.external.first(where: { $0.path == item.path }) {
                try await EditorApplication.open(existing.url, using: application)
                return
            }
            let doc = try await FileStore.perform(connection) { try $0.document(item.path) }
            try Task.checkCancellation()
            guard isCurrent(), !access.locked else { return }
            let edit = try ExternalDocument(doc)
            do {
                try await EditorApplication.open(edit.url, using: application)
                try Task.checkCancellation()
            } catch { edit.stop(); throw error }
            self.external.append(edit)
            self.monitor(edit, on: connection, access: access)
        }
    }

    func open(_ item: FileEntry, in tab: FolderTab, session: SSHSession?) {
        if item.directory { tab.navigate(item.path); return }
        run(tr("Opening…")) {
            let target = item.link ? try await FileStore.perform(session) { try $0.target(item) } : item
            if target.directory { tab.navigate(target.path); return }
            let doc = try await FileStore.perform(session) { try $0.document(target.path) }
            try Task.checkCancellation()
            self.editor = DocumentDraft(doc)
        }
    }

    func send(_ items: [FileEntry], into folder: String, move: Bool, remote: Bool, connection: SSHSession, access: AppLock) {
        if !move {
            for item in items {
                transfers.enqueue(TransferRequest(source: item.path, destination: FilePath.join(folder, item.name),
                                                   fromServer: remote, toServer: remote), session: connection)
            }
            return
        }
        run(tr("Move to tab")) {
            if remote {
                try connection.requireWrite()
                try await access.verifyChange(tr("Move to tab") + " · " + connection.server.name)
            }
            try await FileStore.perform(remote ? connection : nil) { store in
                for item in items {
                    try Task.checkCancellation()
                    guard !item.directory || (folder != item.path && !folder.hasPrefix(item.path + "/")) else {
                        throw Failure(tr("A folder cannot contain a copy of itself."))
                    }
                    try store.move(item.path, to: FilePath.join(folder, item.name))
                }
            }
        }
    }

    func perform(_ operation: FileOperation, items: [FileEntry], name: String, folder: String, session: SSHSession?, access: AppLock? = nil,
                 onSuccess: (@MainActor (OpenDocument?) -> Void)? = nil) {
        run(operation.title) {
            if let session {
                try session.requireWrite()
                if operation == .remove || operation == .rename {
                    guard let access else { throw Failure(tr("Unavailable")) }
                    try await access.verifyChange(operation.title + " · " + session.server.name)
                }
            }
            let doc = try await operation.process(items, name: name, folder: folder, session: session)
            try Task.checkCancellation()
            if let onSuccess { onSuccess(doc) }
            else if let doc { self.editor = DocumentDraft(doc) }
        }
    }
}
