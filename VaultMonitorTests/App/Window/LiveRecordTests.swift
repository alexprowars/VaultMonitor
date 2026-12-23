import XCTest
@testable import VaultMonitor

@MainActor
final class LiveRecordTests: XCTestCase {
    private func fields(_ inspection: Inspection) -> [String] {
        guard case .details(_, _, _, _, let values) = inspection else {
            XCTFail("Expected a detail inspector")
            return []
        }
        return values().map { $0.1 }
    }

    func testProcessDisappearanceAndReusedPIDInvalidateConfirmation() throws {
        let vm = ProcessesViewModel()
        vm.records.value = ProcessRow.parse("1520 app 2 300 S worker")
        let process = try XCTUnwrap(vm.records.value?.first)
        let change = try vm.termination(of: process)
        XCTAssertTrue(change.isAvailable())
        vm.records.value = ProcessRow.parse("1520 app 12 303 R worker")
        XCTAssertTrue(change.isAvailable())
        vm.records.value = ProcessRow.parse("1520 app 2 100 S another")
        XCTAssertFalse(change.isAvailable())
        vm.records.value = []
        XCTAssertFalse(change.isAvailable())
    }

    func testAccountsAreRecheckedByIDAndMembershipNotSearch() throws {
        func accounts(uid: Int = 1001, gid: Int = 1002, login: String = "admin", members: String = "") throws -> Accounts {
            try Accounts("""
            \(login)
            admin:1000:1000::/home/admin:/bin/bash
            worker:\(uid):1000::/home/worker:/bin/bash
            ---groups---
            team:1000:
            ops:\(gid):\(members)
            """)
        }
        let vm = UsersViewModel()
        let current = try accounts()
        vm.records.value = current
        let remove = try vm.change(.deleteUser, name: "worker", in: current)
        let group = try vm.change(.deleteGroup, name: "ops", in: current)
        let join = try vm.change(.join("ops"), name: "worker", in: current)
        let inspection = vm.inspect(try XCTUnwrap(current.users.first { $0.id == "worker" }))
        vm.query = "not visible"
        XCTAssertTrue(remove.isAvailable())
        XCTAssertTrue(group.isAvailable())
        XCTAssertTrue(join.isAvailable())
        vm.records.value = try accounts(members: "worker")
        XCTAssertFalse(group.isAvailable())
        XCTAssertFalse(join.isAvailable())
        XCTAssertTrue(fields(inspection).contains { $0.contains("ops") })
        let leave = try vm.change(.leave("ops"), name: "worker", in: XCTUnwrap(vm.records.value))
        XCTAssertTrue(leave.isAvailable())
        vm.records.value = try accounts(uid: 1003, gid: 1004)
        XCTAssertFalse(remove.isAvailable())
        XCTAssertFalse(group.isAvailable())
        XCTAssertFalse(join.isAvailable())
        XCTAssertFalse(leave.isAvailable())
        XCTAssertEqual(fields(inspection), [tr("Unavailable")])
        vm.records.value = try accounts(login: "worker")
        XCTAssertFalse(remove.isAvailable())
        vm.records.error = "offline"
        XCTAssertFalse(group.isAvailable())
    }

    func testDatabaseCommandsFollowEngineScopeProtectionAndKeyExpiry() throws {
        for postgres in [false, true] {
            let vm = SQLViewModel(postgres: postgres)
            let row = SQLRecord(name: "vault", host: "", detail: "", size: 12, protected: false)
            vm.rows.value = [row]
            let change = try vm.remove(row)
            XCTAssertTrue(change.isAvailable())
            vm.rows.value = [SQLRecord(name: "vault", host: "", detail: "", size: 16, protected: true)]
            XCTAssertFalse(change.isAvailable())
            vm.rows.value = []
            XCTAssertFalse(change.isAvailable())
            vm.section = 1
            vm.rows.value = [row]
            XCTAssertFalse(change.isAvailable())
            let account = try vm.remove(postgres ? row : SQLRecord(name: "vault", host: "localhost", detail: "", size: nil, protected: false))
            if !postgres { XCTAssertFalse(account.isAvailable()) }
            vm.rows.error = "offline"
            XCTAssertFalse(account.isAvailable())
        }
        let redis = RedisViewModel()
        let page = try RedisPage(#"["0",["cached","other"]]"#)
        redis.page.value = page
        let removal = try redis.remove(XCTUnwrap(page.keys.first))
        XCTAssertTrue(removal.isAvailable())
        redis.meta.value = ["cached": RedisMeta(name: "cached", kind: "none", ttl: -2, bytes: nil)]
        XCTAssertFalse(removal.isAvailable())
        redis.meta.reset()
        redis.page.value = try RedisPage(#"["0",["other"]]"#)
        XCTAssertFalse(removal.isAvailable())
        redis.db = 3
        redis.page.value = page
        XCTAssertFalse(removal.isAvailable())
    }

    func testTimerChecksIgnoreTimeProgressButRespectChangedTargets() throws {
        func timer(_ state: String = "active", boot: String = "enabled", date: String = "Monday",
                   expression: String = "daily") -> TimerRecord {
            TimerRecord(id: "backup.timer", state: state, next: date, last: "", service: "backup.service",
                        enabled: boot, calendar: [expression], managed: true)
        }
        let vm = CronViewModel()
        let stop = try vm.change(.stop, for: timer())
        let disable = try vm.change(.disable, for: timer())
        let edit = try vm.schedule("hourly", for: timer())
        vm.units.value = [timer(date: "Tuesday")]
        XCTAssertTrue(stop.isAvailable())
        XCTAssertTrue(disable.isAvailable())
        XCTAssertTrue(edit.isAvailable())
        vm.units.value = [timer("inactive", expression: "weekly")]
        XCTAssertFalse(stop.isAvailable())
        XCTAssertTrue(disable.isAvailable())
        XCTAssertFalse(edit.isAvailable())
        vm.units.value = [timer(boot: "static")]
        XCTAssertFalse(disable.isAvailable())
        vm.units.value = []
        XCTAssertFalse(stop.isAvailable())
        XCTAssertFalse(edit.isAvailable())
        let tab = Crontab(text: "@daily echo hello\n")
        vm.schedule.value = tab
        let delete = try vm.change(XCTUnwrap(tab.jobs.first), in: tab, deleting: true)
        XCTAssertTrue(delete.isAvailable())
        vm.schedule.value = Crontab(text: "@daily echo changed\n")
        XCTAssertFalse(delete.isAvailable())
    }

    func testSambaConnectionsWithIdenticalTitlesAndAccountReplacement() throws {
        func client(_ id: String, allowed: Bool = true, session: String = "1") -> SMBConnection {
            let none = SMBConnection.Protection(degree: "none", cipher: "")
            return SMBConnection(id: id, session: session, tree: "4", pid: "20", client: id, address: id,
                                 user: "alex", group: "team", share: "media", since: "Monday", dialect: "SMB3",
                                 encryption: none, signing: none, files: [], locks: [], incomplete: false, canDisconnect: allowed)
        }
        let samba = SambaViewModel()
        let vm = samba.connections
        let a = client("a"), b = client("b")
        XCTAssertEqual(a.title, b.title)
        vm.feed.value = [a,b]
        let disconnect = try vm.disconnect(b)
        let inspection = Inspection.record(b, title: b.title, symbol: "network", in: vm.feed) { [("Client", $0.client)] }
        XCTAssertEqual(inspection.id, b.id)
        XCTAssertTrue(disconnect.isAvailable())
        vm.feed.value = [b,a]
        XCTAssertEqual(fields(inspection), ["b"])
        vm.feed.value = [a,client("b", allowed: false)]
        XCTAssertFalse(disconnect.isAvailable())
        vm.feed.value = [client("b", session: "2")]
        XCTAssertFalse(disconnect.isAvailable())
        vm.feed.value = [a]
        XCTAssertFalse(disconnect.isAvailable())
        XCTAssertEqual(fields(inspection), [tr("Unavailable")])
        func inventory(_ accounts: [SambaUser]) -> SambaInventory {
            SambaInventory(revision: "42", guest: "nobody", admin: true, running: true, mdns: false,
                           system: ["alex", "ops"], groups: ["team"], users: accounts, shares: [])
        }
        let account = SambaUser(name: "alex", uid: 1001, groups: [], locked: false)
        samba.inventory.value = inventory([account])
        let lock = try samba.toggleLock(account)
        let password = try samba.setPassword("example", for: account, name: "")
        let add = try samba.setPassword("example", for: nil, name: "ops")
        XCTAssertTrue(lock.isAvailable())
        XCTAssertTrue(password.isAvailable())
        XCTAssertTrue(add.isAvailable())
        samba.inventory.value = inventory([SambaUser(name: "alex", uid: 1001, groups: [], locked: true)])
        XCTAssertFalse(lock.isAvailable())
        samba.inventory.value = inventory([SambaUser(name: "alex", uid: 1009, groups: [], locked: false),
                                          SambaUser(name: "ops", uid: 1002, groups: [], locked: false)])
        XCTAssertFalse(lock.isAvailable())
        XCTAssertFalse(password.isAvailable())
        XCTAssertFalse(add.isAvailable())
        samba.inventory.value = nil
        XCTAssertFalse(password.isAvailable())
    }

    func testInterfaceAndSocketDetailsFollowPollingAndReordering() throws {
        let vm = NetworkViewModel()
        let initial = NetInterface(id: "eth0", state: "UP", mac: "aa", mtu: 1500, addresses: [], received: 10, sent: 20)
        vm.interfaces.value = [initial]
        let inspection = vm.inspect(initial)
        vm.interfaces.value = [NetInterface(id: "eth0", state: "DOWN", mac: "aa", mtu: 9000,
                                            addresses: ["192.0.2.3"], received: 4096, sent: 2048)]
        XCTAssertEqual(fields(inspection), ["DOWN", "aa", "9000", "192.0.2.3", Format.bytes(4096), Format.bytes(2048)])
        vm.interfaces.error = "offline"
        XCTAssertEqual(fields(inspection), ["offline"])
        let a = "tcp ESTAB 0 0 127.0.0.1:80 192.0.2.2:5010"
        let b = "tcp ESTAB 0 0 127.0.0.1:80 192.0.2.3:5011"
        let listener = "tcp LISTEN 0 8 127.0.0.1:80 0.0.0.0:*"
        let rows = SocketRow.parse([a,b,listener,listener].joined(separator: "\n"))
        XCTAssertEqual(Set(rows.map(\.id)).count, 4)
        vm.sockets.value = rows
        let socket = vm.inspect(try XCTUnwrap(rows.first))
        vm.sockets.value = SocketRow.parse([b,listener,a.replacingOccurrences(of: "ESTAB 0 0", with: "CLOSE-WAIT 2 3")].joined(separator: "\n"))
        XCTAssertEqual(vm.sockets.value?.last?.id, socket.id)
        XCTAssertTrue(fields(socket).contains("CLOSE-WAIT"))
        XCTAssertEqual(fields(socket).last, "2 / 3")
        vm.sockets.value = SocketRow.parse(b)
        XCTAssertEqual(fields(socket), [tr("Unavailable")])
    }

    func testMountAndDockerSelectionUseRecordIDInsteadOfTitle() throws {
        let vm = StorageViewModel()
        let a = #"{"target":"/mnt","source":"/dev/a","used":10}"#
        let b = #"{"target":"/mnt","source":"/dev/b","used":20}"#
        func mounts(_ rows: [String]) throws -> [MountRecord] {
            try MountRecord.parse(#"{"filesystems":["# + rows.joined(separator: ",") + "]}")
        }
        let rows = try mounts([a,b,b])
        XCTAssertEqual(Set(rows.map(\.id)).count, 3)
        vm.filesystems.value = rows
        let mount = Inspection.record(try XCTUnwrap(rows.first), title: "/mnt", symbol: "externaldrive", in: vm.filesystems) {
            [("Used", $0.used.map(Format.bytes) ?? "—")]
        }
        vm.filesystems.value = try mounts([b,a.replacingOccurrences(of: "10", with: "45")])
        XCTAssertEqual(mount.id, vm.filesystems.value?.last?.id)
        XCTAssertEqual(fields(mount), [Format.bytes(45)])
        let docker = DockerViewModel()
        for section in [DockerSection.images, .volumes, .networks] {
            docker.section = section
            let row = DockerResource(name: "test", reference: "ref", subtitle: "stable", detail: "10 MB")
            docker.resources.value = [row]
            let selection = Inspection.record(row, title: row.name, symbol: section.symbol, in: docker.resources) { [("Size", $0.detail)] }
            XCTAssertEqual(selection.id, row.id)
            XCTAssertNotEqual(selection.id, row.name)
            docker.resources.value = [DockerResource(name: row.name, reference: row.reference, subtitle: row.subtitle, detail: "12 MB")]
            XCTAssertEqual(fields(selection), ["12 MB"])
        }
        docker.section = .images
        func image(_ id: String) throws -> DockerResource {
            try XCTUnwrap(DockerResource.parse(
                #"{"ID":"\#(id)","Repository":"demo","Tag":"stable"}"#, section: .images
            ).first)
        }
        let before = try image("sha256:0123")
        docker.resources.value = [before]
        let removal = try docker.change(for: before, remove: true)
        XCTAssertTrue(removal.isAvailable())
        docker.resources.value = [try image("sha256:4567")]
        XCTAssertFalse(removal.isAvailable())
    }
}
