import Foundation

extension Feed where Value == SMBCheck {
    func checkAccess(on connection: SSHSession, info: SambaInventory, share: SambaShare, user: String) async {
        await poll {
            try await SambaRequest(action: "check", revision: info.revision, name: share.name, user: user).read(SMBCheck.self, on: connection)
        }
    }
}

extension Feed where Value == SMBACL {
    func loadACL(on connection: SSHSession, info: SambaInventory, share: SambaShare) async {
        await poll {
            try await SambaRequest(action: "acl", revision: info.revision, name: share.name).read(SMBACL.self, on: connection)
        }
    }
}

extension Feed where Value == [MacBackup] {
    func loadBackups(on connection: SSHSession, info: SambaInventory, share: SambaShare) async {
        await poll {
            try await SambaRequest(action: "backups", revision: info.revision, name: share.name).read([MacBackup].self, on: connection)
        }
    }
}

extension Feed where Value == UInt64 {
    func measureUsage(on connection: SSHSession, info: SambaInventory, share: SambaShare) async {
        await poll {
            try await SambaRequest(action: "usage", revision: info.revision, name: share.name).read(UInt64.self, on: connection)
        }
    }
}
