import Foundation
import Observation

@MainActor @Observable
final class VMViewModel {
    private(set) var section: VMSection = .machines
    private var lastSetting: VMSection = .processor
    private var searches: [VMSection: String] = [:]
    let machinePosition = RecordListPosition<String>()
    let navigation = DraftNavigation()
    var processor: VMProcessorDraft?
    var resourceTab: VMResourceTab = .hardware
    var selected = ""
    var poolID = ""
    var query: String {
        get { searches[section] ?? "" }
        set { searches[section] = newValue }
    }
    var editor: VMRequest?
    var console: VMGuest?
    var isoPool: VMPool?
    var isoDownload: ISODownload?
    var diskTarget: VMDiskTarget?
    var shareEditor: VMShareDraft?
    var diskJob: VMDiskJob?
    var importDraft: VMImportDraft?
    var importJob: VMImportJob?
    var diskBusy: Bool { diskJob?.running == true || importJob?.running == true }
    var downloading: Bool { isoDownload?.status == .running }
    @ObservationIgnored private var viewers = VNCWindows()
    let feed = Feed<VMInventory>()
    private(set) var history: [String: [VMPoint]] = [:]
    private var previous: VMInventory?

    var current: VMGuest? { feed.value?.machines.first { $0.id == selected } }

    func navigate(to destination: VMSection, guestID: String? = nil) {
        let target = guestID ?? selected
        guard destination != section || target != selected else { return }
        navigation.request(dirty: processor?.dirty == true) { [weak self] in
            guard let self else { return }
            self.processor = nil
            self.selected = target
            self.section = destination
            if destination.guestTab == .settings { self.lastSetting = destination }
        }
    }

    func show(_ tab: VMGuestTab) {
        switch tab {
        case .overview: navigate(to: .monitoring)
        case .console: navigate(to: .console)
        case .snapshots: navigate(to: .snapshots)
        case .backups: navigate(to: .guestBackups)
        case .settings: navigate(to: lastSetting)
        }
    }

    func poll(_ session: SSHSession, revision: UUID) async {
        var request = VMRequest(.inventory)
        request.section = section.inventorySection
        request.id = section == .snapshots ? selected : ""
        let cadence = ["machines", "monitoring", "console", "usb", "agent"].contains(request.section) ? 4 : 15
        await feed.poll(every: cadence, revision: revision) {
            let response = try await request.send(session, as: VMInventory.self)
            try Task.checkCancellation()
            self.record(response)
            return response
        }
    }

    func record(_ response: VMInventory) {
        let old = previous
        let elapsed = response.timestamp - (old?.timestamp ?? response.timestamp)
        var fresh: [String: [VMPoint]] = [:]
        for machine in response.machines where machine.active {
            let prior = old?.machines.first { $0.id == machine.id }
            let keep = prior?.boot == machine.boot && elapsed > 0 && elapsed < 60
            let point = VMPoint(machine, previous: keep ? prior : nil, seconds: elapsed)
            fresh[machine.id] = (keep ? Array((history[machine.id] ?? []).suffix(59)) : []) + [point]
        }
        history = fresh
        previous = response
        // Never silently move a guest page or its pending changes to another VM.
        if selected.isEmpty || (section.guestTab == nil && !response.machines.contains(where: { $0.id == selected })) {
            selected = response.machines.first?.id ?? ""
        }
        if !response.availablePools.contains(where: { $0.id == poolID }) {
            poolID = response.availablePools.first?.id ?? ""
        }
    }

    func open(_ action: VMAction, guest: VMGuest? = nil, tab: VMResourceTab = .hardware,
              configure: (inout VMRequest) -> Void = { _ in }) {
        resourceTab = tab
        var draft = VMRequest(action, guest)
        if [.create, .clone, .restore, .newDisk, .grow, .newTemplate, .captureTemplate].contains(action),
           let pool = feed.value?.availablePools.first(where: { $0.id == poolID }) { draft.select(pool) }
        if action == .adapter {
            draft.network = feed.value?.networks.first { $0.active && $0.name == guest?.networks.first }?.id ?? ""
        }
        if action == .create || action == .newTemplate {
            draft.network = feed.value?.networks.first { $0.active && $0.name == "default" }?.id ?? ""
        }
        if action == .clone { draft.name = (guest?.name ?? "") + "-copy" }
        if action == .captureTemplate { draft.name = guest?.name ?? "" }
        configure(&draft)
        editor = draft
    }

    func matches(_ text: String) -> Bool { query.isEmpty || text.localizedCaseInsensitiveContains(query) }

    func isCurrent(_ file: VMFile, in pool: VMPool, owner: VMGuest?) -> Bool {
        guard !diskBusy, feed.error == nil, let data = feed.value, data.writable, poolID == pool.id,
              data.availablePools.contains(where: { $0.id == pool.id && $0.stamp == pool.stamp }),
              data.files.contains(where: { $0.pool == pool.id && $0.id == file.id && $0.stamp == file.stamp }) else { return false }
        let current = data.owner(of: file)
        return current?.id == owner?.id && current?.stamp == owner?.stamp && current?.state == owner?.state
    }

    /// Direct row and inspector commands use the same live inventory.
    /// Ignore changing resource counters, but never retarget a replacement VM.
    func rowChange(_ request: VMRequest) throws -> RemoteChange {
        let id = request.id, stamp = request.stamp
        let original = feed.value?.machines.first { $0.id == id }
        let pool = feed.value?.pools.first { $0.id == id }
        let network = feed.value?.networks.first { $0.id == id }
        return try request.change().requiring(feed) { [weak self] data in
            guard self?.diskBusy == false, data.writable else { return false }
            switch request.op {
            case .poolStart, .poolStop, .poolAuto, .poolRemove, .refreshPool:
                guard let pool else { return false }
                return data.pools.contains { $0.id == id && $0.stamp == stamp && $0.active == pool.active && $0.auto == pool.auto }
            case .netStart, .netStop, .netAuto, .netRemove:
                guard let network else { return false }
                return data.networks.contains { $0.id == id && $0.stamp == stamp && $0.active == network.active && $0.auto == network.auto }
            case .deleteTemplate:
                return request.template != nil && data.templates.contains { $0.reference == request.template }
            case .unschedule:
                return data.jobs.contains { $0.id == id && $0.stamp == stamp }
            case .deleteBackup:
                return data.backups.contains { $0.id == id && $0.stamp == stamp && $0.mount == request.mount && $0.device == request.mountDevice }
            default:
                guard let original, let guest = data.machines.first(where: { $0.id == id }),
                      guest.stamp == stamp, guest.state == original.state, guest.boot == original.boot,
                      guest.auto == original.auto, guest.persistent == original.persistent else { return false }
                if request.op == .deleteSnapshot || request.op == .revert {
                    return data.snapshotOwner == id && data.snapshots.contains { $0.id == request.name && $0.stamp == request.token }
                }
                if [.start, .pause, .resume, .reboot, .shutdown].contains(request.op) {
                    return guest.power.contains(request.op)
                }
                return true
            }
        }
    }

    func quarantineChange(_ file: VMFile, in pool: VMPool) throws -> RemoteChange {
        var request = VMRequest(.removeFile)
        request.select(file)
        request.select(pool)
        return try request.change().requiring { [weak self] in
            self?.isCurrent(file, in: pool, owner: nil) == true
        }
    }

    static func serialCommand(id: String) throws -> String {
        guard UUID(uuidString: id)?.uuidString.lowercased() == id else { throw Failure(tr("Invalid VM identifier.")) }
        return "exec virsh -c qemu:///system console --safe " + id
    }

    func serial(_ machine: VMGuest, workspace: Workspace) {
        do { workspace.newTab(title: machine.name, command: try Self.serialCommand(id: machine.id)) }
        catch { workspace.error = error.localizedDescription }
    }

    func openVNC(_ machine: VMGuest, on session: SSHSession, files: VNCFileAccess) {
        viewers.show(machine, on: session, files: files)
    }

    func suspendViewers() -> VNCWindows {
        let open = viewers
        viewers = VNCWindows()
        open.suspend()
        return open
    }

    func resumeViewers(_ open: VNCWindows, on session: SSHSession) {
        viewers = open
        viewers.resume(on: session)
    }

    func closeViewers() { viewers.close() }
}

extension VMRequest {
    func send<T: Decodable & Sendable>(_ session: SSHSession, as: T.Type) async throws -> T {
        var request = self
        if session.profile.readOnly { request.readOnly = true }
        let output = try await session.execute(RemoteTool.python(.vm), timeout: 30, input: JSONEncoder().encode(request))
        return try JSONDecoder().decode(T.self, from: Data(output.utf8))
    }
}
