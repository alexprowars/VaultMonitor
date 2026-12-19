import Foundation
import Observation

@MainActor @Observable
final class FileBrowser {
    let local = FilePane(NSHomeDirectory())
    let remote = FilePane(".")
    var sambaPath: String?
    var editor: DocumentDraft?
    var preview: FilePreview?
    var external: [ExternalDocument] = []
    func monitor(_ edit: ExternalDocument, on connection: SSHSession, access: AppLock) {
        edit.watch(connection, access: access) { [weak self] in self?.refresh() }
    }
    var progress = ""
    var notice: String?
    private var work: Task<Void, Never>?
    var busy: Bool { work != nil }
    let transfers = TransferQueue()

    init() { transfers.onChange = { [weak self] in self?.refresh() } }
    func cancel() { work?.cancel() }
    func shutdown() {
        cancel()
        preview = nil
        for edit in external { edit.stop() }
        external = []
        transfers.shutdown()
    }

    func run(_ title: String, work block: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        notice = nil
        progress = title
        work = Task {
            defer { work = nil; refresh() }
            do { try await block() }
            catch { if !Task.isCancelled { notice = error.localizedDescription } }
        }
    }

    func refresh() {
        local.current.request = UUID()
        remote.current.request = UUID()
    }

    func copy(_ items: [FileEntry], upload: Bool, session: SSHSession) {
        let target = (upload ? remote : local).current
        guard target.ready, !items.isEmpty else { return }
        for item in items {
            transfers.enqueue(TransferRequest(source: item.path, destination: FilePath.join(target.path, item.name),
                                              fromServer: !upload, toServer: upload), session: session)
        }
    }
}
