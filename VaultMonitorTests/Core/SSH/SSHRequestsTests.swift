import XCTest
import Synchronization
@testable import VaultMonitor

@MainActor
final class SSHRequestsTests: XCTestCase {
    private let read = SSHRequests.Read(command: "list", timeout: 20, seconds: 30)

    private func wait(for condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw Failure("Timed out waiting for the request queue")
    }

    private func expectCancellation(_ task: Task<String, Error>) async {
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError {}
        catch { XCTFail(error.localizedDescription) }
    }

    func testSharedReadSurvivesFirstSubscriberLeaving() async throws {
        let queue = SSHRequests()
        let gate = AsyncStream<Void>.makeStream()
        let first = Task {
            try await queue.run(read: read) {
                for await _ in gate.stream { break }
                try Task.checkCancellation()
                return "first"
            }
        }
        defer { gate.continuation.finish(); queue.close() }
        try await wait { queue.pendingCount == 1 }
        let other = Task { try await queue.run(read: read) { "duplicate" } }
        try await wait { queue.pendingCount == 2 }
        first.cancel()
        await expectCancellation(first)
        gate.continuation.yield()
        let result = try await other.value
        XCTAssertEqual(result, "first")
        let cached = try await queue.run(read: read) { "not cached" }
        XCTAssertEqual(cached, "first")
        XCTAssertEqual(queue.pendingCount, 0)
    }

    func testRefreshWhileReadingCannotPoisonCache() async throws {
        let queue = SSHRequests()
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish(); queue.close() }
        let old = Task {
            try await queue.run(read: read) {
                for await _ in gate.stream { break }
                return "stale"
            }
        }
        try await wait { queue.pendingCount == 1 }
        queue.invalidate()
        let fresh = try await queue.run(read: read) { "new" }
        gate.continuation.finish()
        _ = try await old.value
        let hit = try await queue.run(read: read) { "miss" }
        XCTAssertEqual(fresh, "new")
        XCTAssertEqual(hit, fresh)
        let another = try await SSHRequests().run(read: read) { "different server" }
        XCTAssertEqual(another, "different server")
    }

    func testCancellationInQueueAndDuringExecution() async throws {
        let queue = SSHRequests(limit: 1)
        let started = Mutex(false)
        let stopped = Mutex(false)
        let first = Task {
            try await queue.run(read: read) {
                started.withLock { $0 = true }
                defer { stopped.withLock { $0 = true } }
                try await Task.sleep(for: .seconds(5))
                return "late"
            }
        }
        defer { queue.close() }
        try await wait { started.withLock { $0 } }
        let queued = Task {
            try await queue.run { XCTFail("Cancelled work started"); return "unexpected" }
        }
        try await wait { queue.pendingCount == 2 }
        queued.cancel()
        await expectCancellation(queued)
        first.cancel()
        await expectCancellation(first)
        try await wait { stopped.withLock { $0 } }
        let fresh = try await queue.run(read: read) { "retry" }
        XCTAssertEqual(fresh, "retry")
    }

    func testCloseFailsAllWaitersAndSubsequentRequests() async throws {
        let queue = SSHRequests(limit: 1)
        let jobs = (0..<3).map { _ in
            Task { try await queue.run { try await Task.sleep(for: .seconds(5)); return "late" } }
        }
        try await wait { queue.pendingCount == 3 }
        queue.close()
        for job in jobs { await expectCancellation(job) }
        await expectCancellation(Task { try await queue.run { "unexpected" } })
        XCTAssertEqual(queue.pendingCount, 0)
    }

    func testReadExpires() async throws {
        let queue = SSHRequests()
        let key = SSHRequests.Read(command: "list", timeout: 20, seconds: 1)
        _ = try await queue.run(read: key) { "old" }
        try await Task.sleep(for: .seconds(1))
        let refreshed = try await queue.run(read: key) { "new" }
        XCTAssertEqual(refreshed, "new")
    }

    func testOnlySuccessfulExplicitReadsAreCached() async throws {
        let queue = SSHRequests(capacity: 1)
        do {
            _ = try await queue.run(read: read) { throw Failure("offline") }
            XCTFail("Expected failure")
        } catch is Failure {}
        let large = String(repeating: "a", count: 512 * 1024 + 1)
        _ = try await queue.run(read: read) { large }
        let retry = try await queue.run(read: read) { "ok" }
        XCTAssertEqual(retry, "ok")
        let uncached = SSHRequests.Read(command: "list", timeout: 20, seconds: 0)
        for i in 1...3 {
            let value = try await queue.run { String(i) }
            let check = try await queue.run(read: uncached) { String(i) }
            XCTAssertEqual(value, String(i))
            XCTAssertEqual(check, value)
        }
        _ = try await queue.run(read: .init(command: "another", timeout: 20, seconds: 30)) { "second" }
        let evicted = try await queue.run(read: read) { "reloaded" }
        XCTAssertEqual(evicted, "reloaded")
    }
}
