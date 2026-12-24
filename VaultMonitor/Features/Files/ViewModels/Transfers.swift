import Foundation
import Observation

/// An I/O worker owns the open handles and byte offset throughout a pause.
/// No blocking wait runs on Swift's cooperative executor or on the main thread.
final class TransferControl: @unchecked Sendable {
    private let condition = NSCondition()
    private var suspended = false
    private var cancelled = false

    func pause(_ value: Bool) {
        condition.lock()
        suspended = value
        condition.broadcast()
        condition.unlock()
    }

    func cancel() {
        condition.lock()
        cancelled = true
        condition.broadcast()
        condition.unlock()
    }

    func checkpoint() throws {
        condition.lock()
        defer { condition.unlock() }
        while suspended && !cancelled { condition.wait() }
        if cancelled { throw CancellationError() }
    }
}

struct TransferRequest: Sendable {
    let source: String
    let destination: String
    let fromServer, toServer: Bool
    var expectedFileSize: UInt64? = nil
    var name: String { (source as NSString).lastPathComponent }

    func execute(session: SSHSession?, control: TransferControl, report: (UInt64, UInt64) -> Void) throws {
        try control.checkpoint()
        try FilePath.validate(name)
        try FilePath.validate((destination as NSString).lastPathComponent)
        guard source.hasPrefix("/"), destination.hasPrefix("/"), !source.contains("\0"), !destination.contains("\0"),
              !(fromServer || toServer) || session != nil else { throw Failure(tr("Invalid path.")) }
        if toServer { try session?.requireWrite() }
        let local = try FileStore(nil)
        let remote = try FileStore((fromServer || toServer) ? session : nil)
        let input = fromServer ? remote : local, output = toServer ? remote : local
        let entry = try input.stat(source)
        if let expectedFileSize, !entry.file || entry.size != expectedFileSize { throw Failure(tr("The source changed while reading.")) }
        // Avoid transferring a whole tree or large file only to discover a
        // name collision. The final exclusive rename still guards races.
        if (try? output.stat(destination)) != nil {
            throw Failure(tr("An item with this name already exists in the destination folder."))
        }
        if fromServer == toServer, entry.directory {
            let folder = try output.canonicalFolder(FilePath.parent(destination))
            let original = try input.canonicalFolder(source)
            guard folder != original, !folder.hasPrefix(original + "/") else {
                throw Failure(tr("A folder cannot contain a copy of itself."))
            }
        }
        let plan = try input.plan(entry, checkpoint: control.checkpoint)
        var transferred: UInt64 = 0, previous = Date.distantPast
        report(0, plan.bytes)
        try input.copy(plan, to: output, path: destination, checkpoint: control.checkpoint) { _, delta in
            transferred += delta
            if Date().timeIntervalSince(previous) > 0.1 || transferred == plan.bytes {
                previous = Date()
                report(transferred, plan.bytes)
            }
        }
    }
}

@Observable @MainActor
final class TransferJob: Identifiable {
    enum Status { case queued, copying, paused, cancelled, failed, finished }
    let id = UUID()
    let request: TransferRequest
    let control = TransferControl()
    var status = Status.queued
    var completed: UInt64 = 0
    var total: UInt64?
    private(set) var bytesPerSecond: Double?
    @ObservationIgnored private var sample: (time: TimeInterval, bytes: UInt64)?
    var error: String?
    var finished: Bool { [.finished, .cancelled, .failed].contains(status) }
    var completion: ((Error?) -> Void)?

    init(request: TransferRequest, completion: ((Error?) -> Void)? = nil) {
        self.request = request
        self.completion = completion
    }

    func record(_ bytes: UInt64, total: UInt64, now: TimeInterval) {
        completed = bytes
        self.total = total
        guard status == .copying else { return }
        guard let sample else { sample = (now, bytes); return }
        let seconds = now - sample.time
        guard seconds >= 0.4, bytes >= sample.bytes else { return }
        let rate = Double(bytes - sample.bytes) / seconds
        bytesPerSecond = bytesPerSecond.map { 0.6 * $0 + 0.4 * rate } ?? rate
        self.sample = (now, bytes)
    }

    func resetRate() {
        sample = nil
        bytesPerSecond = nil
    }

    func complete(_ failure: Error?) {
        if failure is CancellationError { status = .cancelled }
        else if let failure { status = .failed; error = failure.localizedDescription }
        else { status = .finished }
        completion?(failure)
        completion = nil
    }
}

@Observable @MainActor
final class TransferQueue {
    private let worker = DispatchQueue(label: "VaultMonitor.transfers", qos: .utility)
    private(set) var jobs: [TransferJob] = []
    private(set) var active: TransferJob?
    private weak var session: SSHSession?
    private var closed = false
    var onChange: (() -> Void)?
    var pending: Int { jobs.filter { !$0.finished }.count }

    func enqueue(_ request: TransferRequest, session: SSHSession?, completion: ((Error?) -> Void)? = nil) {
        guard !closed else { completion?(CancellationError()); return }
        if let session { self.session = session }
        jobs.append(TransferJob(request: request, completion: completion))
        advance()
    }

    func toggle(_ job: TransferJob) {
        guard !job.finished else { return }
        let pause = job.status != .paused
        job.resetRate()
        job.status = pause ? .paused : (active === job ? .copying : .queued)
        job.control.pause(pause)
        advance()
    }

    func cancel(_ job: TransferJob) {
        guard !job.finished else { return }
        job.control.cancel()
        if job !== active { job.complete(CancellationError()) }
    }

    func shutdown() {
        closed = true
        for job in jobs { cancel(job) }
    }

    func clear() { jobs.removeAll { $0.finished } }

    private func advance() {
        guard !closed, active == nil, let job = jobs.first(where: { $0.status == .queued }) else { return }
        active = job
        job.status = .copying
        let request = job.request, control = job.control, connection = session
        worker.async { [self] in
            let result = Result {
                try request.execute(session: connection, control: control) { done, total in
                    let now = ProcessInfo.processInfo.systemUptime
                    DispatchQueue.main.async {
                        job.record(done, total: total, now: now)
                    }
                }
            }
            DispatchQueue.main.async { [self] in
                active = nil
                switch result {
                case .success: job.complete(nil)
                case .failure(let error): job.complete(error)
                }
                onChange?()
                advance()
            }
        }
    }
}
