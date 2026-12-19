import Foundation
import Synchronization

/// A queue for short-lived commands on one ControlMaster. A read may have
/// multiple consumers. Cancelling one consumer must not stop another's read.
final class SSHRequests: Sendable {
    struct Read: Hashable, Sendable {
        let command: String
        let timeout: TimeInterval
        let seconds: Int
    }

    private typealias Reply = CheckedContinuation<String, Error>
    private struct Job {
        let read: Read?
        let work: @Sendable () async throws -> String
        var replies: [UUID: Reply]
        var task: Task<Void, Never>?
    }
    private struct Entry {
        let value: String
        let expires: ContinuousClock.Instant
    }
    private struct State {
        var closed = false
        var active = 0
        var waiting: [UUID] = []
        var jobs: [UUID: Job] = [:]
        var shared: [Read: UUID] = [:]
        var cache: [Read: Entry] = [:]
    }

    private let state = Mutex(State())
    private let limit: Int
    private let capacity: Int
    init(limit: Int = 4, capacity: Int = 32) {
        self.limit = max(1, limit)
        self.capacity = max(0, capacity)
    }

    var pendingCount: Int { state.withLock { $0.jobs.values.reduce(0) { $0 + $1.replies.count } } }

    func run(read: Read? = nil, work: @escaping @Sendable () async throws -> String) async throws -> String {
        let ticket = UUID()
        let value: String = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { reply in
                state.withLock { s in
                    guard !s.closed, !Task.isCancelled else {
                        reply.resume(throwing: CancellationError())
                        return
                    }
                    if let read {
                        if let hit = s.cache[read], hit.expires > .now {
                            reply.resume(returning: hit.value)
                            return
                        }
                        if let id = s.shared[read] {
                            s.jobs[id]?.replies[ticket] = reply
                            return
                        }
                        s.shared[read] = ticket
                    }
                    s.jobs[ticket] = Job(read: read, work: work, replies: [ticket: reply])
                    s.waiting.append(ticket)
                    schedule(&s)
                }
            }
        } onCancel: { self.cancel(ticket) }
        try Task.checkCancellation()
        return value
    }

    private func schedule(_ s: inout State) {
        while !s.closed, s.active < limit, !s.waiting.isEmpty {
            let id = s.waiting.removeFirst()
            guard let work = s.jobs[id]?.work else { continue }
            s.active += 1
            s.jobs[id]?.task = Task {
                let result: Result<String, Error>
                do {
                    try Task.checkCancellation()
                    result = .success(try await work())
                } catch { result = .failure(error) }
                finish(id, result)
            }
        }
    }

    private func finish(_ id: UUID, _ result: Result<String, Error>) {
        state.withLock { s in
            guard let job = s.jobs.removeValue(forKey: id) else { return }
            s.active -= 1
            if let read = job.read, s.shared[read] == id {
                s.shared[read] = nil
                if case .success(let value) = result, read.seconds > 0, capacity > 0,
                   value.utf8.count <= 512 * 1024 {
                    s.cache = s.cache.filter { $0.value.expires > .now }
                    if s.cache.count >= capacity, let oldest = s.cache.min(by: { $0.value.expires < $1.value.expires }) {
                        s.cache[oldest.key] = nil
                    }
                    s.cache[read] = Entry(value: value, expires: .now.advanced(by: .seconds(read.seconds)))
                }
            }
            for reply in job.replies.values { reply.resume(with: result) }
            schedule(&s)
        }
    }

    private func cancel(_ ticket: UUID) {
        let task: Task<Void, Never>? = state.withLock { s in
            guard let id = s.jobs.first(where: { $0.value.replies[ticket] != nil })?.key,
                  let reply = s.jobs[id]?.replies.removeValue(forKey: ticket) else { return nil }
            reply.resume(throwing: CancellationError())
            guard let job = s.jobs[id], job.replies.isEmpty else { return nil }
            if let read = job.read, s.shared[read] == id { s.shared[read] = nil }
            if job.task == nil {
                s.waiting.removeAll { $0 == id }
                s.jobs[id] = nil
            }
            return job.task
        }
        task?.cancel()
    }

    /// A late result from before a refresh cannot repopulate the new cache.
    func invalidate() {
        state.withLock { s in
            s.cache.removeAll()
            s.shared.removeAll()
        }
    }

    func close() {
        let jobs = state.withLock { s in
            let jobs = s.jobs
            s = State(closed: true)
            return jobs
        }
        for job in jobs.values {
            job.task?.cancel()
            for reply in job.replies.values { reply.resume(throwing: CancellationError()) }
        }
    }
}
