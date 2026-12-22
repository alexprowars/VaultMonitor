import Observation
import WebKit

/// The page is entirely local. Only the bundled script, in WebKit's isolated
/// client world, can exchange VNC bytes with this particular SSH forward.
@MainActor @Observable
final class VNCViewer: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    enum Phase: Equatable {
        case idle, connecting, password, connected, waitingSSH, failed(String)
        case retrying(attempt: Int, seconds: Int, reason: String)
    }

    private(set) var phase: Phase = .idle
    private(set) var webView: WKWebView?
    private(set) var files: VNCFiles?
    var fileSheet: VNCFiles?
    private var currentMachine: VMGuest?
    private(set) var metrics: VNCMetrics?
    var fullScreen = false
    var display = VNCDisplayOptions() {
        didSet {
            guard display != oldValue else { return }
            if let preferenceKey, let data = try? JSONEncoder().encode(display) {
                preferences.set(data, forKey: preferenceKey)
            }
            refreshDisplay()
        }
    }
    private let preferences: UserDefaults
    @ObservationIgnored private var preferenceKey: String?
    let clipboard: VNCClipboard
    private(set) var keyboard = VNCKeyboard()
    var keyboardVisible = false {
        didSet { if !keyboardVisible { clearModifiers() } }
    }
    var automaticReconnect = true {
        didSet { if !automaticReconnect, case .retrying = phase { cancelRetry() } }
    }
    @ObservationIgnored private weak var session: SSHSession?
    @ObservationIgnored private var destination: VNCDestination?
    @ObservationIgnored private var retries = VNCRetries()
    @ObservationIgnored private var recoveryTask: Task<Void, Never>?
    @ObservationIgnored private var authenticating = false
    @ObservationIgnored private var stream: VMDisplayStream?
    @ObservationIgnored private var timeout: Task<Void, Never>?
    @ObservationIgnored private var resizeTimeout: Task<Void, Never>?
    @ObservationIgnored private var attempt = UUID()
    private static let handler = "vmConsole"
    private static let page = """
        <!doctype html>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data: blob:; base-uri 'none'; form-action 'none'">
        <style>html,body,#screen{width:100%;height:100%;margin:0;overflow:hidden;background:#101113}</style>
        <div id="screen"></div>
        """

    init(pasteboard: NSPasteboard = .general, preferences: UserDefaults = .standard) {
        self.preferences = preferences
        clipboard = VNCClipboard(pasteboard)
        super.init()
    }

    func open(_ machine: VMGuest, on session: SSHSession) async {
        stop()
        let key = VNCDisplayOptions.key(host: session.profile.id, guest: machine.id)
        display = VNCDisplayOptions.load(preferences, key: key)
        preferenceKey = key
        destination = VNCDestination(machine)
        self.session = session
        await connect(machine)
    }

    private func connect(_ initial: VMGuest? = nil) async {
        guard let destination, let session, !Task.isCancelled else { return }
        phase = .connecting
        let token = attempt
        do {
            let machine: VMGuest
            if let initial {
                machine = initial
            } else {
                let inventory = try await VMRequest(.inventory).send(session, as: VMInventory.self)
                guard attempt == token, !Task.isCancelled else { return }
                machine = try destination.machine(in: inventory)
            }
            let display = try await VMConsole.resolve(machine, on: session)
            guard attempt == token, !Task.isCancelled else { return }
            guard display.kind == "vnc", let url = Bundle.main.url(forResource: "VMViewer", withExtension: "js") else {
                fail(tr("The built-in VNC viewer could not start."))
                return
            }
            let source = try String(contentsOf: url, encoding: .utf8)
            currentMachine = machine
            clipboard.reset(available: machine.vncClipboard == true)
            let channel = VMDisplayStream()
            try channel.start(session, target: VMConsole.target(display))
            stream = channel

            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            let scripts = config.userContentController
            scripts.add(self, contentWorld: .defaultClient, name: Self.handler)
            scripts.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentEnd,
                                               forMainFrameOnly: true, in: .defaultClient))
            let web = WKWebView(frame: .zero, configuration: config)
            web.navigationDelegate = self
            webView = web
            // A synthetic HTTPS origin gives the inline document a secure context.
            // No URL is fetched, and CSP disallows all network connections.
            web.loadHTMLString(Self.page, baseURL: URL(string: "https://vaultmonitor.invalid/"))
            startTimeout()
        } catch {
            guard attempt == token, !Task.isCancelled else { return }
            switch error {
            case VNCDestination.Unavailable.changed: fail(tr("The VM changed. Refresh and retry."))
            case VNCDestination.Unavailable.unsupported: fail(tr("No local VNC display is available for this VM."))
            case VNCDestination.Unavailable.offline: fail(tr("Waiting for the VM to start its VNC display."), transient: true)
            default: fail(error.localizedDescription, transient: true)
            }
        }
    }

    func stop() {
        clearTransport()
        preferenceKey = nil
        destination = nil
        session = nil
        retries = VNCRetries()
        keyboardVisible = false
        phase = .idle
    }

    private func clearTransport() {
        attempt = UUID()
        fileSheet = nil
        files?.stop()
        files = nil
        currentMachine = nil
        resizeTimeout?.cancel()
        resizeTimeout = nil
        metrics = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        authenticating = false
        clearModifiers()
        clipboard.reset()
        timeout?.cancel()
        timeout = nil
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: Self.handler, contentWorld: .defaultClient)
        webView?.navigationDelegate = nil
        webView?.stopLoading()
        webView = nil
        stream?.stop()
        stream = nil
    }

    private func fail(_ message: String, transient: Bool = false) {
        let retry = transient && automaticReconnect && !authenticating
        clearTransport()
        guard retry else { phase = .failed(message); return }
        guard session?.connected == true else { phase = .waitingSSH; return }
        guard let seconds = retries.next() else {
            phase = .failed(tr("Automatic reconnect stopped.") + "\n" + message)
            return
        }
        let number = retries.count
        phase = .retrying(attempt: number, seconds: seconds, reason: message)
        let token = attempt
        recoveryTask = Task { [weak self] in
            for remaining in (0..<seconds).reversed() {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard self?.attempt == token, !Task.isCancelled else { return }
                if remaining > 0 { self?.phase = .retrying(attempt: number, seconds: remaining, reason: message) }
            }
            await self?.connect()
        }
    }

    func cancelRetry() {
        guard case .retrying = phase else { return }
        fail(tr("Automatic reconnect stopped."))
    }

    func retryNow() {
        guard destination != nil, session?.connected == true else { return }
        clearTransport()
        retries = VNCRetries()
        phase = .connecting
        recoveryTask = Task { [weak self] in await self?.connect() }
    }

    func waitForSSH() -> Bool {
        guard automaticReconnect, destination != nil, !authenticating else { return false }
        if case .failed = phase { return false }
        clearTransport()
        session = nil
        phase = .waitingSSH
        return true
    }

    func resume(on connection: SSHSession) {
        guard phase == .waitingSSH, automaticReconnect else { return }
        session = connection
        retryNow()
    }

    private func startTimeout() {
        timeout?.cancel()
        let token = attempt
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            guard let self, self.attempt == token, self.phase == .connecting, !Task.isCancelled else { return }
            self.fail(tr("VNC did not connect within 15 seconds. Check the VM display and SSH forwarding."), transient: true)
        }
    }

    func authenticate(_ password: String) {
        guard phase == .password, !password.isEmpty else { return }
        authenticating = true
        phase = .connecting
        startTimeout()
        call("window.viewer.authenticate(password)", arguments: ["password": password])
    }

    enum Key { case escape, f12, ctrlAltDel }

    private var active: Bool { NSApp.isActive && webView?.window?.isKeyWindow == true }

    func sendClipboard(ifChanged: Bool = false) {
        guard phase == .connected, !ifChanged || active,
              let text = clipboard.textToSend(ifChanged: ifChanged) else { return }
        call("window.viewer.clipboard(text)", arguments: ["text": text])
    }

    func typeLine() -> Bool {
        guard phase == .connected, let line = clipboard.lineToType() else { return false }
        clearModifiers()
        focus()
        call("return window.viewer.typeLine(text)", arguments: ["text": line])
        return true
    }

    func send(_ key: Key) {
        switch key {
        case .escape: press(.esc)
        case .f12: press(VNCKey.functions[11])
        case .ctrlAltDel:
            clearModifiers()
            press(.ctrl)
            press(.alt)
            press(.delete)
        }
    }

    func clearModifiers() {
        keyboard = VNCKeyboard()
    }

    func press(_ key: VNCKey) {
        guard phase == .connected, !clipboard.typing else { return }
        sendStrokes(keyboard.press(key))
    }

    func sendModifiers() {
        guard phase == .connected, !clipboard.typing else { return }
        sendStrokes(keyboard.takeModifiers())
    }

    private func sendStrokes(_ strokes: [VNCKeyboard.Stroke]) {
        guard !strokes.isEmpty else { return }
        let keys: [[String: Any]] = strokes.map { ["code": $0.code, "symbol": $0.symbol] }
        call("window.viewer.press(keys)", arguments: ["keys": keys])
        focus()
    }

    private func focus() {
        guard let webView else { return }
        webView.window?.makeFirstResponder(webView)
    }

    func openFiles(using ssh: VMSSHController) {
        guard phase == .connected, let session, session.connected, let currentMachine else { return }
        clearModifiers()
        if files == nil { files = VNCFiles(guest: currentMachine, host: session, ssh: ssh) }
        files?.present()
        fileSheet = files
    }

    func fileSheetDismissed() {
        guard fileSheet == nil else { return }
        files?.hide()
        if phase == .connected { focus() }
    }

    func refreshDisplay() {
        guard phase == .connected else { return }
        call("window.viewer.configure(options)", arguments: ["options": display.parameters])
    }

    func retryResize() {
        guard phase == .connected, display.mode == .dynamic else { return }
        call("window.viewer.retryResize()", arguments: [:])
    }

    private func updateMetrics(_ sample: VNCMetrics) {
        var next = sample
        // WebKit can pause timers on a quiet display. Keep the deadline on
        // the Mac and accept a real framebuffer change even after it expires.
        if sample.resize != .waiting {
            resizeTimeout?.cancel()
            resizeTimeout = nil
        } else if sample.resizeID != metrics?.resizeID {
            resizeTimeout?.cancel()
            resizeTimeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                guard let self, self.metrics?.resizeID == sample.resizeID,
                      self.metrics?.resize == .waiting else { return }
                self.metrics?.resize = .unchanged
            }
        } else if metrics?.resize == .unchanged {
            next.resize = .unchanged
        }
        if metrics != next { metrics = next }
    }

    func screenshot() async throws -> Data {
        guard phase == .connected, metrics?.hasFrame == true, let web = webView else {
            throw Failure(tr("Wait for the first frame from the VM."))
        }
        let encoded: String = await withCheckedContinuation { continuation in
            web.callAsyncJavaScript("return await window.viewer.screenshot()", arguments: [:],
                                    in: nil, in: .defaultClient) { result in
                continuation.resume(returning: (try? result.get() as? String) ?? "")
            }
        }
        guard webView === web, phase == .connected, !Task.isCancelled else { throw CancellationError() }
        let png = try await Task.detached(priority: .userInitiated) { try VNCScreenshot.decode(encoded) }.value
        guard webView === web, phase == .connected, !Task.isCancelled else { throw CancellationError() }
        return png
    }

    private func call(_ code: String, arguments: [String: Any], readNext: Bool = false) {
        guard let webView else { return }
        webView.callAsyncJavaScript(code, arguments: arguments, in: nil, in: .defaultClient) {
            [weak self, weak webView] result in
            guard let self, let webView, self.webView === webView else { return }
            if case .failure = result { self.fail(tr("Unable to process the VNC display."), transient: true) }
            else if readNext { self.read() }
        }
    }

    // Only read the next chunk after WebKit has accepted the previous one.
    private func read() {
        guard let stream else { return }
        stream.read { [weak self, weak stream] data in
            guard let self, let stream, self.stream === stream else { return }
            guard !data.isEmpty else { self.disconnected(); return }
            self.call("window.viewer.receive(chunk)", arguments: ["chunk": data.base64EncodedString()], readNext: true)
        }
    }

    private func disconnected() {
        fail(tr("The display channel closed. Check SSH forwarding and the guest state."), transient: true)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let stream, message.webView === webView, message.frameInfo.isMainFrame,
              let body = message.body as? [String: String], let kind = body["kind"] else { return }
        switch kind {
        case "ready":
            call("window.viewer.configure(options)", arguments: ["options": display.parameters], readNext: true)
        case "metrics":
            guard phase == .connected, let value = body["data"], let sample = VNCMetrics.decode(value) else { return }
            updateMetrics(sample)
        case "send":
            guard let value = body["data"], value.utf8.count <= 131072, let data = Data(base64Encoded: value) else {
                disconnected()
                return
            }
            stream.write(data) { [weak self, weak stream] success in
                if !success, let self, let stream, self.stream === stream { self.disconnected() }
            }
        case "password":
            timeout?.cancel()
            phase = .password
        case "connected":
            timeout?.cancel()
            authenticating = false
            retries.connected()
            phase = .connected
            focus()
        case "clipboard":
            guard phase == .connected, let value = body["data"] else { return }
            clipboard.receive(value, active: active)
        case "clipboardTooLarge":
            clipboard.receive("", active: false)
            clipboard.notice = tr("Clipboard text exceeds 64 KiB.")
        case "clipboardEncoding":
            clipboard.notice = tr("This VNC server does not support Unicode clipboard text.")
        case "typed": clipboard.typing = false
        case "denied": fail(tr("VNC authentication failed. Check the display password."))
        case "unsupported": fail(tr("This VNC authentication method requires an external viewer."))
        case "disconnected": disconnected()
        default: fail(tr("The built-in VNC viewer could not start."))
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard webView === self.webView, action.targetFrame?.isMainFrame == true, action.navigationType == .other,
              let url = action.request.url, ["about:blank", "https://vaultmonitor.invalid/"].contains(url.absoluteString)
        else { return .cancel }
        return .allow
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === self.webView { fail(tr("Unable to process the VNC display."), transient: true) }
    }
}
