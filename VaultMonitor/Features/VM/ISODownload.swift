import Foundation
import Observation

enum ISOSource: String, CaseIterable, Identifiable, Sendable {
    case debian, ubuntu, fedora, url
    var id: String { rawValue }
    var title: String {
        switch self {
        case .debian: "Debian"
        case .ubuntu: "Ubuntu"
        case .fedora: "Fedora"
        case .url: tr("From URL")
        }
    }

    func catalog(on session: SSHSession) async throws -> ISOCatalog {
        let data = try JSONEncoder().encode(["op": "catalog", "distro": rawValue])
        let output = try await session.execute(RemoteTool.python(.iso), timeout: 36, input: data)
        let catalog = try JSONDecoder().decode(ISOCatalog.self, from: Data(output.utf8))
        guard !catalog.images.isEmpty, catalog.images.allSatisfy({
            $0.url.hasPrefix("https://") && ISORequest.validChecksum($0.sha256) && ISORequest.validName($0.name)
        }) else { throw Failure(tr("The server could not load the official ISO list. Check its internet access and try again.")) }
        return catalog
    }
}

struct ISOCatalog: Decodable, Sendable {
    struct Image: Decodable, Identifiable, Sendable {
        let version, edition, name, url, sha256: String
        let size: UInt64?
        var id: String { url }
    }
    let images: [Image]
    let partial: Bool
}

struct ISORequest: Encodable, Sendable {
    let op = "download"
    let pool, poolPath, poolStamp: String
    let url, name, sha256: String
    let size: UInt64?

    static func validChecksum(_ value: String) -> Bool {
        value.wholeMatch(of: /[0-9a-fA-F]{64}/) != nil
    }

    static func validName(_ name: String) -> Bool {
        name.lowercased().hasSuffix(".iso") && !name.hasPrefix(".") && name.utf8.count <= 255
            && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
            && !name.contains("/") && !name.contains("\\")
            && name.rangeOfCharacter(from: .controlCharacters) == nil
    }

    static func link(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.rangeOfCharacter(from: .controlCharacters) == nil, !text.contains("\\"),
              let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()),
              let host = url.host, !host.isEmpty, host.lowercased() != "localhost",
              url.user == nil, url.password == nil, url.fragment == nil, url.absoluteString.utf8.count <= 8192,
              (1...65535).contains(url.port ?? 443) else { return nil }
        return url
    }

    static func suggestedName(_ input: String) -> String {
        guard let url = link(input), !url.hasDirectoryPath, validName(url.lastPathComponent) else { return "" }
        return url.lastPathComponent
    }

    init?(pool: VMPool, url: String, name: String, sha256: String, size: UInt64? = nil) {
        let check = sha256.trimmingCharacters(in: .whitespacesAndNewlines)
        guard pool.usable, pool.active, Self.validName(name), let link = Self.link(url),
              check.isEmpty || Self.validChecksum(check) else { return nil }
        self.pool = pool.id
        poolPath = pool.path
        poolStamp = pool.stamp
        self.url = link.absoluteString
        self.name = name
        self.sha256 = check.lowercased()
        self.size = size
    }

    func events(on session: SSHSession) -> AsyncThrowingStream<ISOProgress, Error> {
        RemoteTool.Script.iso.events(for: self, on: session, invalid: tr("The server sent an invalid download status."))
    }
}

struct ISOProgress: Decodable, Sendable {
    let bytes: UInt64
    let total: UInt64?
    let rate: Double
    let sha256: String?

    func confirms(_ request: ISORequest) -> Bool {
        guard let sha256, ISORequest.validChecksum(sha256), bytes > 0, bytes == total,
              request.size == nil || request.size == bytes else { return false }
        return request.sha256.isEmpty || request.sha256 == sha256
    }
}

@MainActor @Observable
final class ISODownload {
    enum Status: Equatable {
        case running, complete, cancelled, failed(String)
    }

    let name, directory: String
    let checkingHash: Bool
    private(set) var progress: ISOProgress?
    private(set) var status = Status.running
    @ObservationIgnored private var task: Task<Void, Never>?

    init(_ request: ISORequest, on session: SSHSession, finished: @escaping @MainActor () -> Void) {
        name = request.name
        directory = request.poolPath
        checkingHash = !request.sha256.isEmpty
        task = Task { [weak self] in
            defer { self?.task = nil }
            do {
                for try await event in request.events(on: session) {
                    try Task.checkCancellation()
                    self?.progress = event
                }
                try Task.checkCancellation()
                guard self?.progress?.confirms(request) == true else {
                    throw Failure(tr("The server did not confirm the ISO download. Refresh the image list."))
                }
                self?.status = .complete
                finished()
            } catch {
                self?.status = Task.isCancelled ? .cancelled : .failed(error.localizedDescription)
            }
        }
    }

    func cancel() { task?.cancel() }
    deinit { task?.cancel() }
}
