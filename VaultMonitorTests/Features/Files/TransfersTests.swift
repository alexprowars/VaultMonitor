import XCTest
@testable import VaultMonitor

final class TransfersTests: XCTestCase {
    @MainActor func testRateUsesConfirmedBytesAndExcludesPause() {
        let job = TransferJob(request: TransferRequest(source: "/a", destination: "/b", fromServer: false, toServer: true))
        job.status = .copying
        job.record(0, total: 4096, now: 1)
        job.record(1024, total: 4096, now: 1.5)
        XCTAssertEqual(job.bytesPerSecond, 2048)
        job.resetRate()
        job.status = .paused
        job.record(1200, total: 4096, now: 2)
        XCTAssertNil(job.bytesPerSecond)
        job.status = .copying
        job.record(1500, total: 4096, now: 110)
        job.record(2500, total: 4096, now: 111)
        XCTAssertEqual(job.bytesPerSecond, 1000)
    }

    @MainActor func testQueueCancellationAndResume() async throws {
        let temp = try SocketDirectory()
        defer { withExtendedLifetime(temp) {} }
        let path = temp.path + "/input"
        let bytes = Data(repeating: 88, count: 6 * 1024 * 1024)
        try bytes.write(to: URL(filePath: path))
        let queue = TransferQueue()
        defer { queue.shutdown() }
        func request(_ suffix: String) -> TransferRequest {
            TransferRequest(source: path, destination: temp.path + suffix, fromServer: false, toServer: false)
        }
        queue.enqueue(request("/cancelled"), session: nil)
        let first = try XCTUnwrap(queue.active)
        queue.toggle(first)
        queue.enqueue(request("/second"), session: nil)
        let second = try XCTUnwrap(queue.jobs.last)
        queue.toggle(second)
        queue.cancel(first)
        for _ in 0..<100 {
            if queue.active == nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(first.status, .cancelled)
        XCTAssertEqual(second.status, .paused)
        XCTAssertFalse(FileManager.default.fileExists(atPath: temp.path + "/cancelled"))
        queue.toggle(second)
        for _ in 0..<150 {
            if queue.pending == 0 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(second.status, .finished)
        XCTAssertEqual(second.completed, UInt64(bytes.count))
        XCTAssertEqual(try Data(contentsOf: URL(filePath: temp.path + "/second")), bytes)
    }

    func testPauseBetweenChunks() throws {
        let temp = try SocketDirectory()
        defer { withExtendedLifetime(temp) {} }
        let path = temp.path + "/source", destination = temp.path + "/out"
        let bytes = Data(repeating: 1, count: 170000)
        try bytes.write(to: URL(filePath: path))
        let request = TransferRequest(source: path, destination: destination, fromServer: false, toServer: false)
        let control = TransferControl()
        var paused = false
        try request.execute(session: nil, control: control) { done, total in
            if !paused && done > 0 && done < total {
                paused = true
                control.pause(true)
                DispatchQueue.global().asyncAfter(deadline: .now()+0.1) { control.pause(false) }
            }
        }
        XCTAssertTrue(paused)
        XCTAssertEqual(try Data(contentsOf: URL(filePath: destination)), bytes)
        XCTAssertThrowsError(try request.execute(session: nil, control: control) { _,_ in })
        let recursive = TransferRequest(source: temp.path, destination: temp.path + "/inside", fromServer: false, toServer: false)
        XCTAssertThrowsError(try recursive.execute(session: nil, control: control) { _,_ in })
    }
}
