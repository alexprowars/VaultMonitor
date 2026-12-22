import Foundation
import Observation

@MainActor @Observable
final class VMViewModel {
    var section: VMSection = .machines
    var selected = ""
    var poolID = ""
    var query = ""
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

    func poll(_ session: SSHSession, revision: UUID) async {
        var request = VMRequest(.inventory)
        request.section = section.rawValue
        request.id = section == .snapshots ? selected : ""
        let cadence = [.machines, .monitoring, .console, .usb, .agent].contains(section) ? 4 : 15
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
        if !response.machines.contains(where: { $0.id == selected }) {
            selected = response.machines.first?.id ?? ""
        }
        if !response.availablePools.contains(where: { $0.id == poolID }) {
            poolID = response.availablePools.first?.id ?? ""
        }
    }

    func open(_ action: VMAction, guest: VMGuest? = nil, configure: (inout VMRequest) -> Void = { _ in }) {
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
        let output = try await session.execute(RemoteTool.python(.vm), timeout: 30, input: JSONEncoder().encode(self))
        return try JSONDecoder().decode(T.self, from: Data(output.utf8))
    }
}
