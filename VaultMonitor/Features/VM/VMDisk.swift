import Foundation
import Observation

enum VMDiskFormat: String, Codable, Sendable {
    case raw, qcow2
    var other: Self { self == .raw ? .qcow2 : .raw }
    var title: String { rawValue.uppercased() }
}

enum VMDiskMode: String, Encodable, Sendable {
    case compact, compress, convert

    var title: String {
        switch self {
        case .compact: tr("Compact")
        case .compress: tr("Compress")
        case .convert: tr("Convert")
        }
    }

    var explanation: String {
        switch self {
        case .compact: tr("Skips zero-filled blocks. To release space from deleted files, run TRIM in the running VM first.")
        case .compress: tr("Skips zero-filled blocks and compresses QCOW2 data. New writes may use more space.")
        case .convert: tr("Creates a verified copy in the same pool. The original disk is kept.")
        }
    }
}

struct VMDiskInfo: Decodable, Sendable {
    let stamp, suggestion: String
    let format: VMDiskFormat
    let virtual, allocated, available, estimate: Double
    var modes: [VMDiskMode] { format == .raw ? [.compact, .convert] : [.compact, .compress, .convert] }
}

struct VMDiskTarget: Identifiable {
    let id = UUID()
    let guestName: String?
    let request: VMDiskRequest
    var filename: String { (request.image as NSString).lastPathComponent }

    init(pool: VMPool, image: String, imageStamp: String = "", guest: VMGuest? = nil, device: String = "") {
        guestName = guest?.name
        request = VMDiskRequest(pool: pool.id, poolPath: pool.path, poolStamp: pool.stamp,
                                id: guest?.id ?? "", stamp: guest?.stamp ?? "", device: device,
                                image: image, imageStamp: imageStamp)
    }

    func inspect(_ session: SSHSession) async throws -> VMDiskInfo {
        let response = try await session.execute(RemoteTool.python(.vm), timeout: 130, input: JSONEncoder().encode(request))
        return try JSONDecoder().decode(VMDiskInfo.self, from: Data(response.utf8))
    }

    func operation(_ info: VMDiskInfo, mode: VMDiskMode, output: String, compressed: Bool,
                   switchGuest: Bool) -> VMDiskRequest? {
        guard info.modes.contains(mode), !info.stamp.isEmpty,
              request.imageStamp.isEmpty || request.imageStamp == info.stamp else { return nil }
        var job = request
        job.op = "diskRun"
        job.imageStamp = info.stamp
        job.mode = mode
        if mode == .convert {
            guard VMDiskRequest.validName(output, format: info.format.other), output != filename else { return nil }
            job.output = output
            job.compressed = compressed && info.format.other == .qcow2
            job.switchGuest = switchGuest && !request.id.isEmpty
        }
        return job
    }
}

struct VMDiskRequest: Encodable, Sendable {
    let pool, poolPath, poolStamp, id, stamp, device, image: String
    var imageStamp: String
    var op = "diskInfo", output = ""
    var mode: VMDiskMode = .compact
    var compressed = false, switchGuest = false

    var destination: String { mode == .convert ? FilePath.join(poolPath, output) : image }

    static func validName(_ name: String, format: VMDiskFormat) -> Bool {
        !name.hasPrefix(".") && name.utf8.count <= 255 && !name.contains("/") && !name.contains("\\")
            && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
            && name.rangeOfCharacter(from: .controlCharacters) == nil
            && name.lowercased().hasSuffix("." + format.rawValue)
    }

    func events(on session: SSHSession) -> AsyncThrowingStream<VMDiskEvent, Error> {
        RemoteTool.Script.vm.events(for: self, on: session, invalid: tr("Invalid disk operation status."))
    }
}

struct VMDiskEvent: Decodable, Sendable {
    enum Stage: String, Decodable, Sendable {
        case checking, writing, validating, comparing, publishing, complete

        var title: String {
            switch self {
            case .checking: tr("Checking source disk…")
            case .writing: tr("Writing disk copy…")
            case .validating: tr("Checking disk structure…")
            case .comparing: tr("Comparing disk contents…")
            case .publishing: tr("Saving verified disk…")
            case .complete: tr("Disk verified")
            }
        }
    }

    let stage: Stage
    let percent: Int?
    let before, after: Double?
    let switched, changed: Bool?
    let path: String?

    func confirms(_ request: VMDiskRequest) -> Bool {
        guard stage == .complete, path == request.destination, let before, let after,
              before >= 0, after >= 0, let switched, let changed, !switched || request.switchGuest else { return false }
        if request.mode == .convert { return changed }
        return changed ? after < before : after == before
    }
}

@MainActor @Observable
final class VMDiskJob {
    let request: VMDiskRequest
    private(set) var progress: VMDiskEvent?
    private(set) var error: String?
    private(set) var running = true
    private(set) var cancelled = false
    @ObservationIgnored private var task: Task<Void, Never>?

    var cancellable: Bool {
        running && !cancelled && progress?.stage != .publishing && progress?.stage != .complete
    }

    init(_ request: VMDiskRequest, on session: SSHSession, finished: @escaping @MainActor () -> Void) {
        self.request = request
        task = Task { [weak self] in
            defer {
                self?.running = false
                self?.task = nil
                finished()
            }
            do {
                for try await event in request.events(on: session) {
                    try Task.checkCancellation()
                    self?.progress = event
                }
                try Task.checkCancellation()
                guard self?.progress?.confirms(request) == true else {
                    throw Failure(tr("The server did not confirm the result. Refresh the disk list."))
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
