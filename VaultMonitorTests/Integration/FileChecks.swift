import XCTest
import SwiftUI
import SwiftData
@testable import VaultMonitor

extension ConnectionTests {
    @MainActor func checkDocumentEditor(_ workspace: Workspace, connection: SSHSession) async throws {
        let text = """
        server {
            listen 80;
            server_name example.org;
            # Local fixture
            location / { return 200 "ok"; }
        }
        """
        let data = OpenDocument(path: "/etc/nginx/sites-available/example.org", original: Data(text.utf8), remote: true)
        let draft = DocumentDraft(data, check: .nginx)
        workspace.files.editor = draft
        let host = NSHostingView(rootView: DocumentEditor(edit: draft, connection: connection) {}.environment(workspace))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 825, height: 558),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil; workspace.files.editor = nil }
        host.layoutSubtreeIfNeeded()
        func findEditor(_ view: NSView) -> NSTextView? {
            if let editor = view as? NSTextView { return editor }
            for child in view.subviews { if let editor = findEditor(child) { return editor } }
            return nil
        }
        try await waitUntil("document editor") { findEditor(host) != nil }
        let editor = try XCTUnwrap(findEditor(host))
        XCTAssertEqual(editor.string, text)
        XCTAssertNotNil(editor.textLayoutManager?.renderingAttributesValidator)
        let updated = text.replacingOccurrences(of: "listen 80;", with: "listen 8080;")
        editor.string = updated
        editor.didChangeText()
        XCTAssertEqual(draft.text, updated)
        workspace.lock()
        XCTAssertTrue(workspace.access.locked)
        await workspace.access.authenticate()
        XCTAssertTrue(workspace.files.editor === draft)
        XCTAssertEqual(workspace.files.editor?.text, updated)
        draft.reviewChanges()
        let lines = try XCTUnwrap(draft.review)
        XCTAssertEqual(lines.filter { $0.after == nil }.map(\.text), ["    listen 80;"])
        XCTAssertEqual(lines.filter { $0.before == nil }.map(\.text), ["    listen 8080;"])
    }

    @MainActor func checkFiles(_ connection: SSHSession, work: String) async throws {
        let local = work + "/local", remote = work + "/files"
        try await FileStore.perform(connection) { sftp in
            let mac = try FileStore(nil)
            guard try sftp.list(".").path == remote else { throw Failure("Unexpected SFTP directory") }
            let name = "vault 'мир' $HOME; [1].conf"
            let bytes = Data(String(repeating: "server { listen 80; }\n", count: 5000).utf8)
            let path = local + "/" + name
            try mac.save(path, data: bytes, expected: nil)
            try mac.transfer(mac.stat(path), to: sftp, folder: remote) { _, _ in }
            let uploaded = try sftp.document(remote + "/" + name)
            XCTAssertEqual(uploaded.original, bytes)
            XCTAssertEqual(uploaded.name, name)
            for (store, file) in [(mac,path),(sftp,uploaded.path)] {
                let item = try store.stat(file)
                let link = file + ".link"
                try store.symlink(item, at: link)
                let entry = try store.stat(link)
                XCTAssertTrue(entry.link)
                XCTAssertEqual(try store.target(entry).name, name)
                XCTAssertThrowsError(try store.symlink(item, at: link))
                try store.remove(entry)
                try store.attributes(item, uid: XCTUnwrap(item.uid), gid: XCTUnwrap(item.gid), mode: 0o640)
                XCTAssertEqual(try store.stat(file).permissions, "640")
            }
            XCTAssertThrowsError(try mac.transfer(mac.stat(path), to: sftp, folder: remote) { _, _ in })
            let changed = Data("server { listen 443; }\n".utf8)
            try sftp.save(uploaded.path, data: changed, expected: bytes)
            XCTAssertThrowsError(try sftp.save(uploaded.path, data: Data(), expected: bytes))
            let folder = remote + "/configs"
            try sftp.mkdir(folder)
            let renamed = folder + "/nginx.conf"
            try sftp.move(uploaded.path, to: renamed)
            try sftp.chmod(renamed, mode: 0o640)
            XCTAssertEqual(try sftp.stat(renamed).permissions, "640")
            try sftp.transfer(sftp.stat(folder), to: mac, folder: local) { _, _ in }
            XCTAssertEqual(try mac.document(local + "/configs/nginx.conf").original, changed)
            try sftp.save(remote + "/empty.txt", data: Data(), expected: nil)
            try sftp.remove(sftp.stat(remote + "/empty.txt"))
            XCTAssertEqual(try sftp.list(remote).entries.map(\.name), ["configs"])
            try sftp.save(remote + "/site.conf", data: changed, expected: nil)
        }
    }

    @MainActor func checkExternalFiles(_ session: SSHSession, work: String) async throws {
        let path = work + "/files/site.conf"
        let entry = try await FileStore.perform(session) { try $0.stat(path) }
        let doc = try await FileStore.perform(session) { try $0.document(path) }
        var preview: FilePreview? = try await FilePreview.prepare(entry, session: session)
        let previewURL = try XCTUnwrap(preview?.url)
        XCTAssertNotEqual(previewURL.path, path)
        XCTAssertEqual(try Data(contentsOf: previewURL), doc.original)
        preview = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: previewURL.path))
        let edit = try ExternalDocument(doc, root: URL(filePath: work))
        let suite = "VMEditorTest-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let owner = TestOwner()
        owner.allow = true
        let lock = AppLock(defaults: defaults) { owner }
        await lock.authenticate(setting: true)
        lock.lock()
        edit.watch(session, access: lock) {}
        let bytes = Data("saved from an external editor".utf8)
        try bytes.write(to: edit.url, options: .atomic)
        try await Task.sleep(for: .milliseconds(1650))
        XCTAssertEqual(try Data(contentsOf: URL(filePath: path)), doc.original)
        await lock.authenticate()
        try await waitUntil("external editor upload") { edit.lastSent != nil || edit.error != nil }
        XCTAssertNotNil(edit.lastSent, edit.error ?? "")
        XCTAssertEqual(try Data(contentsOf: URL(filePath: path)), bytes)
        let conflict = Data("edit on server".utf8)
        try conflict.write(to: URL(filePath: path))
        try Data("local edit".utf8).write(to: edit.url, options: .atomic)
        try await waitUntil("external editor conflict") { edit.error != nil }
        XCTAssertFalse(edit.stop())
        XCTAssertEqual(try Data(contentsOf: URL(filePath: path)), conflict)
        XCTAssertEqual(try Data(contentsOf: edit.url), Data("local edit".utf8))
        try doc.original.write(to: URL(filePath: path))
    }

    @MainActor func testLargeImageUpload() async throws {
        let dir = try SocketDirectory()
        let (fixture, fields) = try await startFixture(in: dir)
        defer { fixture.stop() }
        let work = String(fields[0])
        let server = Server(name: "SFTP test", host: "127.0.0.1", user: NSUserName(),
                            port: try XCTUnwrap(Int(fields[1])), keyID: UUID())
        let identity = try Data(contentsOf: URL(filePath: work + "/client"))
        let session = try await SSHSession.open(server, privateKey: identity, passphrase: "test-passphrase",
                                               trustFile: URL(filePath: dir.path + "/known_hosts")) {
            $0.fingerprint == fields[2]
        }
        defer { session.close() }
        let source = work + "/local/Тест ISO.iso", destination = work + "/files/Тест ISO.iso"
        let size = 64 * 1024 * 1024 + 173
        let request = TransferRequest(source: source, destination: destination, fromServer: false, toServer: true,
                                      expectedFileSize: UInt64(size))
        try await Task.detached {
            let manager = FileManager.default
            guard manager.createFile(atPath: source, contents: nil) else { throw Failure("fixture") }
            let file = try FileHandle(forWritingTo: URL(filePath: source))
            for offset in stride(from: 0, to: size, by: 32768) {
                var part = Data(repeating: UInt8(truncatingIfNeeded: offset >> 15), count: min(size - offset, 32768))
                part.replaceSubrange(0..<8, with: withUnsafeBytes(of: UInt64(offset)) { Data($0) })
                try file.write(contentsOf: part)
            }
            try file.close()
            let start = ProcessInfo.processInfo.systemUptime
            var completed: UInt64 = 0
            try request.execute(session: session, control: TransferControl()) { done, total in
                XCTAssertEqual(total, UInt64(size))
                XCTAssertGreaterThanOrEqual(done, completed)
                completed = done
            }
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            print("ISO loopback MiB/s", Double(size) / 1048576 / elapsed, "seconds", elapsed)
            XCTAssertEqual(completed, UInt64(size))
            XCTAssertTrue(manager.contentsEqual(atPath: source, andPath: destination))

            let cancelled = work + "/files/cancelled.iso"
            let control = TransferControl()
            let second = TransferRequest(source: source, destination: cancelled, fromServer: false, toServer: true)
            do {
                try second.execute(session: session, control: control) { done, _ in
                    if done > 0 { control.cancel() }
                }
                XCTFail("Cancelled upload was published")
            } catch is CancellationError {}
            XCTAssertFalse(manager.fileExists(atPath: cancelled))
            let entries = try manager.contentsOfDirectory(atPath: work + "/files")
            XCTAssertFalse(entries.contains { $0.hasPrefix(".vaultmonitor-") })
            XCTAssertTrue(manager.contentsEqual(atPath: source, andPath: destination))
        }.value
        session.close()
        try await finishFixture(fixture)
    }

    @MainActor func checkTransfers(_ connection: SSHSession, work: String) async throws {
        let local = work + "/local", remote = work + "/files"
        let source = remote + "/site.conf"
        let entry = try await FileStore.perform(connection) { try $0.stat(source) }
        let queue = TransferQueue()
        defer { queue.shutdown() }
        let handler = FinderExport(entry, session: connection, queue: queue)
        let provider = handler.provider()
        XCTAssertTrue(provider.delegate === handler)
        XCTAssertEqual(handler.filePromiseProvider(provider, fileNameForType: provider.fileType), "site.conf")
        let path = work + "/finder name 2.conf"
        try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
            handler.filePromiseProvider(provider, writePromiseTo: URL(filePath: path)) { error in
                if let error { reply.resume(throwing: error) } else { reply.resume() }
            }
        }
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "server { listen 443; }\n")
        let request = TransferRequest(source: local + "/configs", destination: remote + "/queued", fromServer: false, toServer: true)
        queue.enqueue(request, session: connection)
        let first = try XCTUnwrap(queue.active)
        queue.toggle(first)
        XCTAssertEqual(first.status, .paused)
        queue.enqueue(TransferRequest(source: remote + "/queued", destination: work + "/roundtrip",
                                      fromServer: true, toServer: false), session: connection)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(queue.jobs.last?.status, .queued)
        queue.toggle(first)
        try await waitUntil("queued transfers") { queue.pending == 0 }
        XCTAssertTrue(queue.jobs.allSatisfy { $0.status == .finished && $0.total == $0.completed })
        XCTAssertEqual(try String(contentsOfFile: work + "/roundtrip/nginx.conf", encoding: .utf8), "server { listen 443; }\n")
        try await FileStore.perform(connection) { store in
            try store.remove(store.stat(remote + "/queued/nginx.conf"))
            try store.remove(store.stat(remote + "/queued"))
        }
        queue.clear()
        XCTAssertTrue(queue.jobs.isEmpty)
    }
}
