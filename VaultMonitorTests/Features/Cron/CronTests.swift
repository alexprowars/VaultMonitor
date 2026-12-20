import XCTest
@testable import VaultMonitor

final class CronTests: XCTestCase {
    func testCronPreservesUneditedLinesAndDoesNotExecuteContentWhenSaving() throws {
        let header = "# daily backup\n\nSHELL=/bin/bash\nLABEL = '1 2 3 4 5'\n"
        let original = Crontab(text: header + "0 1 * * * /opt/db backup\n@daily echo hello\n")
        XCTAssertEqual(original.jobs.map(\.id), [4, 5])
        XCTAssertEqual(original.jobs[0].command, "/opt/db backup")
        let edit = CronJob(id: 4, schedule: "*/15 * * * 1-5", command: "echo \"$HOME\" | cat", enabled: false)
        let change = try original.change(edit)
        XCTAssertTrue(change.command.contains("crontab - <"))
        XCTAssertTrue(change.command.contains("wc -c"))
        XCTAssertFalse(change.command.contains("$HOME"))
        XCTAssertEqual(change.previousCron, original.text)
        let updated = String(decoding: try XCTUnwrap(change.input), as: UTF8.self)
        XCTAssertTrue(updated.hasPrefix(header))
        XCTAssertTrue(updated.hasSuffix("@daily echo hello\n"))
        let revised = Crontab(text: updated)
        XCTAssertEqual(revised.jobs[0].enabled, false)
        XCTAssertEqual(revised.jobs[0].command, edit.command)
        let removal = try revised.change(edit, deleting: true)
        XCTAssertEqual(String(decoding: try XCTUnwrap(removal.input), as: UTF8.self), header + "@daily echo hello\n")
        XCTAssertThrowsError(try CronJob(id: -1, schedule: "0 1 * *", command: "date", enabled: true).line())
        XCTAssertThrowsError(try CronJob(id: -1, schedule: "@daily", command: "date\n@hourly date", enabled: true).line())
        XCTAssertThrowsError(try CronJob(id: -1, schedule: "0 1 * * *\n", command: "date", enabled: true).line())
    }

    func testTimerQuerySkipsTemplatesAndKeepsConcreteInstances() async throws {
        let systemctl = #"""
        systemctl() {
            case "$1" in
                list-unit-files)
                    printf '%s\n' 'mdadm-last-resort@.timer disabled' 'mdadm-last-resort@md0.timer enabled' 'backup.timer disabled'
                    ;;
                show)
                    for unit do
                        case "$unit" in
                            *@.timer) echo "Invalid unit name" >&2; return 1 ;;
                            '*.timer') printf 'Id=runtime.timer\n\n' ;;
                            *.timer) printf 'Id=%s\n\n' "$unit" ;;
                        esac
                    done
                    ;;
                *) return 1 ;;
            esac
        }
        """#
        let command = try Command("/bin/sh", ["-c", systemctl + "\n" + TimerRecord.command])
        let output = try await command.result().checked()
        let timers = TimerRecord.parse(output + "\n\nId=mdadm-last-resort@.timer")
        XCTAssertEqual(timers.map(\.id), ["backup.timer", "mdadm-last-resort@md0.timer", "runtime.timer"])
        let instance = try XCTUnwrap(timers.first { $0.id.contains("@") })
        XCTAssertTrue(try instance.change(.start).command.hasSuffix("start -- mdadm-last-resort@md0.timer"))
    }

    func testTimerAndJournalValidation() throws {
        let timers = TimerRecord.parse("Id=cleanup.timer\nUnit=clean.service\nActiveState=active\nUnitFileState=enabled\nTimersCalendar={ OnCalendar=Mon *-*-* 10:00:00 ; next_elapse=... }\nDropInPaths=/etc/systemd/system/cleanup.timer.d/90-vaultmonitor.conf\nNextElapseUSecMonotonic=15min\n\nId=bad;timer.timer\n")
        let good = try XCTUnwrap(timers.first { $0.id == "cleanup.timer" })
        XCTAssertEqual(good.service, "clean.service")
        XCTAssertEqual(good.calendar, ["Mon *-*-* 10:00:00"])
        let commandForTimer = try good.schedule("Mon..Fri *-*-* 05:30:00").command
        XCTAssertTrue(commandForTimer.contains("OnCalendar=\nOnCalendar=Mon..Fri *-*-* 05:30:00"))
        XCTAssertTrue(commandForTimer.contains("systemd-analyze calendar"))
        XCTAssertFalse(try good.schedule(nil).command.contains("OnCalendar="))
        for bad in ["daily' ; id", "daily\n[Service]", "-x", ""] {
            XCTAssertThrowsError(try good.schedule(bad))
        }
        XCTAssertTrue(try good.change(.stop).command.hasSuffix("stop -- cleanup.timer"))
        XCTAssertThrowsError(try timers.first { $0.id == "bad;timer.timer" }?.change(.enable))
        let command = try LogSource.journal("app@1.service").command(errors: true)
        XCTAssertTrue(command.contains("--priority=err"))
        XCTAssertTrue(command.contains("--unit=app@1.service"))
        XCTAssertThrowsError(try LogSource.journal("--x.service").command())
        XCTAssertThrowsError(try LogSource.journal("db;ls.service").command())
        XCTAssertThrowsError(try LogSource.container(id: "123;ls", name: "").command())
    }
}
