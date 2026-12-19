import XCTest
@testable import VaultMonitor

final class FilesTests: XCTestCase {
    @MainActor func testArchiveRoundTripAndConflicts() async throws {
        let temp = try SocketDirectory()
        defer { withExtendedLifetime(temp) {} }
        let store = try FileStore(nil)
        let folder = temp.path + "/notes"
        let path = folder + "/проект 'a' [1].txt"
        try store.mkdir(folder)
        try store.save(path, data: Data("hello\n".utf8), expected: nil)
        for format in [FileArchive.zip, .gzip] {
            let item = try store.stat(folder)
            let name = format.suggested([item])
            try await format.process([item], name: name, session: nil)
            let archive = try store.stat(temp.path + "/" + name)
            XCTAssertTrue(archive.file)
            let output = "output-" + format.rawValue
            try await FileArchive.extract.process([archive], name: output, session: nil)
            let dest = temp.path + "/" + output + "/notes/проект 'a' [1].txt"
            XCTAssertEqual(try store.document(dest).text, "hello\n")
            do { try await FileArchive.extract.process([archive], name: output, session: nil); XCTFail("Overwrite") }
            catch { XCTAssertEqual(try store.document(dest).text, "hello\n") }
        }
        XCTAssertFalse(try store.list(temp.path).entries.contains { $0.name.hasPrefix(".vaultmonitor-") })
        XCTAssertTrue(try RemoteTool.python(.archive).hasPrefix("python3 -I -c "))
    }

    func testNamesPathsAndReview() throws {
        for name in ["..", ".", "", "some/dir", "/etc", "\0"] { XCTAssertThrowsError(try FilePath.validate(name)) }
        try FilePath.validate("quotes ' and spaces.txt")
        let rows = ReviewLine.compare("keep\nremove\nsame\n", "keep\nadd\nsame\nmore\n")
        XCTAssertEqual(rows.filter { $0.before == nil }.map(\.text), ["add","more"])
        XCTAssertEqual(rows.filter { $0.after == nil }.map(\.text), ["remove"])
        XCTAssertEqual(rows.filter { $0.before != nil }.map(\.text), ["keep","remove","same",""])
        XCTAssertEqual(rows.filter { $0.after != nil }.map(\.text), ["keep","add","same","more",""])
        let large = String(repeating: "a\n", count: 2500)
        let diff = ReviewLine.compare(large, large + "abc\n")
        XCTAssertEqual(diff.filter { $0.before == nil }.first?.text, "abc")
        XCTAssertLessThan(diff.count, 10)
    }

    @MainActor func testFileActionsAndDraft() async throws {
        let temp = try SocketDirectory()
        defer { withExtendedLifetime(temp) {} }
        let store = try FileStore(nil)
        let created = try await FileOperation.file.process([], name: "test.txt", folder: temp.path, session: nil)
        let doc = try XCTUnwrap(created)
        let draft = DocumentDraft(doc)
        XCTAssertFalse(draft.dirty)
        draft.text = "VaultMonitor"
        draft.reviewChanges()
        XCTAssertTrue(draft.dirty)
        XCTAssertEqual(draft.review?.first(where: { $0.before == nil })?.text, draft.text)
        let file = try store.stat(doc.path)
        _ = try await FileOperation.rename.process([file], name: "example.txt", folder: temp.path, session: nil)
        let renamed = try store.stat(temp.path + "/example.txt")
        _ = try await FileOperation.remove.process([renamed], name: "", folder: temp.path, session: nil)
        XCTAssertTrue(try store.list(temp.path).entries.isEmpty)
    }
}
