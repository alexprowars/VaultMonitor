import Foundation

extension Debian {
    static let processTree = "LC_ALL=C ps -eo ppid=,pid=,user:32=,pcpu=,rss=,stat=,comm= --sort=pid"
    static let processes = "LC_ALL=C ps -eo pid=,user:32=,pcpu=,rss=,stat=,comm= --sort=-pcpu"

    static func terminate(_ pid: Int) throws -> String {
        guard pid > 1, pid <= Int(Int32.max) else { throw Failure(tr("Invalid PID.")) }
        return "kill -TERM \(pid)"
    }

    static func verifyProcess(_ pid: Int) throws -> String {
        guard pid > 1, pid <= Int(Int32.max) else { throw Failure(tr("Invalid PID.")) }
        return "LC_ALL=C ps -p \(pid) -o pid=,user:32=,pcpu=,rss=,stat=,comm="
    }
}
