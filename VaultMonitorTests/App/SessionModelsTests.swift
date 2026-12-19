import XCTest
@testable import VaultMonitor

@MainActor
final class SessionModelsTests: XCTestCase {
    func testNavigationKeepsSearchAndRestoresLiveSelection() {
        let w = Workspace()
        w.page = .docker
        let container = ContainerRow(id: "123456789abc", name: "db", image: "db:1", state: "running", status: "Up", ports: "")
        w.sections.docker.query = "db"
        w.sections.docker.runningOnly = true
        w.inspect(.container(container))
        w.page = .processes
        XCTAssertNil(w.inspection)
        w.sections.processes.tree = true
        w.sections.processes.collapsed = [10, 23]
        w.sections.processes.query = "service"
        w.page = .terminal
        w.page = .docker
        XCTAssertEqual(w.inspection?.id, container.id)
        XCTAssertEqual(w.sections.docker.query, "db")
        XCTAssertTrue(w.sections.docker.runningOnly)
        w.page = .processes
        XCTAssertEqual(w.sections.processes.collapsed, [10, 23])
        XCTAssertTrue(w.sections.processes.tree)
        XCTAssertEqual(w.sections.processes.query, "service")
    }

    func testIndependentSectionStateAndDraft() {
        let w = Workspace()
        w.page = .files
        w.files.remote.add("/tmp/notes")
        w.files.remote.current.query = "conf"
        let draft = DocumentDraft(OpenDocument(path: "notes", original: Data(), remote: true))
        draft.text = "unsaved"
        w.files.editor = draft
        w.page = .databases
        let db = w.sections.databases
        db.sql.query = "one"
        db.sql.selected = "catalog"
        db.engine = 1
        db.sql.query = "two"
        db.redis.db = 3
        db.redis.positions = [0, 100]
        db.engine = 0
        w.page = .storage
        w.sections.storage.mounts = 2
        w.sections.storage.includeTransient = true
        w.page = .files
        XCTAssertEqual(w.files.remote.current.query, "conf")
        XCTAssertEqual(w.files.editor?.text, "unsaved")
        XCTAssertTrue(w.files.editor?.dirty == true)
        XCTAssertEqual(db.sql.query, "one")
        XCTAssertEqual(db.sql.selected, "catalog")
        XCTAssertEqual(db.postgres.query, "two")
        XCTAssertEqual(db.redis.cursor, 100)
        XCTAssertTrue(w.sections.storage.includeTransient)
        XCTAssertNil(SessionModels().files.editor)
    }

    func testChangingPageCancelsButtonInitiatedRead() async {
        let w = Workspace()
        let completion = AsyncStream<Bool>.makeStream()
        w.sectionRequests.start {
            try? await Task.sleep(for: .seconds(1))
            completion.continuation.yield(Task.isCancelled)
            completion.continuation.finish()
        }
        w.page = .docker
        for await cancelled in completion.stream { XCTAssertTrue(cancelled) }
    }

    func testCacheRevisionAndFailedRead() async {
        let feed = Feed<Int>()
        var count = 0
        func load(_ revision: UUID) async {
            await feed.poll(revision: revision, freshFor: 30) { count += 1; return count }
        }
        let first = UUID()
        await load(first)
        await load(first)
        XCTAssertEqual(feed.value, 1)
        let second = UUID()
        await load(second)
        XCTAssertEqual(feed.value, 2)
        await feed.poll { throw Failure("failed") }
        XCTAssertEqual(feed.error, "failed")
        await load(second)
        XCTAssertEqual(feed.value, 3)
        XCTAssertNil(feed.error)
        feed.reset()
        await load(second)
        XCTAssertEqual(feed.value, 4)
    }

    func testOldLoadCannotReplaceNewResultOrClearItsLoadingIndicator() async {
        let feed = Feed<String>()
        let gate = AsyncStream<Void>.makeStream()
        let old = Task {
            await feed.poll {
                for await _ in gate.stream { break }
                return "old"
            }
        }
        for _ in 0..<100 where !feed.loading { await Task.yield() }
        XCTAssertTrue(feed.loading)
        await feed.poll { "new" }
        gate.continuation.finish()
        await old.value
        XCTAssertEqual(feed.value, "new")
        XCTAssertFalse(feed.loading)
    }
}
