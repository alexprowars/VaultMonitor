import Foundation

extension Feed where Value == Accounts {
    func loadAccounts(on connection: SSHSession) async {
        await poll { try await Accounts(connection.read(Accounts.command)) }
    }
}

extension FileBrowser {
    func setAccess(_ item: FileEntry, uid: UInt32, gid: UInt32, mode: UInt32, session: SSHSession?, access: AppLock,
                   onSaved: @escaping @MainActor () -> Void = {}) {
        run(tr("Owner and permissions")) {
            if let session {
                try session.requireWrite()
                try await access.verifyChange(tr("Owner and permissions") + " · " + item.path)
            }
            try await FileStore.perform(session) { try $0.attributes(item, uid: uid, gid: gid, mode: mode) }
            try Task.checkCancellation()
            onSaved()
        }
    }
}
