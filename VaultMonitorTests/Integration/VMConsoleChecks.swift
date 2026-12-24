import XCTest
import Network
import WebKit
import SwiftUI
import SwiftData
@testable import VaultMonitor

/// Send the same short, server-first greeting as QEMU. The display waits for
/// the viewer's reply and never closes the socket to flush a buffered read.
@MainActor
private final class TestVMDisplay {
    let listener: NWListener
    var server: NWConnection?
    var reply: Data?
    var greeting: Data?
    var requirePassword = false
    var denyPassword = false
    var connections = 0
    var received = Data()
    var authenticated = false
    let version = Data("RFB 003.008\n".utf8)

    init() throws {
        let options = NWParameters.tcp
        options.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: options)
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                guard let self else { connection.cancel(); return }
                self.server?.cancel()
                self.server = connection
                self.connections += 1
                self.received = Data()
                self.authenticated = false
                connection.start(queue: .main)
                connection.send(content: self.version, completion: .idempotent)
                self.read(connection, count: 12) { reply in
                    self.reply = reply
                    let type: UInt8 = self.requirePassword ? 2 : 1
                    connection.send(content: Data([1, type]), completion: .idempotent)
                    self.read(connection, count: 1) { choice in
                        guard choice == Data([type]) else { return }
                        if self.requirePassword {
                            connection.send(content: Data(repeating: 1, count: 16), completion: .idempotent)
                            self.read(connection, count: 16) { _ in
                                if self.denyPassword {
                                    connection.send(content: Data([0, 0, 0, 1, 0, 0, 0, 0]), completion: .idempotent)
                                    self.collectInput(connection)
                                    return
                                }
                                self.authenticated = true
                                self.initialize(connection)
                            }
                        } else {
                            self.initialize(connection)
                        }
                    }
                }
            }
        }
        listener.start(queue: .main)
    }

    private func read(_ connection: NWConnection, count: Int, then: @escaping @MainActor @Sendable (Data) -> Void) {
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, _, _ in
            Task { @MainActor in
                if self?.server === connection, let data, data.count == count { then(data) }
            }
        }
    }

    private func initialize(_ connection: NWConnection) {
        connection.send(content: Data([0, 0, 0, 0]), completion: .idempotent)
        read(connection, count: 1) { _ in
            let serverInit = Data([0, 32, 0, 24, 32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 0, 8, 16, 0, 0, 0,
                                   0, 0, 0, 4, 68, 101, 109, 111])
            connection.send(content: serverInit, completion: .idempotent)
            self.collectInput(connection)
        }
    }

    private func collectInput(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            Task { @MainActor in
                guard let self, self.server === connection else { return }
                if done || error != nil { self.server = nil; return }
                guard let data else { return }
                // Respond only to the initial non-incremental FramebufferUpdateRequest.
                let request = Data([3, 0, 0, 0, 0, 0, 0, 32, 0, 24])
                let waiting = self.received.range(of: request) == nil
                self.received.append(data)
                if waiting && self.received.range(of: request) != nil {
                    var frame = Data([0, 0, 0, 1, 0, 0, 0, 0, 0, 32, 0, 24, 0, 0, 0, 0])
                    frame.append(Data(repeating: 107, count: 32 * 24 * 4))
                    connection.send(content: frame, completion: .idempotent)
                }
                self.collectInput(connection)
            }
        }
    }

    func desktop(_ width: Int, _ height: Int, reason: UInt8 = 0, status: UInt8 = 0) {
        let size = dimensions(width, height)
        // One ExtendedDesktopSize rectangle, one screen, id 7.
        var frame = Data([0, 0, 0, 1, 0, reason, 0, status])
        frame.append(size)
        frame.append(contentsOf: [255, 255, 254, 204, 1, 0, 0, 0, 0, 0, 0, 7, 0, 0, 0, 0])
        frame.append(size)
        frame.append(contentsOf: [0, 0, 0, 0])
        server?.send(content: frame, completion: .idempotent)
    }

    func resizeRequest(_ width: Int, _ height: Int) -> Data {
        let size = dimensions(width, height)
        var request = Data([251, 0])
        request.append(size)
        request.append(contentsOf: [1, 0, 0, 0, 0, 7, 0, 0, 0, 0])
        request.append(size)
        request.append(contentsOf: [0, 0, 0, 0])
        return request
    }

    private func dimensions(_ width: Int, _ height: Int) -> Data {
        Data([UInt8(width >> 8), UInt8(truncatingIfNeeded: width),
              UInt8(height >> 8), UInt8(truncatingIfNeeded: height)])
    }

    func close() {
        listener.cancel()
        server?.cancel()
    }

    func drop() {
        server?.forceCancel()
        server = nil
    }
}

extension ConnectionTests {
    @MainActor func testVNCResumesAfterWorkspaceSSHRecovery() async throws {
        try requireWindowTests()
        let display = try TestVMDisplay()
        defer { display.close() }
        try await waitUntil("test display") { (display.listener.port?.rawValue ?? 0) >= 5900 }
        let dir = try SocketDirectory()
        let (fixture, fields) = try await startFixture(in: dir, displayPort: XCTUnwrap(display.listener.port?.rawValue))
        defer { fixture.stop() }
        let config = URL(filePath: dir.path + "/config")
        let trust = URL(filePath: dir.path + "/known_hosts")
        let text = """
        Host vm-test
          HostName 127.0.0.1
          User \(NSUserName())
          Port \(fields[1])
          IdentityFile "\(fields[0])/plain"
          IdentitiesOnly yes
          IdentityAgent none
        """
        try text.write(to: config, atomically: true, encoding: .utf8)
        let server = Server(name: "vm-test", host: "vm-test")
        let session = try await SSHSession.open(server, trustFile: trust, configFile: config) {
            $0.fingerprint == fields[2]
        }
        let suite = "VNCRecoveryTests-\(UUID().uuidString)"
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        prefs.set(true, forKey: "autoReconnect")
        let model = Workspace(session: session, configFile: config, trustFile: trust, access: AppLock(defaults: prefs), preferences: prefs)
        defer { model.shutdown() }
        let inventory = try await VMRequest(.inventory).send(session, as: VMInventory.self)
        let guest = try XCTUnwrap(inventory.machines.first)
        let files = VNCFileAccess(ssh: model.guestSSH, container: try .init(for: SSHKey.self, configurations: .init(isStoredInMemoryOnly: true)))
        model.sections.vm.openVNC(guest, on: session, files: files)
        let window = try XCTUnwrap(NSApp.windows.first { $0.delegate is VNCWindow && $0.isVisible })
        let controller = try XCTUnwrap(window.delegate as? VNCWindow)
        try await waitUntil("initial VNC session") { controller.viewer.phase == .connected }
        controller.viewer.keyboardVisible = true
        controller.viewer.press(.alt)
        controller.viewer.openFiles(using: files.ssh)
        let oldPanel = try XCTUnwrap(controller.viewer.fileSheet)
        session.close()
        await model.watch(session)
        XCTAssertEqual(controller.viewer.phase, .waitingSSH)
        XCTAssertTrue(window.isVisible)
        XCTAssertNil(controller.viewer.webView)
        XCTAssertNil(controller.viewer.fileSheet)
        XCTAssertNil(controller.viewer.files)
        oldPanel.present()
        XCTAssertNil(oldPanel.editor)
        XCTAssertTrue(controller.viewer.keyboard.modifiers.isEmpty)
        try await waitUntil("SSH and VNC resumed together", timeout: .seconds(15)) {
            controller.viewer.phase == .connected || model.error != nil
        }
        let fresh = try XCTUnwrap(model.session, model.error ?? "")
        XCTAssertFalse(fresh === session)
        XCTAssertNil(controller.viewer.files)
        XCTAssertTrue(controller.viewer.keyboardVisible)
        XCTAssertEqual(display.connections, 2)
        model.sections.vm.openVNC(guest, on: fresh, files: files)
        XCTAssertEqual(NSApp.windows.filter { $0.delegate is VNCWindow && $0.isVisible }.count, 1)
        display.drop()
        try await waitUntil("VNC waiting to retry") {
            if case .retrying = controller.viewer.phase { return true }
            return false
        }
        model.shutdown()
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(controller.viewer.phase, .idle)
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertEqual(display.connections, 2)
        try await finishFixture(fixture)
    }

    @MainActor func testVMDisplayThroughSSH() async throws {
        try await withDisplay { guest, session, display, _ in
            try await self.checkEmbeddedDisplay(guest, session: session, display: display)
        }
    }

    @MainActor func testVNCViewerWindowAndFileSheets() async throws {
        try requireWindowTests()
        try await withDisplay(checkViewerWindow)
    }

    @MainActor private func withDisplay(
        _ check: @MainActor (VMGuest, SSHSession, TestVMDisplay, [Substring]) async throws -> Void
    ) async throws {
        let display = try TestVMDisplay()
        defer { display.close() }
        try await waitUntil("test display") { (display.listener.port?.rawValue ?? 0) >= 5900 }
        let dir = try SocketDirectory()
        let port = try XCTUnwrap(display.listener.port?.rawValue)
        let guestDir = try SocketDirectory()
        let (guestFixture, target) = try await startFixture(in: guestDir)
        defer { guestFixture.stop() }
        let (fixture, fields) = try await startFixture(in: dir, displayPort: port, guestPort: XCTUnwrap(UInt16(target[1])))
        defer { fixture.stop() }
        let server = Server(name: "Display test", host: "127.0.0.1", user: NSUserName(),
                            port: try XCTUnwrap(Int(fields[1])), keyID: UUID())
        let identity = try Data(contentsOf: URL(filePath: fields[0] + "/client"))
        let session = try await SSHSession.open(server, privateKey: identity, passphrase: "test-passphrase",
                                               trustFile: URL(filePath: dir.path + "/known_hosts")) {
            $0.fingerprint == fields[2]
        }
        defer { session.close() }
        let data = try await VMRequest(.inventory).send(session, as: VMInventory.self)
        let guest = try XCTUnwrap(data.machines.first)
        XCTAssertEqual(guest.display?.port, Int(port))
        try await check(guest, session, display, target)
        session.close()
        try await finishFixture(fixture)
        try await finishFixture(guestFixture)
    }

    @MainActor private func checkEmbeddedDisplay(_ guest: VMGuest, session: SSHSession, display: TestVMDisplay) async throws {
        let tunnel = VMConsole()
        defer { tunnel.stop() }
        await tunnel.open(guest, on: session)
        try await waitUntil("tunnel listener") { tunnel.endpoint != nil || tunnel.error != nil }
        let endpoint = try XCTUnwrap(tunnel.endpoint, tunnel.error ?? "")
        XCTAssertEqual(endpoint.host, "127.0.0.1")
        XCTAssertEqual(endpoint.scheme, "vnc")
        let local = try XCTUnwrap(endpoint.port)
        let viewer = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16(local))!, using: .tcp)
        defer { viewer.cancel() }
        viewer.start(queue: .main)
        viewer.receive(minimumIncompleteLength: 12, maximumLength: 12) { bytes, _, _, _ in
            Task { @MainActor in display.greeting = bytes }
        }
        try await waitUntil("SSH display channel") { display.server != nil || tunnel.error != nil }
        XCTAssertNil(tunnel.error)
        try await waitUntil("12-byte RFB greeting") { display.greeting != nil || tunnel.error != nil }
        XCTAssertEqual(display.greeting, display.version, tunnel.error ?? "")
        viewer.send(content: display.version, completion: .idempotent)
        try await waitUntil("RFB reply") { display.reply != nil || tunnel.error != nil }
        XCTAssertEqual(display.reply, display.version)
        tunnel.stop()
        XCTAssertNil(tunnel.endpoint)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let embedded = VNCViewer(pasteboard: board)
        defer { embedded.stop() }
        await embedded.open(guest, on: session)
        try await waitUntil("noVNC handshake", timeout: .seconds(20)) { embedded.phase != .connecting }
        XCTAssertEqual(embedded.phase, .connected)
        let web = try XCTUnwrap(embedded.webView)
        let nextFrame = Data([3, 1, 0, 0, 0, 0, 0, 32, 0, 24])
        try await waitUntil("incremental update request") { display.received.range(of: nextFrame) != nil }
        let pixels = try await web.evaluateJavaScript("""
            const canvas = document.querySelector('#screen canvas');
            [canvas.width, canvas.height, ...canvas.getContext('2d').getImageData(1,1,1,1).data]
            """)
        XCTAssertEqual(pixels as? [Int], [32, 24, 107, 107, 107, 255])
        try await waitUntil("first display frame") { embedded.metrics?.hasFrame == true }
        let png = try await embedded.screenshot()
        let image = try XCTUnwrap(NSBitmapImageRep(data: png))
        XCTAssertEqual(image.pixelsWide, 32)
        XCTAssertEqual(image.pixelsHigh, 24)
        // Inspect the PNG samples before AppKit applies the monitor colour profile.
        var pixel = [Int](repeating: 0, count: image.samplesPerPixel)
        image.getPixel(&pixel, atX: 1, y: 1)
        XCTAssertEqual(Array(pixel.prefix(3)), [107, 107, 107])
        try embedded.clipboard.copyScreenshot(png)
        XCTAssertEqual(board.data(forType: .png), png)
        XCTAssertNil(board.string(forType: .string))
        embedded.send(.escape)
        let escape = Data([4, 1, 0, 0, 0, 0, 255, 27, 4, 0, 0, 0, 0, 0, 255, 27])
        try await waitUntil("key press and release") { display.received.range(of: escape) != nil }
        try await checkClipboard(embedded, display: display, board: board)
        do { try await checkKeyboard(embedded, display: display) }
        catch { return XCTFail("Keyboard \(error.localizedDescription), viewer \(embedded.phase)") }
        do { try await checkVNCRecovery(embedded, display: display) }
        catch { return XCTFail("Reconnect \(error.localizedDescription), viewer \(embedded.phase)") }
        embedded.stop()
        XCTAssertNil(embedded.webView)
        XCTAssertFalse(embedded.clipboard.canCopy)
        XCTAssertFalse(embedded.clipboard.automatic)
        display.requirePassword = true
        await embedded.open(guest, on: session)
        try await waitUntil("VNC password prompt", timeout: .seconds(20)) { embedded.phase != .connecting }
        XCTAssertEqual(embedded.phase, .password)
        XCTAssertFalse(display.authenticated)
        embedded.authenticate("demo")
        try await waitUntil("VNC authentication", timeout: .seconds(20)) { embedded.phase != .connecting }
        XCTAssertTrue(display.authenticated)
        XCTAssertEqual(embedded.phase, .connected)
        display.denyPassword = true
        let count = display.connections
        display.drop()
        try await waitUntil("fresh password required after reconnect") { embedded.phase == .password }
        XCTAssertFalse(display.authenticated)
        XCTAssertEqual(display.connections, count + 1)
        embedded.authenticate("rejected")
        try await waitUntil("password denied") {
            if case .failed = embedded.phase { return true }
            return false
        }
        XCTAssertFalse(embedded.waitForSSH())
        XCTAssertNil(embedded.webView)
        embedded.stop()
        try await waitUntil("closed display") { display.server == nil }
    }

    @MainActor private func checkKeyboard(_ viewer: VNCViewer, display: TestVMDisplay) async throws {
        func key(_ value: UInt16, _ down: Bool) -> Data {
            Data([4, down ? 1 : 0, 0, 0, 0, 0, UInt8(value >> 8), UInt8(truncatingIfNeeded: value)])
        }
        viewer.keyboardVisible = true
        viewer.press(.ctrl)
        viewer.press(.alt)
        viewer.press(VNCKey.functions[1])
        let ctrlAltF2 = key(0xffe3, true) + key(0xffe9, true) + key(0xffbf, true) +
            key(0xffbf, false) + key(0xffe9, false) + key(0xffe3, false)
        try await waitUntil("Ctrl Alt F2 down and release") { display.received.range(of: ctrlAltF2) != nil }
        XCTAssertTrue(viewer.keyboard.modifiers.isEmpty)
        viewer.press(.alt)
        viewer.press(VNCKey.bottom[0])
        viewer.sendModifiers()
        let altShift = key(0xffe9, true) + key(0xffe1, true) + key(0xffe1, false) + key(0xffe9, false)
        try await waitUntil("modifier-only combination") { display.received.range(of: altShift) != nil }
        viewer.press(.ctrl)
        viewer.keyboardVisible = false
        XCTAssertTrue(viewer.keyboard.modifiers.isEmpty)
        viewer.send(.ctrlAltDel)
        let cad = key(0xffe3, true) + key(0xffe9, true) + key(0xffff, true) +
            key(0xffff, false) + key(0xffe9, false) + key(0xffe3, false)
        try await waitUntil("secure attention key") { display.received.range(of: cad) != nil }

        // Negotiate QEMU extended key events and verify the actual XT code
        // for the key at the US A / Russian Ф position.
        let start = display.received.count
        let extensionFrame = Data([0, 0, 0, 1, 0, 0, 0, 0, 0, 32, 0, 24, 255, 255, 254, 254])
        display.server?.send(content: extensionFrame, completion: .idempotent)
        try await waitUntil("extended keyboard negotiated") { display.received.count >= start + 10 }
        viewer.press(VNCKey.home[1])
        let physicalA = Data([255, 0, 0, 1, 0, 0, 0, 97, 0, 0, 0, 30, 255, 0, 0, 0, 0, 0, 0, 97, 0, 0, 0, 30])
        try await waitUntil("extended keyboard scan codes") { display.received.range(of: physicalA) != nil }
    }

    @MainActor private func checkVNCRecovery(_ viewer: VNCViewer, display: TestVMDisplay) async throws {
        let old = try XCTUnwrap(viewer.webView)
        let count = display.connections
        viewer.keyboardVisible = true
        viewer.press(.ctrl)
        display.drop()
        try await waitUntil("automatic reconnect countdown") {
            if case .retrying(1, _, _) = viewer.phase { return true }
            return false
        }
        XCTAssertTrue(viewer.keyboard.modifiers.isEmpty)
        XCTAssertNil(viewer.webView)
        XCTAssertFalse(viewer.clipboard.canCopy)
        XCTAssertFalse(viewer.clipboard.automatic)
        try await waitUntil("automatic VNC reconnection", timeout: .seconds(10)) { viewer.phase == .connected }
        XCTAssertTrue(viewer.keyboardVisible)
        XCTAssertEqual(display.connections, count + 1)
        XCTAssertFalse(viewer.webView === old)
        viewer.webViewWebContentProcessDidTerminate(old)
        XCTAssertEqual(viewer.phase, .connected)
        viewer.send(.f12)
        try await waitUntil("input after reconnect") {
            display.received.range(of: Data([4, 1, 0, 0, 0, 0, 255, 201])) != nil
        }
        display.drop()
        try await waitUntil("second retry scheduled") {
            if case .retrying(2, _, _) = viewer.phase { return true }
            return false
        }
        viewer.cancelRetry()
        guard case .failed = viewer.phase else { return XCTFail("Cancelled retry was not stopped") }
        viewer.retryNow()
        try await waitUntil("manual retry") { viewer.phase == .connected }
        viewer.automaticReconnect = false
        display.drop()
        try await waitUntil("disabled reconnect") {
            if case .failed = viewer.phase { return true }
            return false
        }
        XCTAssertFalse(viewer.waitForSSH())
        try await Task.sleep(for: .milliseconds(2100))
        XCTAssertEqual(display.connections, count + 2)
        viewer.automaticReconnect = true
    }

    @MainActor private func checkClipboard(_ viewer: VNCViewer, display: TestVMDisplay, board: NSPasteboard) async throws {
        let server = try XCTUnwrap(display.server)
        board.clearContents()
        board.setString("mac", forType: .string)
        XCTAssertTrue(viewer.clipboard.available)
        XCTAssertFalse(viewer.clipboard.automatic)
        viewer.sendClipboard()
        let offer = Data([6, 0, 0, 0, 0, 0, 0, 3]) + Data("mac".utf8)
        try await waitUntil("Mac clipboard") { display.received.range(of: offer) != nil }
        server.send(content: Data([3, 0, 0, 0, 0, 0, 0, 2, 118, 109]), completion: .idempotent)
        try await waitUntil("VNC clipboard") { viewer.clipboard.canCopy }
        XCTAssertEqual(board.string(forType: .string), "mac")
        viewer.clipboard.copyToMac()
        XCTAssertEqual(board.string(forType: .string), "vm")

        board.clearContents()
        board.setString("x", forType: .string)
        XCTAssertTrue(viewer.typeLine())
        let stroke = Data([4, 1, 0, 0, 0, 0, 0, 120, 4, 0, 0, 0, 0, 0, 0, 120])
        try await waitUntil("typed key") { !viewer.clipboard.typing && display.received.range(of: stroke) != nil }

        // Negotiate extended clipboard and reflect the compressed Provide
        // packet as ServerCutText to exercise noVNC's Unicode round trip.
        let caps = Data([0, 0, 0, 255, 255, 255, 248, 31, 0, 0, 1, 0, 0, 0, 0])
        server.send(content: Data([3]) + caps, completion: .idempotent)
        try await waitUntil("extended clipboard") { display.received.range(of: Data([6]) + caps) != nil }
        let message = "Копирование 👋\n'\" и \\"
        board.clearContents()
        board.setString(message, forType: .string)
        viewer.sendClipboard()
        let notify = Data([6, 0, 0, 0, 255, 255, 255, 252, 8, 0, 0, 1])
        try await waitUntil("clipboard notify") { display.received.range(of: notify) != nil }
        let start = display.received.count
        server.send(content: Data([3, 0, 0, 0, 255, 255, 255, 252, 2, 0, 0, 1]), completion: .idempotent)
        try await waitUntil("clipboard provide") {
            let bytes = display.received.dropFirst(start)
            guard bytes.count >= 12 else { return false }
            let length = bytes.dropFirst(4).prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            return bytes.count == 8 - Int(Int32(bitPattern: length))
        }
        let packet = display.received.dropFirst(start)
        XCTAssertEqual(packet.first, 6)
        viewer.clipboard.receive("", active: false)
        board.clearContents()
        server.send(content: Data([3]) + packet.dropFirst(), completion: .idempotent)
        try await waitUntil("decoded clipboard") { viewer.clipboard.canCopy }
        viewer.clipboard.copyToMac()
        XCTAssertEqual(board.string(forType: .string), message)
        viewer.clipboard.sync(true)
    }

    @MainActor private func checkViewerWindow(_ guest: VMGuest, session: SSHSession, display: TestVMDisplay,
                                             target: [Substring]) async throws {
        let suite = "VaultMonitorTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let owner = TestOwner()
        owner.allow = true
        let access = AppLock(defaults: defaults) { owner }
        await access.authenticate(setting: true)
        let key = try Data(contentsOf: URL(filePath: target[0] + "/client"))
        let ssh = VMSSHController(preferences: defaults, trustFile: URL(filePath: target[0] + "/vm_known_hosts")) { _ in key }
        let workspace = Workspace(session: session, access: access, preferences: defaults, guestSSH: ssh)
        defer { workspace.shutdown() }
        let vm = workspace.sections.vm
        let files = VNCFileAccess(ssh: workspace.guestSSH, container: try .init(for: SSHKey.self, configurations: .init(isStoredInMemoryOnly: true)))
        vm.openVNC(guest, on: session, files: files)
        vm.openVNC(guest, on: session, files: files)
        let windows = NSApp.windows.filter { $0.delegate is VNCWindow }
        XCTAssertEqual(windows.count, 1)
        let window = try XCTUnwrap(windows.first)
        func screen(_ view: NSView) -> WKWebView? {
            if let web = view as? WKWebView { return web }
            for subview in view.subviews {
                if let web = screen(subview) { return web }
            }
            return nil
        }
        let host = try XCTUnwrap(window.contentView)
        let nextFrame = Data([3, 1, 0, 0, 0, 0, 0, 32, 0, 24])
        try await waitUntil("window display") {
            display.server != nil && display.received.range(of: nextFrame) != nil && screen(host) != nil
        }
        let web = try XCTUnwrap(screen(host))
        XCTAssertGreaterThan(web.bounds.width, 300)
        let result = try await web.evaluateJavaScript("""
            const canvas = document.querySelector('#screen canvas');
            const rect = canvas.getBoundingClientRect();
            for (const type of ['mousedown', 'mouseup']) {
                canvas.dispatchEvent(new MouseEvent(type, {bubbles:true, button:0, buttons:type==='mousedown'?1:0,
                    clientX:rect.left, clientY:rect.top, view:window}));
            }
            window.isSecureContext && !window.viewer && !window.webkit?.messageHandlers?.vmConsole
            """)
        XCTAssertEqual(result as? Bool, true)
        let click = Data([5, 1, 0, 0, 0, 0, 5, 0, 0, 0, 0, 0])
        try await waitUntil("mouse click") { display.received.range(of: click) != nil }
        let controller = try XCTUnwrap(window.delegate as? VNCWindow)
        let previous = Localization.shared.selection.language
        Localization.shared.select(.ru)
        defer { Localization.shared.select(previous) }
        controller.viewer.keyboardVisible = true
        controller.viewer.press(.ctrl)
        for width in [CGFloat(520), 1024] {
            let height: CGFloat = width < 600 ? 360 : 695
            window.setContentSize(NSSize(width: width, height: height))
            try await Task.sleep(for: .milliseconds(200))
            host.layoutSubtreeIfNeeded()
            XCTAssertLessThanOrEqual(host.fittingSize.width, width + 1)
            XCTAssertEqual(web.bounds.width, width, accuracy: 1)
            XCTAssertGreaterThan(web.bounds.height, height * 0.39)
            XCTAssertLessThan(web.bounds.height, height * 0.7)
            // Both the native viewport and the remote canvas should fit
            // above the keyboard once WebKit has delivered its resize.
            var fits = false
            for _ in 0..<20 {
                let result = try await web.evaluateJavaScript("""
                    (() => {
                        const frame = document.querySelector('#screen canvas').getBoundingClientRect();
                        return frame.width > 0 && frame.x >= -1 && frame.y >= -1 &&
                            frame.right <= innerWidth + 1 && frame.bottom <= innerHeight + 1 &&
                            Math.abs(frame.width * 3 / 4 - frame.height) < 1;
                    })()
                    """)
                if result as? Bool == true { fits = true; break }
                try await Task.sleep(for: .milliseconds(100))
            }
            if !fits {
                let dimensions = try await web.evaluateJavaScript("""
                    (() => {
                        const canvas = document.querySelector('#screen canvas');
                        const rect = canvas.getBoundingClientRect();
                        return [innerWidth, innerHeight, canvas.parentElement.clientWidth, canvas.parentElement.clientHeight,
                                rect.x, rect.y, rect.width, rect.height, canvas.style.width, canvas.style.height].join(',');
                    })()
                    """)
                XCTFail("VNC should fit at \(width), native \(web.bounds), viewport and canvas \(dimensions ?? "?")")
            }
        }
        controller.viewer.keyboardVisible = false
        XCTAssertTrue(controller.viewer.keyboard.modifiers.isEmpty)
        do {
            try await checkDisplayOptions(controller, window: window, web: web, display: display)
        } catch {
            let viewer = controller.viewer
            return XCTFail("VNC display \(error.localizedDescription), \(viewer.phase), \(String(describing: viewer.metrics))")
        }
        do {
            try await checkVNCFiles(controller.viewer, window: window, access: files, target: target)
        } catch {
            return XCTFail("SFTP \(error.localizedDescription), \(controller.viewer.files?.editor?.message ?? "")")
        }
        let transfer = try XCTUnwrap(controller.viewer.files)
        let guestSession = try XCTUnwrap(transfer.session)
        workspace.lock()
        XCTAssertNil(controller.viewer.files)
        XCTAssertNil(transfer.session)
        XCTAssertNil(transfer.browser)
        try await waitUntil("guest SFTP closed on lock") { !guestSession.connected }
        XCTAssertTrue(access.locked)
        XCTAssertNil(controller.viewer.metrics)
        XCTAssertFalse(window.isVisible)
        XCTAssertNil(window.contentView)
        try await waitUntil("display disconnected on lock") { display.server == nil }
        XCTAssertTrue(session.connected)
    }

    @MainActor private func checkDisplayOptions(_ controller: VNCWindow, window: NSWindow,
                                                web: WKWebView, display: TestVMDisplay) async throws {
        let viewer = controller.viewer
        let original = viewer.display
        defer { viewer.display = original }
        let metrics = try XCTUnwrap(viewer.metrics)
        XCTAssertEqual(metrics.resolution, "32 × 24")
        XCTAssertEqual(metrics.resize, .off)
        let density = metrics.density
        XCTAssertEqual(density, window.backingScaleFactor)
        viewer.display = VNCDisplayOptions(mode: .native, quality: 9, compression: 7, showStats: true)
        // The quality and compression sliders change RFB SetEncodings on this connection.
        let encodings = Data([255, 255, 255, 233, 255, 255, 255, 7])
        try await waitUntil("quality and compression") { display.received.range(of: encodings) != nil }
        func checkScale(_ scale: Double) async throws {
            let result = try await web.evaluateJavaScript("document.querySelector('#screen canvas').getBoundingClientRect().width")
            XCTAssertEqual(try XCTUnwrap(result as? Double), 32 * scale / density, accuracy: 0.05)
        }
        try await checkScale(1)
        viewer.display.mode = .custom
        viewer.display.zoom = 175
        try await checkScale(1.75)
        let png = try await viewer.screenshot()
        XCTAssertEqual(NSBitmapImageRep(data: png)?.pixelsWide, 32)

        // Count real framebuffer changes, with a static screen returning to zero.
        let update = Data([0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, 93, 93, 93, 0])
        display.server?.send(content: update + update, completion: .idempotent)
        try await waitUntil("pixel traffic") { (viewer.metrics?.fps ?? 0) > 0 && (viewer.metrics?.incoming ?? 0) > 0 }
        try await waitUntil("idle FPS") { viewer.metrics?.fps == 0 }

        viewer.display.fpsLimit = 10
        try await checkScale(1.75) // fence the settings change on the WebKit queue
        let nextFrame = Data([3, 1, 0, 0, 0, 0, 0, 32, 0, 24])
        let start = display.received.count
        display.server?.send(content: update + update + update, completion: .idempotent)
        try await waitUntil("paced VNC requests") { display.received.count >= start + 2 * nextFrame.count }
        try await Task.sleep(for: .milliseconds(130))
        XCTAssertEqual(display.received.dropFirst(start), nextFrame + nextFrame)
        viewer.display.fpsLimit = 0

        // Full screen overlays the toolbar. Exercise both delegate transitions
        // without moving the test runner to a different macOS Space.
        XCTAssertTrue(window.collectionBehavior.contains(.fullScreenPrimary))
        controller.windowDidEnterFullScreen(Notification(name: NSWindow.didEnterFullScreenNotification, object: window))
        try await waitUntil("full screen viewport") { web.bounds.height == window.contentView?.bounds.height }
        XCTAssertTrue(viewer.fullScreen)
        controller.windowDidExitFullScreen(Notification(name: NSWindow.didExitFullScreenNotification, object: window))
        try await waitUntil("restore toolbar") { web.bounds.height < (window.contentView?.bounds.height ?? 0) }
        XCTAssertFalse(viewer.fullScreen)
        XCTAssertTrue(viewer.webView === web)

        viewer.display.retina = true
        viewer.display.mode = .dynamic
        try await waitUntil("fit without resize capability") { viewer.metrics?.resize == .unavailable }
        display.desktop(32, 24)
        let width = Int(web.bounds.width * density), height = Int(web.bounds.height * density)
        let request = display.resizeRequest(width, height)
        try await waitUntil("Retina SetDesktopSize") {
            viewer.metrics?.resize == .waiting && display.received.range(of: request) != nil
        }
        display.desktop(32, 24, reason: 1, status: 4)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(viewer.metrics?.resize, .waiting)
        XCTAssertEqual(viewer.metrics?.width, 32)
        display.desktop(800, 600)
        try await waitUntil("intermediate mode") { viewer.metrics?.width == 800 }
        XCTAssertEqual(viewer.metrics?.resize, .waiting)
        display.desktop(width, height)
        try await waitUntil("guest applied resolution") { viewer.metrics?.resize == .applied }
        XCTAssertEqual(viewer.metrics?.width, width)
        XCTAssertEqual(viewer.metrics?.height, height)
        XCTAssertFalse(try XCTUnwrap(viewer.metrics).hasFrame)
        display.server?.send(content: update, completion: .idempotent)
        try await waitUntil("new frame") { viewer.metrics?.hasFrame == true }

        window.setContentSize(NSSize(width: 940, height: 640))
        viewer.display.retina = false
        try await waitUntil("logical window resize") {
            viewer.metrics?.resize == .waiting && viewer.metrics?.targetWidth == 936
        }
        display.desktop(width, height, reason: 1, status: 3)
        try await waitUntil("guest rejected request") { viewer.metrics?.resize == .rejected }
        XCTAssertEqual(viewer.metrics?.width, width)
        XCTAssertEqual(viewer.phase, .connected)
        let fitted = try await web.evaluateJavaScript("document.querySelector('#screen canvas').getBoundingClientRect().width <= innerWidth + 1")
        XCTAssertEqual(fitted as? Bool, true)
        let panel = NSHostingView(rootView: VNCDisplayPanel(viewer: viewer).background(Palette.canvas).modifier(AppTheme()))
        XCTAssertEqual(panel.fittingSize.width, 386, accuracy: 1)
        XCTAssertLessThan(panel.fittingSize.height, 540)
        viewer.retryResize()
        try await waitUntil("retry same size") { viewer.metrics?.resize == .waiting }
        try await waitUntil("no framebuffer change") { viewer.metrics?.resize == .unchanged }
        XCTAssertEqual(viewer.metrics?.width, width)
        let late = try XCTUnwrap(viewer.metrics)
        display.desktop(late.targetWidth, late.targetHeight)
        try await waitUntil("late confirmation") { viewer.metrics?.resize == .applied }
        viewer.display.mode = .fit
        try await waitUntil("stop resizing") { viewer.metrics?.resize == .off }
    }
}
