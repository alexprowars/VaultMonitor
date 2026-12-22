import XCTest
import SwiftUI
import SwiftData
@testable import VaultMonitor

extension ConnectionTests {
    /// The VNC stream and the SFTP session share a host, but the file
    /// subsystem belongs to a second sshd with a different login key.
    @MainActor func checkVNCFiles(_ viewer: VNCViewer, window: NSWindow, access: VNCFileAccess,
                                target: [Substring]) async throws {
        let local = URL(filePath: target[0] + "/local")
        let folder = local.appending(path: "Папка с пробелами")
        let downloads = local.appending(path: "Downloaded")
        let file = "данные & test.bin"
        let bytes = Data((0..<65537).map { UInt8(truncatingIfNeeded: $0) })
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: false)
        try bytes.write(to: folder.appending(path: file))
        try Data().write(to: local.appending(path: "empty.txt"))
        let key = UUID()
        access.container.mainContext.insert(SSHKey(id: key, name: "Test", fingerprint: "key", encrypted: true))
        try access.container.mainContext.save()
        let settings = VMSSHProfile(user: NSUserName(), port: try XCTUnwrap(Int(target[1])),
                                    address: "127.0.0.1", keyID: key, encrypted: true)
        let web = try XCTUnwrap(viewer.webView)
        viewer.openFiles(using: access.ssh)
        let files = try XCTUnwrap(viewer.files)
        try await waitUntil("guest SSH settings in VNC") { files.editor != nil && window.attachedSheet != nil }
        XCTAssertTrue(viewer.fileSheet === files)
        try files.save(settings, phrase: "test-passphrase")
        try await waitUntil("guest fingerprint") { files.prompt != nil || files.editor != nil }
        XCTAssertEqual(files.prompt, .trust(String(target[2])), files.editor?.message ?? "")
        try await waitUntil("fingerprint sheet") { window.attachedSheet?.contentView?.bounds.width == 510 }
        files.respond("yes")
        try await waitUntil("SFTP in viewer") { files.browser != nil || files.editor != nil }
        let browser = try XCTUnwrap(files.browser, files.editor?.message ?? "")
        let guest = try XCTUnwrap(files.session)
        XCTAssertFalse(files.host === guest)
        let mac = browser.local.current, remote = browser.remote.current
        mac.navigate(local.path)
        try await waitUntil("both SFTP panes") { mac.ready && remote.ready && !mac.loading && !remote.loading }
        XCTAssertEqual(remote.path, target[0] + "/files")
        try await waitUntil("expanded file sheet") { (window.attachedSheet?.contentView?.bounds.width ?? 0) >= 865 }
        let initialHeight = try XCTUnwrap(window.attachedSheet?.contentView).bounds.height
        XCTAssertTrue(guest.connected && files.host.connected)
        XCTAssertTrue(viewer.webView === web)
        let items = mac.rows.filter { ["Папка с пробелами", "empty.txt"].contains($0.name) }
        XCTAssertEqual(items.count, 2)
        mac.selection = Set(items.map(\.id))
        let queue = browser.transfers
        browser.copy(items, upload: true, session: guest)
        XCTAssertEqual(queue.jobs.count, 2)
        let first = try XCTUnwrap(queue.active)
        queue.toggle(first)
        XCTAssertEqual(first.status, .paused)
        try await waitUntil("queue fits the sheet") { (window.attachedSheet?.contentView?.bounds.height ?? 0) > initialHeight }
        browser.copy(items.filter(\.file), upload: true, session: guest)
        let extra = try XCTUnwrap(queue.jobs.last)
        queue.cancel(extra)
        XCTAssertEqual(extra.status, .cancelled)
        queue.clear()
        XCTAssertEqual(queue.pending, 2)
        viewer.fileSheet = nil
        try await waitUntil("hidden transfer panel") { window.attachedSheet == nil }
        XCTAssertTrue(guest.connected)
        queue.toggle(first)
        try await waitUntil("background guest uploads") { queue.pending == 0 }
        XCTAssertTrue(queue.jobs.allSatisfy { $0.status == .finished }, queue.jobs.compactMap(\.error).joined())
        XCTAssertEqual(queue.jobs.reduce(0) { $0 + $1.completed }, UInt64(bytes.count))
        viewer.openFiles(using: access.ssh)
        XCTAssertTrue(files.browser === browser && files.session === guest)
        try await waitUntil("uploaded guest directory") { remote.rows.count == 2 && !remote.loading && window.attachedSheet != nil }
        let content = try XCTUnwrap(window.attachedSheet?.contentView)
        XCTAssertGreaterThanOrEqual(content.bounds.width, 865)
        XCTAssertLessThanOrEqual(content.bounds.height, 620)
        XCTAssertEqual(viewer.phase, .connected)

        mac.navigate(downloads.path)
        let destination = downloads.standardizedFileURL.resolvingSymlinksInPath().path
        try await waitUntil("download destination") { mac.ready && mac.path == destination }
        let received = remote.rows
        browser.copy(received, upload: false, session: guest)
        try await waitUntil("VM to Mac") { queue.pending == 0 && mac.entries.count == 2 }
        let output = downloads.appending(path: folder.lastPathComponent).appending(path: file)
        XCTAssertEqual(try Data(contentsOf: output), bytes)
        let existing = downloads.appending(path: "empty.txt")
        XCTAssertEqual(try Data(contentsOf: existing), Data())
        try bytes.write(to: existing)
        browser.copy(received.filter(\.file), upload: false, session: guest)
        try await waitUntil("existing destination protected") { queue.pending == 0 }
        XCTAssertEqual(queue.jobs.last?.status, .failed)
        XCTAssertEqual(try Data(contentsOf: existing), bytes)
        XCTAssertTrue(files.failed)
        queue.clear()
        XCTAssertFalse(files.failed)
        files.disconnect()
        try await waitUntil("guest master closed") { !guest.connected }
        XCTAssertTrue(files.host.connected)
        XCTAssertEqual(viewer.phase, .connected)
        files.present()
        XCTAssertTrue(files.editor?.profile.encrypted == true)
        try files.save(settings, phrase: "test-passphrase")
        try await waitUntil("reopen trusted SFTP") { files.browser != nil || files.editor != nil || files.prompt != nil }
        XCTAssertNotNil(files.browser, files.editor?.message ?? "")
        XCTAssertNil(files.prompt)
        XCTAssertFalse(files.session === guest)
    }
}
