import XCTest
@testable import VaultMonitor

final class UsersTests: XCTestCase {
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
        XCTAssertThrowsError(try Accounts.Action.createUser.change(name: "-bad", in: data))
        XCTAssertThrowsError(try Accounts.Action.createGroup.change(name: "group;echo", in: data))
        XCTAssertEqual(try Accounts.Action.join("users").change(name: "test", in: data).command, "/usr/bin/gpasswd -a test users")
        XCTAssertTrue(try Accounts.Action.deleteGroup.change(name: "empty", in: data).destructive)
        XCTAssertFalse(try Accounts.Action.deleteUser.change(name: "test", in: data).command.contains("-r"))
    }
}
