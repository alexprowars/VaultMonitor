import XCTest
@testable import VaultMonitor

final class UsersTests: XCTestCase {
    private func accounts(extra: String = "") throws -> Accounts {
        try Accounts("admin\nadmin:1000:1000::/home/admin:/bin/bash\n" + extra + "---groups---\nadmin:1000:\n")
    }

    func testHomePasswordAndShellAreIndependent() throws {
        let data = try accounts()
        let secret = "  demo:'\"$() пароль  "
        for (create, path, options) in [(false, "/ignored", "-M -d /nonexistent"), (true, "", "-m"),
                                        (true, "/srv/one's files", "-m -d '/srv/one'\\''s files'")] {
            for allowShell in [true, false] {
                for password in ["", secret] {
                    let draft = UserDraft(name: "backup", password: password, repeated: password,
                                          createHome: create, path: path, allowShell: allowShell)
                    let change = try draft.change(in: data)
                    let shell = allowShell ? "/bin/bash" : "/usr/sbin/nologin"
                    let add = "/usr/sbin/useradd \(options) -s \(shell) -- backup"
                    XCTAssertTrue(change.command.contains(add))
                    XCTAssertFalse((change.title + change.detail + change.command).contains(secret))
                    XCTAssertFalse((change.detail + change.command).contains("/ignored"))
                    if password.isEmpty {
                        XCTAssertNil(change.input)
                        XCTAssertEqual(change.command, add)
                    } else {
                        XCTAssertEqual(change.input, Data("backup:\(secret)\n".utf8))
                        XCTAssertTrue(change.command.contains("chpasswd"))
                        XCTAssertTrue(change.command.contains(add + " </dev/null"))
                    }
                }
            }
        }
        let plain = try UserDraft(name: "test").change(in: data)
        XCTAssertEqual(plain.command, "/usr/sbin/useradd -M -d /nonexistent -s /bin/bash -- test")
    }

    func testCreationRejectsInvalidInputBeforeSending() throws {
        let data = try accounts()
        XCTAssertThrowsError(try UserDraft(name: "admin").change(in: data))
        XCTAssertThrowsError(try UserDraft(name: "test", password: "pass").change(in: data))
        XCTAssertThrowsError(try UserDraft(name: "test", repeated: "pass").change(in: data))
        for value in ["a\nadmin:other", "a\rb", "a\0b", String(repeating: "я", count: 128)] {
            XCTAssertThrowsError(try UserDraft(name: "test", password: value, repeated: value).change(in: data))
        }
        for path in ["relative", "/", "//", "/home/../data", "/home/.", "/a:b", "/bad\nname", "/a\0b"] {
            XCTAssertThrowsError(try UserDraft(name: "test", createHome: true, path: path).change(in: data))
        }
    }

    func testTurningOffHomeCreationClearsThePathErrorAndIgnoresThePath() throws {
        let data = try accounts()
        var draft = UserDraft(name: "backup", createHome: true, path: "relative")
        do {
            try draft.validate(in: data)
            XCTFail("Expected an error for a relative home path")
        } catch let issue as UserDraft.Issue {
            XCTAssertEqual(issue.target, .path)
            draft.createHome = false
            XCTAssertNil(issue.rechecked { try draft.validate(in: data) })
            let change = try draft.change(in: data)
            XCTAssertFalse((change.command + change.detail).contains("relative"))
        }
    }

    @MainActor func testPasswordIsAppliedOnlyAfterSuccessfulCreation() async throws {
        let path = "/srv/other's files"
        let draft = UserDraft(name: "backup", password: "example:'$x", repeated: "example:'$x", createHome: true, path: path)
        let change = try draft.change(in: accounts())
        // Run only local shell functions. No user management tools are called.
        let script = change.command
            .replacingOccurrences(of: "test -x /usr/sbin/chpasswd", with: "test \"$available\" = yes")
            .replacingOccurrences(of: "/usr/sbin/useradd", with: "mock_add")
            .replacingOccurrences(of: "/usr/sbin/chpasswd", with: "mock_password")
        guard !script.contains("/usr/sbin/") else { return XCTFail("Unstubbed command") }
        func run(add: Int = 0, password: Int = 0, available: Bool = true) async throws -> CommandResult {
            let functions = """
            available=\(available ? "yes" : "no")
            mock_add() {
                if read -r secret; then exit 90; fi
                test "$#" -eq 7 && test "$3" = "/srv/other's files" || exit 91
                echo added
                return \(add)
            }
            mock_password() {
                IFS= read -r line || exit 92
                test "$line" = "backup:example:'\\$x" || exit 93
                echo "$line" >&2
                return \(password)
            }
            """
            return try await Command("/bin/sh", ["-c", functions + "\n" + script], data: change.input).result()
        }
        let missing = try await run(available: false)
        XCTAssertEqual(missing.error, "VM_CHPASSWD_MISSING")
        XCTAssertTrue(missing.output.isEmpty)
        XCTAssertThrowsError(try missing.checked())
        let rejected = try await run(add: 9)
        XCTAssertEqual(rejected.code, 9)
        let accepted = try await run()
        XCTAssertEqual(try accepted.checked(), "added\n")
        XCTAssertNil(change.resultMessage?(accepted.output))
        let partial = try await run(password: 1)
        XCTAssertTrue(partial.error.isEmpty)
        XCTAssertFalse(partial.output.contains(draft.password))
        let warning = try XCTUnwrap(change.resultMessage?(try partial.checked()))
        XCTAssertTrue(warning.contains("backup"))
        XCTAssertFalse(warning.contains(draft.password))
    }

    @MainActor func testCreationRechecksUnfilteredSnapshot() throws {
        let vm = UsersViewModel()
        let draft = UserDraft(name: "backup", password: "test", repeated: "test")
        XCTAssertThrowsError(try vm.createUser(draft))
        vm.records.value = try accounts()
        let change = try vm.createUser(draft)
        XCTAssertTrue(change.isAvailable())
        vm.records.error = "offline"
        XCTAssertFalse(change.isAvailable())
        vm.records.error = nil
        vm.query = "admin"
        vm.records.value = try accounts(extra: "backup:1001:1001::/nonexistent:/usr/sbin/nologin\n")
        XCTAssertFalse(change.isAvailable())
        XCTAssertThrowsError(try vm.createUser(draft))
    }

    func testGroupsIncludePrimaryMembershipAndProtectAccounts() throws {
        let data = try Accounts("""
        alex
        root:0:0:root:/root:/bin/bash
        alex:1000:1000:Alex:/home/alex:/bin/bash
        test:1001:1000::/home/test:/bin/bash
        ---groups---
        root:0:
        ops:1000:
        users:1001:alex
        empty:1002:
        """)
        let user = try XCTUnwrap(data.users.first { $0.id == "alex" })
        let group = try XCTUnwrap(data.groups.first { $0.id == "ops" })
        XCTAssertEqual(data.memberships(user).map(\.id), ["ops", "users"])
        XCTAssertEqual(data.members(group), ["alex", "test"])
        XCTAssertThrowsError(try Accounts.Action.deleteUser.change(name: "alex", in: data))
        XCTAssertThrowsError(try Accounts.Action.deleteUser.change(name: "root", in: data))
        XCTAssertThrowsError(try Accounts.Action.deleteGroup.change(name: "ops", in: data))
        XCTAssertThrowsError(try Accounts.Action.leave("ops").change(name: "alex", in: data))
        XCTAssertThrowsError(try UserDraft(name: "-bad").change(in: data))
        XCTAssertThrowsError(try Accounts.Action.createGroup.change(name: "group;echo", in: data))
        XCTAssertEqual(try Accounts.Action.join("users").change(name: "test", in: data).command, "/usr/bin/gpasswd -a test users")
        XCTAssertTrue(try Accounts.Action.deleteGroup.change(name: "empty", in: data).destructive)
        XCTAssertFalse(try Accounts.Action.deleteUser.change(name: "test", in: data).command.contains("-r"))
    }
}
