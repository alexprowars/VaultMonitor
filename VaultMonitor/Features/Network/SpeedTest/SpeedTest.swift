import Foundation
import Synchronization

struct SpeedTest: Sendable {
    let port: Int
    let seconds: Int
    let download: Bool
    let temporary: Bool

    static func parse(_ raw: String) throws -> Double {
        struct Report: Decodable {
            struct End: Decodable {
                struct Rate: Decodable { let bits_per_second: Double }
                let sum_received: Rate
            }
            let end: End?
            let error: String?
        }
        let report = try JSONDecoder().decode(Report.self, from: Data(raw.utf8))
        guard let rate = report.end?.sum_received.bits_per_second, rate.isFinite, rate >= 0 else {
            throw Failure(report.error ?? tr("Invalid iperf3 report."))
        }
        return rate / 1_000_000
    }

    var listener: String {
        #"""
        set -- $SSH_CONNECTION
        test -n "$3" || exit 1
        export LC_ALL=C
        exec timeout 25s stdbuf -oL iperf3 -s -1 -B "$3" -p \#(port)
        """#
    }

    func run(_ session: SSHSession) async throws -> Double {
        guard (1024...65535).contains(port), [3,5,10].contains(seconds) else { throw Failure(tr("Invalid port or test duration.")) }
        try session.requireWrite()
        try session.server.validate()
        guard let tool = ["/opt/homebrew/bin/iperf3", "/usr/local/bin/iperf3"].first(where: FileManager.default.isExecutableFile) else {
            throw Failure(tr("Install iperf3 on your Mac with brew install iperf3."))
        }
        var remote: Command?
        defer { remote?.stop() }
        if temporary {
            let ready = Mutex(false)
            let process = try Command("/usr/bin/ssh",session.arguments(tty: false) + [listener], lines: { lines in
                if lines.contains(where: { $0.contains("Server listening on") }) { ready.withLock { $0 = true } }
            })
            remote = process
            for _ in 0..<90 {
                if ready.withLock({ $0 }) { break }
                if !process.process.isRunning { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            if !process.process.isRunning { try await SpeedTestPort.checkListenerExit(process.result()) }
            guard ready.withLock({ $0 }), process.process.isRunning else { throw Failure(tr("The iperf3 listener did not start.")) }
        }
        try Task.checkCancellation()
        let args = ["-c",session.server.host,"-p",String(port),"-t",String(seconds),"-J","--connect-timeout","5000"] + (download ? ["-R"] : [])
        let result = try await Command(tool,args).result(timeout: TimeInterval(seconds+10))
        if result.code != 0, !result.output.contains("\"error\"") { _ = try result.checked() }
        let rate = try Self.parse(result.output)
        // The single-use server closes its socket after sending the report.
        // Wait for that exit before binding the same port for the return test.
        if let remote { try await SpeedTestPort.checkListenerExit(remote.result(timeout: 5)) }
        return rate
    }
}
