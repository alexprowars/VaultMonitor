import Foundation
import Observation
import SwiftData

@MainActor @Observable
final class Workspace {
    var palette = false
    var paletteSelection: PaletteEntry?
    var utility: ServerUtility?
    let connector: SSHConnector
    let guestSSH: VMSSHController
    private var expectedPower: (action: ServerUtility, boot: String, expires: Date)?
    @ObservationIgnored private var suspendedViewers: VNCWindows?
    let sectionRequests = SectionRequests()
    var page: Page = .dashboard {
        didSet {
            if oldValue != page { sectionRequests.cancel() }
            if oldValue != .terminal && page == .terminal { pageBeforeTerminal = oldValue }
            if oldValue != page, page != .terminal {
                let previous = oldValue == .terminal ? pageBeforeTerminal : oldValue
                inspection = sections.switchInspector(from: previous, to: page, selection: inspection)
            }
        }
    }
    private var pageBeforeTerminal: Page = .dashboard
    private(set) var terminalDocked = false
    var terminal: TerminalTabs { sections.terminal }
    var inspectorVisible = false
    var inspection: Inspection?
    private(set) var sections: SessionModels
    var dockerHistory: DockerHistory { sections.docker.history }
    var history: DashboardHistory { sections.dashboard.history }
    var files: FileBrowser { sections.files }
    var operationFinderURL: URL?
    var operationResult: String? {
        didSet { if operationResult == nil { operationFinderURL = nil } }
    }

    func inspect(_ item: Inspection) {
        inspection = item
        inspectorVisible = true
    }

    func openLogs(_ source: LogSource) {
        sections.logs.source = source
        page = .logs
        inspectorVisible = false
    }

    func newTab(title: String? = nil, command: String? = nil) {
        guard session?.profile.readOnly == false, !access.locked else { return }
        terminal.open(title: title, command: command)
        if page != .terminal { terminalDocked = true }
    }

    func closeTab(_ id: UUID) {
        if terminal.close(id) { setTerminalDocked(false) }
    }

    let widgets: WidgetPublisher
    let backgroundMetrics = BackgroundMetrics()
    let access: AppLock
    var packageJob: PackageJob?
    var pendingChange: RemoteChange?
    private(set) var changing = false

    func authorize(_ title: String, on connection: SSHSession) async throws {
        try connection.requireWrite()
        guard session === connection, !access.locked else { throw CancellationError() }
        try await access.verifyChange(title + " · " + connection.server.name)
        try Task.checkCancellation()
        guard session === connection, !access.locked else { throw CancellationError() }
    }

    func startPackage(_ job: PackageJob, before: (() -> Void)? = nil) {
        guard let connection = session, packageJob == nil, !changing else { return }
        Task {
            do {
                try await authorize(job.title, on: connection)
                guard packageJob == nil, !changing else { return }
                before?()
                packageJob = job
            } catch { if session === connection { self.error = error.localizedDescription } }
        }
    }

    func changeAgent(_ request: AgentRequest, on connection: SSHSession) async throws -> AgentStatus {
        guard session === connection, !access.locked else { throw CancellationError() }
        guard !changing, packageJob == nil else { throw Failure(tr("Wait for the previous operation to finish.")) }
        changing = true
        defer { if session === connection { changing = false } }
        if request.action != .status { try await authorize(request.action.title, on: connection) }
        let response = try await request.send(connection)
        guard session === connection else { throw CancellationError() }
        refreshID = UUID()
        return response
    }

    private func cancelWindowRequests() {
        sectionRequests.cancel()
        connector.cancel()
        guestSSH.cancel()
        cancelViewerRecovery()
    }

    func lock() {
        guard access.enabled else { return }
        access.lock()
        backgroundMetrics.stop()
        widgets.clear()
        cancelWindowRequests()
        sections.vm.closeViewers()
        sections.vm.console = nil
        sections.vm.editor = nil
        sections.vm.isoPool = nil
        sections.vm.diskTarget = nil
        sections.vm.importDraft?.transfers.shutdown()
        sections.vm.importDraft = nil
        sections.vm.shareEditor = nil
        session?.invalidateReads()
        paletteSelection = nil
        palette = false
        utility = nil
        editor = nil
        showSettings = false
        pendingChange = nil
        confirmDisconnect = false
        afterDisconnect = nil
    }

    func propose(_ make: () throws -> RemoteChange) {
        guard session != nil, !access.locked else { return }
        guard session?.profile.readOnly == false else { error = tr("This connection is read only."); return }
        guard !changing else { error = tr("Wait for the previous operation to finish."); return }
        do {
            let change = try make()
            guard change.isAvailable() else { error = tr("Unavailable"); return }
            pendingChange = change
        } catch { self.error = error.localizedDescription }
    }

    func apply(_ change: RemoteChange, on connection: SSHSession, onSuccess: (@MainActor (String) -> Void)? = nil,
               onFailure: (@MainActor (String) -> Void)? = nil,
               completion: @escaping @MainActor () -> Void = {}) {
        func fail(_ message: String) {
            if let onFailure { onFailure(message) }
            else { error = message }
        }
        guard session === connection, !changing, !access.locked else {
            completion()
            return
        }
        if connection.profile.readOnly {
            pendingChange = nil
            fail(tr("This connection is read only."))
            completion()
            return
        }
        guard change.isAvailable() else {
            pendingChange = nil
            fail(tr("Unavailable"))
            completion()
            return
        }
        changing = true
        pendingChange = nil
        Task {
            defer {
                if session === connection { changing = false }
                completion()
            }
            do {
                try await authorize(change.title, on: connection)
                if let (check, process) = change.processCheck {
                    _ = try await process.verified(in: connection.execute(check))
                }
                if let original = change.previousCron {
                    let current = try await Crontab.read(on: connection)
                    guard current.text == original else {
                        throw Failure(tr("The schedule changed on the server. Refresh the list and try editing again."))
                    }
                }
                try await change.validateBeforeExecution?()
                guard session === connection, !access.locked else { return }
                guard change.isAvailable() else { throw Failure(tr("Unavailable")) }
                let output = try await connection.execute(change.command, timeout: change.timeout, input: change.input)
                guard session === connection else { return }
                if let title = change.resultMessage?(output) ?? change.success {
                    operationFinderURL = change.finderURL
                    operationResult = title + (change.showOutput && !output.isEmpty ? "\n\n" + String(output.suffix(2048)) : "")
                }
                onSuccess?(output)
                // Invalidate snapshots only. Inspectors tied to a live record
                // resolve the same selection when the refreshed list arrives.
                if case .details(_, _, nil, _, _) = inspection { inspection = nil }
                refreshID = UUID()
            } catch {
                if session === connection { fail(error.localizedDescription) }
            }
        }
    }

    let settings = SettingsViewModel()
    let servers = ServersViewModel()
    var editor: Server?
    var showSettings = false
    var error: String?
    var confirmDisconnect = false
    var refreshID = UUID() {
        didSet {
            session?.invalidateReads()
            sections.docker.resetChecks()
        }
    }

    private(set) var session: SSHSession? {
        didSet {
            guard oldValue !== session else { return }
            backgroundMetrics.stop()
            widgets.clear()
            guestSSH.cancel()
            sections.vm.closeViewers()
            sections.vm.isoDownload?.cancel()
            sections.vm.diskJob?.cancel()
            sections.vm.importDraft?.transfers.shutdown()
            sections.vm.importJob?.cancel()
            oldValue?.close()
            sectionRequests.cancel()
            utility = nil
            paletteSelection = nil
            palette = false
            terminal.reset()
            packageJob?.shell.stop()
            packageJob = nil
            pendingChange = nil
            changing = false
            inspection = nil
            inspectorVisible = false
            operationResult = nil
            files.shutdown()
            sections = SessionModels(server: session?.profile.id, preferences: preferences)
            terminalDocked = false
            if session == nil && page == .terminal { page = pageBeforeTerminal }
        }
    }
    private let preferences: UserDefaults
    private var startupHandled = false
    private(set) var windowClosed = false
    private var afterDisconnect: Server?
    private var nextKeyEncrypted = false

    init(session: SSHSession? = nil, configFile: URL? = nil, trustFile: URL = SSHSession.trustFile,
         access: AppLock = AppLock(), preferences: UserDefaults = .standard, guestSSH: VMSSHController? = nil,
         widgets: WidgetPublisher = WidgetPublisher()) {
        self.preferences = preferences
        self.widgets = widgets
        sections = SessionModels(server: session?.profile.id, preferences: preferences)
        self.access = access
        self.guestSSH = guestSSH ?? VMSSHController(preferences: preferences,
            trustFile: trustFile.deletingLastPathComponent().appending(path: "vm_known_hosts"))
        self.session = session
        connector = SSHConnector(configFile: configFile, trustFile: trustFile)
    }

    func setTerminalDocked(_ visible: Bool) {
        guard session?.profile.readOnly == false, !access.locked else { return }
        if page == .terminal { page = pageBeforeTerminal }
        terminalDocked = visible
    }

    func windowDidClose() {
        guard !windowClosed else { return }
        windowClosed = true
        if access.enabled {
            lock()
            return
        }
        cancelWindowRequests()
        guard let session else { return }
        backgroundMetrics.start(on: session, history: history, widgets: widgets, preferences: preferences)
    }

    func windowDidOpen() {
        guard windowClosed else { return }
        backgroundMetrics.stop()
        windowClosed = false
    }

    func connectAtLaunch(in context: ModelContext) {
        guard !windowClosed, !startupHandled, !access.locked else { return }
        startupHandled = true
        guard session == nil, connector.connecting == nil,
              let value = preferences.string(forKey: Preferences.startupServerKey),
              let id = UUID(uuidString: value) else { return }
        do {
            guard let profile = try context.fetch(FetchDescriptor<SavedServer>(predicate: #Predicate { $0.id == id })).first else {
                preferences.removeObject(forKey: Preferences.startupServerKey)
                return
            }
            var encrypted = false
            if let keyID = profile.keyID {
                guard let key = try context.fetch(FetchDescriptor<SSHKey>(predicate: #Predicate { $0.id == keyID })).first else {
                    throw Failure(tr("Key unavailable"))
                }
                encrypted = key.encrypted
            }
            request(profile.value, encrypted: encrypted)
        } catch { self.error = error.localizedDescription }
    }

    func request(_ server: Server, encrypted: Bool) {
        guard !windowClosed, connector.connecting == nil, !access.locked else { return }
        if session?.server.id == server.id { page = .dashboard; return }
        if session != nil {
            afterDisconnect = server
            nextKeyEncrypted = encrypted
            confirmDisconnect = true
        } else {
            connect(server, encrypted: encrypted, mode: .manual)
        }
    }

    func requestDisconnect() {
        afterDisconnect = nil
        confirmDisconnect = true
    }

    func disconnectAndSwitch() {
        shutdown()
        if let next = afterDisconnect {
            afterDisconnect = nil
            request(next, encrypted: nextKeyEncrypted)
        }
    }

    private func connect(_ server: Server, encrypted: Bool, mode: SSHConnector.Mode) {
        guard !windowClosed, session == nil, !access.locked else { return }
        connector.start(server, encrypted: encrypted, mode: mode) { [weak self] result in
            switch result {
            case .success(let connection):
                guard let self, !self.windowClosed, !self.access.locked, self.session == nil else { connection.close(); return }
                self.session = connection
                switch mode {
                case .manual:
                    if self.page == .servers { self.page = .dashboard }
                case .reconnect(let boot):
                    if let viewers = self.suspendedViewers {
                        self.suspendedViewers = nil
                        self.sections.vm.resumeViewers(viewers, on: connection)
                    }
                    if boot != nil { self.operationResult = tr("The server rebooted. SSH is connected again.") }
                }
            case .failure(let error):
                self?.cancelViewerRecovery()
                self?.error = error.localizedDescription
            }
        }
    }

    private func cancelViewerRecovery() {
        suspendedViewers?.close()
        suspendedViewers = nil
    }

    func shutdown() {
        cancelViewerRecovery()
        expectedPower = nil
        connector.cancel()
        session = nil
    }

    func power(_ action: ServerUtility, on connection: SSHSession) async throws {
        guard let command = action.powerCommand, session === connection, !changing, !access.locked else { throw CancellationError() }
        changing = true
        defer { if session === connection { changing = false } }
        try await authorize(action.title, on: connection)
        let boot = try await connection.inspect(RecoveryStatus.bootCommand).trimmingCharacters(in: .whitespacesAndNewlines)
        guard session === connection, !access.locked, UUID(uuidString: boot) != nil else { throw Failure(tr("Could not verify the Linux boot ID.")) }
        try Task.checkCancellation()
        expectedPower = (action, boot, Date().addingTimeInterval(120))
        do { _ = try await connection.execute(command) }
        catch {
            if connection.connected { expectedPower = nil; throw error }
        }
    }

    func watch(_ connection: SSHSession) async {
        while !Task.isCancelled && !windowClosed && session === connection {
            if !connection.connected {
                let plan = expectedPower.flatMap { $0.expires > .now ? $0 : nil }
                expectedPower = nil
                let reconnect = !access.locked && plan?.action != .poweroff &&
                    (plan?.action == .reboot || preferences.object(forKey: "autoReconnect") as? Bool != false)
                if reconnect { suspendedViewers = sections.vm.suspendViewers() }
                session = nil
                if plan?.action == .poweroff {
                    operationResult = tr("SSH disconnected after the shutdown request.")
                } else if reconnect {
                    connect(connection.profile, encrypted: connection.needsPhrase, mode: .reconnect(previousBoot: plan?.boot))
                } else {
                    error = tr("The connection to \(connection.server.name) was lost. Check your network and reconnect.")
                }
                return
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }
}
