import Foundation
import Observation

@MainActor
protocol SpeedTestClient {
    func check(_ port: Int) async -> SpeedTestPort
    func run(_ test: SpeedTest) async throws -> Double
}

struct SSHSpeedTestClient: SpeedTestClient {
    let connection: SSHSession

    func check(_ port: Int) async -> SpeedTestPort {
        await SpeedTestPort.check(port, on: connection)
    }

    func run(_ test: SpeedTest) async throws -> Double {
        try await test.run(connection)
    }
}

/// Keeps port inspection separate from the user's consent to start a listener.
@MainActor @Observable
final class SpeedTestViewModel {
    var port = "5201" {
        didSet {
            guard port != oldValue else { return }
            status = nil
            upload = nil
            download = nil
            issue = nil
            confirm = false
        }
    }
    var seconds = 5
    var existingOnly = false {
        didSet { issue = nil; confirm = false }
    }
    var confirm = false
    private(set) var status: SpeedTestPort?
    private(set) var refresh = UUID()
    private(set) var running = false
    private(set) var upload: Double?
    private(set) var download: Double?
    private(set) var issue: String?
    private var temporary = false

    private var number: Int? {
        guard let value = Int(port), (1024...65535).contains(value) else { return nil }
        return value
    }
    var plan: SpeedTestPort.Plan {
        guard number != nil, let status else { return .blocked }
        return status.plan(existingOnly: existingOnly)
    }
    var portHint: String {
        guard number != nil else { return tr("Enter a port between 1024 and 65535.") }
        guard let status else { return tr("Checking the TCP port…") }
        switch status {
        case .iperf: return tr("iperf3 is already listening on this port. Both directions will use it.")
        case .occupied(let owner): return tr("This port is in use by \(owner). Choose another TCP port.")
        case _ where existingOnly: return tr("Connect directly to the existing iperf3 server. No listener will be started.")
        case .free: return tr("The port is free. VaultMonitor will ask before starting iperf3 over SSH.")
        case .unavailable: return tr("Could not check the port. Choose Existing server if iperf3 is already running.")
        case .hidden: return tr("The port is busy and the process name is hidden. Choose Existing server only if iperf3 is running here, or change the port.")
        }
    }

    func recheck() {
        refresh = UUID()
        status = nil
        confirm = false
    }

    func toggle() {
        if running {
            running = false
            recheck()
            return
        }
        switch plan {
        case .blocked: break
        case .direct: temporary = false; running = true
        case .confirmTemporary: confirm = true
        }
    }

    func startTemporary() {
        guard plan == .confirmTemporary, !running else { return }
        confirm = false
        temporary = true
        running = true
    }

    func checkPort(using client: any SpeedTestClient) async {
        guard !running else { return }
        status = nil
        issue = nil
        guard let number else { return }
        do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        let value = await client.check(number)
        guard !Task.isCancelled, !running, number == self.number else { return }
        status = value
    }

    func measure(using client: any SpeedTestClient) async {
        guard running, let number else { return }
        upload = nil
        download = nil
        issue = nil
        defer { if !Task.isCancelled { running = false } }
        do {
            for reverse in [false, true] {
                let test = SpeedTest(port: number, seconds: seconds, download: reverse, temporary: temporary)
                let rate = try await client.run(test)
                try Task.checkCancellation()
                guard running else { return }
                if reverse { download = rate } else { upload = rate }
            }
        } catch is SpeedTestPort.Conflict {
            // A service may have started since the last check, or ss may be missing.
            let current = await client.check(number)
            guard !Task.isCancelled, running else { return }
            status = (current == .free || current == .unavailable) ? .hidden : current
            issue = tr("The port was taken before iperf3 could start. Check the port and retry.")
        } catch {
            if !Task.isCancelled, running { issue = error.localizedDescription }
        }
    }
}
