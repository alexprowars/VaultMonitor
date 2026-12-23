import Foundation
import Observation

struct VMImportLocation: Encodable, Sendable, Equatable {
    let pool, poolPath, poolStamp: String
    var directory: String
    var file = "", stamp = ""

    init(_ item: VMPool) {
        pool = item.id
        poolPath = item.path
        poolStamp = item.stamp
        directory = item.path
    }

    func matches(_ item: VMPool) -> Bool {
        item.usable && item.active && item.id == pool && item.stamp == poolStamp && item.path == poolPath
    }

    private struct Query: Encodable {
        let op: String
        let source: VMImportLocation
    }

    func query<Value: Decodable & Sendable>(_ operation: String, on session: SSHSession) async throws -> Value {
        let input = try JSONEncoder().encode(Query(op: operation, source: self))
        let output = try await session.execute(RemoteTool.python(.vmImport), timeout: 60, input: input)
        return try JSONDecoder().decode(Value.self, from: Data(output.utf8))
    }
}

struct VMExportFile: Identifiable, Decodable, Sendable {
    let name, stamp: String
    let bytes: Double
    let directory: Bool
    var id: String { name }

    static func canUpload(_ name: String) -> Bool {
        !name.hasPrefix(".") && name.utf8.count <= 255 && !name.contains("/") && !name.contains("\\")
        && !name.contains(":") && name.rangeOfCharacter(from: .controlCharacters) == nil
        && [".vmx", ".ovf", ".ova", ".vbox", ".conf", ".vma", ".vma.zst", ".vma.gz", ".vma.lzo",
            ".vmdk", ".vdi", ".qcow2", ".raw", ".img"].contains(where: name.lowercased().hasSuffix)
    }
}

struct VMImportPreview: Decodable, Sendable {
    struct Disk: Decodable, Sendable {
        let file, format: String
        let size: Double
    }
    let kind, name, stamp: String
    let cpu, memory: Int
    let efi, windows: Bool
    let disks: [Disk]
    var capacity: Double { disks.reduce(0) { $0 + $1.size } }
}

struct VMImportRequest: Encodable, Sendable {
    let op = "import"
    let source, target: VMImportLocation
    let stamp, name: String
    let cpu, memory: Int
    let efi, windows: Bool
    let bus: String
    let boot: Int
    let network: String

    static func validName(_ value: String) -> Bool {
        value.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9_.-]{0,62}/) != nil
    }

    func resultPaths(_ count: Int) -> [String] {
        (0..<count).map { index in
            let suffix = index == 0 ? "" : "-\(index)"
            return FilePath.join(target.poolPath, name + suffix + ".qcow2")
        }
    }
}

@Observable @MainActor
final class VMImportDraft: Identifiable {
    var source: VMImportLocation
    var target: VMImportLocation
    var files: [VMExportFile] = []
    var preview: VMImportPreview?
    var name = ""
    var cpu = ""
    var memory = ""
    var network = ""
    var efi = false
    var windows = false
    var bus = "sata"
    var boot = 0
    var error: String?
    var loading = false
    var revision = UUID()
    let transfers = TransferQueue()

    private struct Configuration: Equatable {
        let target: VMImportLocation
        let name, cpu, memory, network, bus: String
        let windows, efi: Bool
        let boot: Int
    }
    private var configuration: Configuration {
        Configuration(target: target, name: name, cpu: cpu, memory: memory, network: network,
                      bus: bus, windows: windows, efi: efi, boot: boot)
    }
    private var initial: Configuration?
    private var configuredSource: VMImportLocation?
    private var configuredStamp: String?
    var dirty: Bool { initial.map { $0 != configuration } == true }

    init(pool: VMPool) {
        source = VMImportLocation(pool)
        target = VMImportLocation(pool)
    }

    func navigate(_ directory: String) {
        guard transfers.pending == 0 else { return }
        source.directory = directory
        source.file = ""
        source.stamp = ""
        files = []
        preview = nil
        error = nil
        revision = UUID()
    }

    func select(_ entry: VMExportFile) {
        if entry.directory {
            navigate(FilePath.join(source.directory, entry.name))
        } else {
            source.file = entry.name
            source.stamp = entry.stamp
            error = nil
        }
    }

    func load(on session: SSHSession) async {
        let token = revision
        let location = source
        loading = true
        error = nil
        defer { if token == revision { loading = false } }
        do {
            if location.file.isEmpty {
                let items: [VMExportFile] = try await location.query("list", on: session)
                guard token == revision, !Task.isCancelled else { return }
                files = items
            } else {
                let result: VMImportPreview = try await location.query("inspect", on: session)
                guard token == revision, !Task.isCancelled else { return }
                guard (1...16).contains(result.disks.count), !result.stamp.isEmpty,
                      result.disks.allSatisfy({ $0.size > 0 }) else { throw Failure(tr("Invalid import preview.")) }
                configure(result)
            }
        } catch {
            if token == revision && !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    func configure(_ info: VMImportPreview) {
        preview = info
        // Back returns to the export browser. Reinspect the files before reusing prior choices.
        if configuredSource == source && configuredStamp == info.stamp { return }
        configuredSource = source
        configuredStamp = info.stamp
        name = info.name
        if source.directory == target.poolPath && files.contains(where: { $0.name == info.name + ".qcow2" }) {
            name = String(info.name.prefix(54)) + "-imported"
        }
        cpu = String(info.cpu)
        memory = String(info.memory)
        windows = info.windows
        efi = info.efi
        bus = info.disks.count > 5 || info.disks.first?.file.hasPrefix("drive-virtio") == true ? "virtio" : "sata"
        boot = 0
        network = ""
        initial = configuration
    }

    func request(_ data: VMInventory) throws -> VMImportRequest {
        guard let preview, !loading, transfers.pending == 0, !source.file.isEmpty, !source.stamp.isEmpty,
              data.writable, data.kvm, data.availablePools.contains(where: source.matches),
              data.availablePools.contains(where: target.matches) else {
            throw Failure(tr("The volume or storage pool changed. Check its mount and refresh."))
        }
        guard VMImportRequest.validName(name) else {
            throw Failure(tr("Use 1–63 Latin letters, digits, dots, underscores or hyphens. Start with a letter or digit."))
        }
        guard !data.machines.contains(where: { $0.name == name }) else {
            throw Failure(tr("This name, file or schedule already exists. Nothing was overwritten."))
        }
        guard let cpu = Int(cpu), (1...256).contains(cpu), let memory = Int(memory), (256...4194304).contains(memory),
              preview.disks.indices.contains(boot), bus == "virtio" || (bus == "sata" && preview.disks.count <= 5),
              network.isEmpty || data.networks.contains(where: { $0.active && $0.id == network }) else {
            throw Failure(tr("Check the VM settings, hardware limits and selected resources."))
        }
        return VMImportRequest(source: source, target: target, stamp: preview.stamp, name: name,
                               cpu: cpu, memory: memory, efi: efi, windows: windows, bus: bus, boot: boot, network: network)
    }
}

struct VMImportEvent: Decodable, Sendable {
    enum Stage: String, Decodable, Sendable {
        case checking, unpacking, writing, validating, comparing, publishing, complete

        var title: String {
            switch self {
            case .unpacking: tr("Unpacking archive…")
            case .publishing: tr("Registering VM…")
            case .complete: tr("VM imported")
            default: VMDiskEvent.Stage(rawValue: rawValue)?.title ?? tr("Import VM")
            }
        }
    }

    let stage: Stage
    let index, percent: Int?
    let name, id: String?
    let paths: [String]?

    func confirms(_ request: VMImportRequest, count: Int) -> Bool {
        stage == .complete && name == request.name && UUID(uuidString: id ?? "") != nil && paths == request.resultPaths(count)
    }
}

@Observable @MainActor
final class VMImportJob {
    let request: VMImportRequest
    let count: Int
    private(set) var progress: VMImportEvent?
    private(set) var running = true
    private(set) var cancelled = false
    private(set) var error: String?
    @ObservationIgnored private var task: Task<Void, Never>?

    var cancellable: Bool {
        running && !cancelled && progress?.stage != .publishing && progress?.stage != .complete
    }

    init(_ request: VMImportRequest, count: Int, on session: SSHSession, finished: @escaping @MainActor () -> Void) {
        self.request = request
        self.count = count
        task = Task { [weak self] in
            defer {
                self?.running = false
                self?.task = nil
                finished()
            }
            do {
                let stream: AsyncThrowingStream<VMImportEvent, Error> = RemoteTool.Script.vmImport.events(
                    for: request, on: session, invalid: tr("Invalid import status."))
                for try await event in stream {
                    try Task.checkCancellation()
                    self?.progress = event
                }
                try Task.checkCancellation()
                guard self?.progress?.confirms(request, count: count) == true else {
                    throw Failure(tr("The server did not confirm the import. Refresh the VM list."))
                }
            } catch {
                if !Task.isCancelled { self?.error = error.localizedDescription }
            }
        }
    }

    func cancel() {
        guard cancellable else { return }
        cancelled = true
        task?.cancel()
    }

    deinit { task?.cancel() }
}
