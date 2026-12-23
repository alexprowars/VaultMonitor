import Foundation

/// Lives only in the creation sheet. Neither password field is kept in the session model.
struct UserDraft: Equatable {
    enum Input: Sendable { case name, password, repeated, path }
    typealias Issue = FormIssue<Input>

    var name = ""
    var password = ""
    var repeated = ""
    var createHome = false
    var path = ""
    var allowShell = true

    static func validHome(_ path: String) -> Bool {
        guard path.hasPrefix("/"), !path.utf8.contains(UInt8(ascii: ":")), path.utf8.count < 4096,
              path.rangeOfCharacter(from: .controlCharacters) == nil else { return false }
        let components = path.split(separator: "/")
        return !components.isEmpty && components.allSatisfy { $0 != "." && $0 != ".." && $0.utf8.count <= 255 }
    }

    func validate(in records: Accounts) throws {
        try Issue.check(.name) { try Accounts.checkName(name) }
        guard !records.users.contains(where: { $0.id == name }) else { throw Issue(.name, tr("This user already exists.")) }
        guard password.utf8.count <= 255, !password.contains(where: \.isNewline), !password.utf8.contains(0) else {
            throw Issue(.password, tr("Use a single-line password up to 255 bytes."))
        }
        guard password.utf8.elementsEqual(repeated.utf8) else {
            throw Issue(.repeated, tr("The passwords do not match."))
        }
        if createHome && !path.isEmpty && !Self.validHome(path) {
            throw Issue(.path, tr("Enter an absolute directory path without a colon, . or .. components."))
        }
    }

    func change(in records: Accounts) throws -> RemoteChange {
        try validate(in: records)
        let homeOptions: String
        let homeDetail: String
        if !createHome {
            // -M also overrides CREATE_HOME. Don't leave /home/name pointing at a previous user's files.
            homeOptions = "-M -d /nonexistent"
            homeDetail = tr("No home directory will be created.")
        } else if path.isEmpty {
            homeOptions = "-m"
            homeDetail = tr("The server will create the default home directory.")
        } else {
            homeOptions = "-m -d " + RemoteTool.quoted(path)
            homeDetail = tr("Home directory") + " · " + path
        }

        let shell = allowShell ? "/bin/bash" : "/usr/sbin/nologin"
        let add = "/usr/sbin/useradd \(homeOptions) -s \(shell) -- \(name)"
        let title = tr("Create user \(name)?")
        let detail = [homeDetail, allowShell ? tr("Shell access allowed (Bash).") : tr("Shell access disabled."),
                      password.isEmpty ? tr("Password login disabled.") : tr("A password will be set.")].joined(separator: "\n")
        guard !password.isEmpty else { return RemoteChange(title: title, detail: detail, command: add) }

        // Only chpasswd may read the SSH input. A failed password update leaves a real account:
        // refresh the list and report partial success without forwarding PAM output or retrying useradd.
        let command = """
        test -x /usr/sbin/chpasswd || { echo VM_CHPASSWD_MISSING >&2; exit 1; }
        \(add) </dev/null || exit $?
        /usr/sbin/chpasswd >/dev/null 2>&1 || echo VM_PASSWORD_NOT_SET
        """
        var change = RemoteChange(title: title, detail: detail, command: command, input: Data("\(name):\(password)\n".utf8))
        change.resultMessage = { [name] output in
            output.contains("VM_PASSWORD_NOT_SET") ? tr("User \(name) was created, but the password was not set. Set it on the server with passwd.") : nil
        }
        return change
    }
}
