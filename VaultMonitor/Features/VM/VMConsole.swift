import SwiftUI
import Network
import Darwin

/// Only a verified loopback display can be reached. A dedicated SSH stdio channel
/// per viewer connection lets us close existing streams as well as the listener.
@MainActor @Observable
final class VMConsole {
    private(set) var endpoint: URL?
    private(set) var error: String?
    private(set) var status: String?
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var channels: [UUID: VMChannel] = [:]

    static func target(_ display: VMDisplay) throws -> String {
        guard ["spice", "vnc"].contains(display.kind), (5900...65535).contains(display.port) else {
            throw Failure(tr("No local VNC or SPICE display is available."))
        }
        return "127.0.0.1:\(display.port)"
    }

    static func resolve(_ machine: VMGuest, on session: SSHSession) async throws -> VMDisplay {
        try session.requireWrite()
        let display = try await VMRequest(.display, machine).send(session, as: VMDisplay.self)
        try Task.checkCancellation()
        guard display == machine.display else { throw Failure(tr("The VM changed. Refresh and retry.")) }
        return display
    }

    func open(_ machine: VMGuest, on session: SSHSession) async {
        stop()
        error = nil
        do {
            let display = try await Self.resolve(machine, on: session)
            let target = try Self.target(display)
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            let server = try NWListener(using: parameters)
            listener = server
            server.stateUpdateHandler = { [weak self, weak server] state in
                Task { @MainActor in
                    guard let self, let server, self.listener === server else { return }
                    switch state {
                    case .ready:
                        if let port = server.port {
                            self.endpoint = URL(string: "\(display.kind)://127.0.0.1:\(port.rawValue)")
                        }
                    case .failed(let issue): self.error = issue.localizedDescription; self.stop()
                    default: break
                    }
                }
            }
            server.newConnectionHandler = { [weak self, weak server] client in
                Task { @MainActor in
                    guard let self, let server, self.listener === server, session.connected, self.channels.count < 12 else {
                        client.cancel()
                        return
                    }
                    let channel = VMChannel(client)
                    let key = UUID()
                    self.channels[key] = channel
                    self.error = nil
                    if display.kind == "vnc" { self.status = tr("Waiting for the VNC display over SSH…") }
                    do {
                        try channel.start(session, target: target, vnc: display.kind == "vnc", ready: { [weak self] in
                            self?.status = tr("VNC display responded over SSH.")
                        }) { [weak self] failure in
                            self?.channels.removeValue(forKey: key)?.stop()
                            if self?.channels.isEmpty == true { self?.status = nil }
                            if let failure { self?.error = failure }
                        }
                    } catch {
                        self.channels.removeValue(forKey: key)?.stop()
                        self.status = nil
                        self.error = error.localizedDescription
                    }
                }
            }
            server.start(queue: .main)
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        for channel in channels.values { channel.stop() }
        channels = [:]
        endpoint = nil
        status = nil
    }
}

/// One SSH stdio forward per viewer. Only external clients need a TCP listener.
@MainActor
final class VMDisplayStream {
    private let process = Process(), input = Pipe(), output = Pipe()
    private let writer = DispatchQueue(label: "VaultMonitor.VMDisplayStream.write")
    private var queued = 0

    func start(_ session: SSHSession, target: String) throws {
        guard session.connected else { throw Failure(tr("The SSH connection is closed.")) }
        process.executableURL = URL(filePath: "/usr/bin/ssh")
        try session.requireWrite()
        process.arguments = ["-W", target] + session.arguments(tty: false)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    }

    func read(_ receive: @escaping @MainActor @Sendable (Data) -> Void) {
        let handle = output.fileHandleForReading
        DispatchQueue.global().async {
            var bytes = [UInt8](repeating: 0, count: 65536)
            let count = (try? handle.readPipeChunk(into: &bytes)) ?? 0
            let data = Data(bytes.prefix(count))
            Task { @MainActor in receive(data) }
        }
    }

    func write(_ data: Data, completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        guard queued + data.count <= 1_048_576 else { completion(false); return }
        queued += data.count
        let handle = input.fileHandleForWriting
        writer.async { [weak self] in
            let ok = (try? handle.write(contentsOf: data)) != nil
            Task { @MainActor in
                self?.queued -= data.count
                completion(ok)
            }
        }
    }

    func stop() {
        if process.isRunning { process.terminate() }
        let handle = input.fileHandleForWriting
        writer.async { try? handle.close() }
    }
}

@MainActor
private final class VMChannel {
    let client: NWConnection
    private let stream = VMDisplayStream()
    private var finish: ((String?) -> Void)?
    private var greeting = Data()
    private var ready: (() -> Void)?
    private var deadline: Task<Void, Never>?

    init(_ client: NWConnection) { self.client = client }

    func start(_ session: SSHSession, target: String, vnc: Bool, ready: @escaping () -> Void,
               finish: @escaping (String?) -> Void) throws {
        self.finish = finish
        try stream.start(session, target: target)
        if vnc {
            self.ready = ready
            deadline = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                self?.finish?(tr("No VNC greeting within 10 seconds. Check the VM display and SSH TCP forwarding."))
            }
        }
        client.stateUpdateHandler = { [weak self] state in
            if case .failed(let error) = state {
                Task { @MainActor in self?.finish?(error.localizedDescription) }
            }
        }
        client.start(queue: .main)
        receive()
        send()
    }

    private func receive() {
        client.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            Task { @MainActor in
                guard let self, self.finish != nil else { return }
                guard let data else { self.finish?(error?.localizedDescription); return }
                self.stream.write(data) { [weak self] success in
                    guard self?.finish != nil else { return }
                    if done || !success || error != nil { self?.finish?(error?.localizedDescription) }
                    else { self?.receive() }
                }
            }
        }
    }

    private func send() {
        stream.read { [weak self] data in
            guard let self, self.finish != nil else { return }
            if data.isEmpty {
                self.finish?(tr("The display channel closed. Check SSH forwarding and the guest state."))
                return
            }
            if let ready = self.ready {
                // The 12-byte RFB version may arrive across separate reads.
                self.greeting.append(data.prefix(12 - self.greeting.count))
                if self.greeting.count == 12 {
                    guard self.greeting.starts(with: "RFB ".utf8), self.greeting.last == 10 else {
                        self.finish?(tr("The selected port did not return a VNC greeting."))
                        return
                    }
                    self.deadline?.cancel()
                    self.ready = nil
                    ready()
                }
            }
            self.client.send(content: data, completion: .contentProcessed { [weak self] error in
                Task { @MainActor in
                    guard self?.finish != nil else { return }
                    if let error { self?.finish?(error.localizedDescription) }
                    else { self?.send() }
                }
            })
        }
    }

    func stop() {
        finish = nil
        deadline?.cancel()
        ready = nil
        client.cancel()
        stream.stop()
    }
}

struct VMConsoleSheet: View {
    let machine: VMGuest
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var tunnel = VMConsole()
    @State private var clientMissing = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            HStack {
                Glyph(name: "display")
                Text(machine.name).font(.dialogTitle)
                Spacer()
                Text(machine.display?.kind.uppercased() ?? "").foregroundStyle(Palette.muted)
            }
            Text(tr("The local SSH tunnel stays open while this window is visible. Other users on this Mac may also reach this port."))
            if let endpoint = tunnel.endpoint {
                Text(endpoint.absoluteString).font(.codeText).textSelection(.enabled)
            } else if tunnel.error == nil { ProgressView().controlSize(.small) }
            if let issue = tunnel.error { Notice(text: issue) }
            else if let status = tunnel.status { Text(status).foregroundStyle(Palette.muted) }
            if clientMissing { Notice(text: tr("Open the address in a compatible VNC or SPICE viewer.")) }
            HStack {
                Button(tr("Close tunnel")) { tunnel.stop(); dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Spacer()
                Button(tr("Open viewer")) {
                    if let endpoint = tunnel.endpoint { clientMissing = !NSWorkspace.shared.open(endpoint) }
                }.buttonStyle(ActionStyle(primary: true)).disabled(tunnel.endpoint == nil)
            }
        }.sheetBody(width: 490)
        .task {
            guard !model.access.locked, model.session === connection else { return }
            await tunnel.open(machine, on: connection)
        }
        .onChange(of: model.sections.vm.feed.value?.machines.first { $0.id == machine.id }?.stamp) {
            tunnel.stop()
            dismiss()
        }
        .onChange(of: model.sections.vm.feed.error) {
            tunnel.stop()
            dismiss()
        }
        .onChange(of: model.sections.vm.feed.value?.machines.first { $0.id == machine.id }?.display) {
            tunnel.stop()
            dismiss()
        }
        .onChange(of: model.access.locked) { if model.access.locked { tunnel.stop(); dismiss() } }
        .onDisappear { tunnel.stop() }
    }
}
