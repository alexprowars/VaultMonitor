import XCTest
@testable import VaultMonitor

@MainActor
final class FormValidationTests: XCTestCase {
    private func timer(_ state: String, managed: Bool = false) -> TimerRecord {
        TimerRecord(id: "backup.timer", state: state, next: "", last: "", service: "backup.service",
                    enabled: "enabled", calendar: ["daily"], managed: managed)
    }

    func testTimerAndMountUseSystemdStateIndependentlyOfAutostart() {
        let cases: [(String, StatusPresentation.Kind)] = [
            ("active", .active), ("inactive", .inactive), ("failed", .failure),
            ("activating", .pending), ("deactivating", .pending), ("new-state", .unknown)
        ]
        for (state, expected) in cases {
            let mount = MountUnit(name: "mnt-data.mount", what: "", device: "", file: "", boot: "disabled",
                                  status: state, location: "/mnt/data", loaded: true)
            XCTAssertEqual(timer(state).displayStatus.kind, expected, state)
            XCTAssertEqual(mount.displayStatus.kind, expected, state)
        }
        XCTAssertNotEqual(timer("failed").displayStatus.kind.symbol, timer("inactive").displayStatus.kind.symbol)
    }

    func testCronAndTimerErrorsIdentifyTheInput() {
        let invalid = CronJob(id: -1, schedule: "@hourly\n", command: "true", enabled: true)
        XCTAssertThrowsError(try invalid.line()) { XCTAssertEqual(($0 as? CronJob.Issue)?.target, .schedule) }
        let job = CronJob(id: -1, schedule: "@hourly", command: "true\nfalse", enabled: true)
        XCTAssertThrowsError(try job.line()) { XCTAssertEqual(($0 as? CronJob.Issue)?.target, .command) }
        XCTAssertThrowsError(try timer("active").schedule("weekly\nmonthly")) {
            XCTAssertEqual(($0 as? TimerRecord.Issue)?.target, .calendar)
        }
        XCTAssertThrowsError(try timer("active").schedule(nil))
        XCTAssertNoThrow(try timer("active", managed: true).schedule(nil))
    }

    func testEnvironmentErrorFollowsTheRowAndDoesNotIncludeTheSecret() throws {
        let vm = EnvironmentViewModel()
        let first = EnvironmentField(key: "TOKEN", value: "private")
        let second = EnvironmentField(key: "TOKEN", value: "another")
        vm.rows = [first, second]
        XCTAssertThrowsError(try EnvironmentField.serialize(vm.rows)) { vm.issue = $0 as? EnvironmentField.Issue }
        let original = try XCTUnwrap(vm.issue)
        XCTAssertEqual(original.target, .key(second.id))
        vm.rows.insert(EnvironmentField(key: "MODE", value: "preview"), at: 0)
        vm.revalidate()
        XCTAssertEqual(vm.issue?.id, original.id)
        vm.rows.removeAll { $0.id == first.id }
        vm.revalidate()
        XCTAssertNil(vm.issue)
        vm.rows[1].value = "private\0value"
        XCTAssertThrowsError(try EnvironmentField.serialize(vm.rows)) {
            XCTAssertEqual(($0 as? EnvironmentField.Issue)?.target, .value(second.id))
            XCTAssertFalse($0.localizedDescription.contains("private"))
        }
        vm.rows[1].value = "a\nb=c"
        XCTAssertEqual(try EnvironmentField.serialize(vm.rows).last, "TOKEN=a\nb=c")
    }

    func testDatabaseFieldErrorsAndRetryDrafts() throws {
        let sql = SQLViewModel(postgres: false)
        sql.section = 1
        sql.name = String(repeating: "a", count: 33)
        XCTAssertThrowsError(try sql.create(password: "example")) { XCTAssertEqual(($0 as? SQLIssue)?.target, .name) }
        sql.name = "example"
        sql.host = "host name"
        XCTAssertThrowsError(try sql.create(password: "example")) { XCTAssertEqual(($0 as? SQLIssue)?.target, .host) }
        sql.host = "localhost"
        XCTAssertThrowsError(try sql.create(password: "two\nlines")) { XCTAssertEqual(($0 as? SQLIssue)?.target, .password) }
        XCTAssertThrowsError(try Postgres.change("postgres", user: true)) { XCTAssertEqual(($0 as? SQLIssue)?.target, .name) }
        XCTAssertThrowsError(try Postgres.change("example", user: true, password: "")) {
            XCTAssertEqual(($0 as? SQLIssue)?.target, .password)
        }
        let redis = RedisViewModel()
        XCTAssertThrowsError(try Redis.change(0, key: "key\0", value: "")) { XCTAssertEqual(($0 as? Redis.Issue)?.target, .key) }
        XCTAssertNoThrow(try Redis.change(0, key: "key", value: ""))
        sql.name = ""
        sql.adding = true
        sql.reenterPassword = true
        redis.adding = true
        redis.reenterValue = true
        XCTAssertTrue(sql.hasDraft && redis.hasDraft)
        sql.clearDraft()
        redis.clearDraft()
        XCTAssertFalse(sql.hasDraft || redis.hasDraft || sql.reenterPassword || redis.reenterValue)
    }

    func testFirewallProtectsSSHAndTargetsTheInvalidField() throws {
        let firewall = try UFW("192.0.2.1 53412 192.0.2.2 22\nStatus: inactive\nufw allow 22")
        for port in ["", "65536", "22"] {
            XCTAssertThrowsError(try firewall.add(port: port, proto: "tcp", action: "deny", source: "")) {
                XCTAssertEqual(($0 as? UFW.Issue)?.target, .port)
            }
        }
        XCTAssertThrowsError(try firewall.add(port: "443", proto: "tcp", action: "allow", source: "::1/129")) {
            XCTAssertEqual(($0 as? UFW.Issue)?.target, .source)
        }
    }

    func testCertificateAndWizardValidateDomainAndEmailBeforeConsent() {
        XCTAssertThrowsError(try Certificate.issue("-bad.example.org", email: "", accepted: false)) {
            XCTAssertEqual(($0 as? Certificate.Issue)?.target, .domains)
        }
        let wizard = SiteWizardModel()
        wizard.domain = "test.example.org"
        wizard.tls = true
        wizard.step = 2
        wizard.email = "invalid"
        wizard.next()
        XCTAssertEqual(wizard.problem?.target, .email)
        let id = wizard.problem?.id
        wizard.upload = "128"
        wizard.revalidate()
        XCTAssertEqual(wizard.problem?.id, id)
        wizard.email = "info@example.org"
        wizard.revalidate()
        XCTAssertNil(wizard.problem)
        wizard.next()
        XCTAssertEqual(wizard.problem?.target, .terms)
        XCTAssertEqual(wizard.step, 2)
        wizard.terms = true
        wizard.next()
        XCTAssertEqual(wizard.step, 3)
    }
}
