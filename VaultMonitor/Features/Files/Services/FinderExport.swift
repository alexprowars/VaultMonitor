import AppKit
import UniformTypeIdentifiers

// AppKit provides a non-Sendable callback. Only the main actor invokes it.
private struct PromiseCompletion: @unchecked Sendable {
    private let handler: (Error?) -> Void
    init(_ handler: @escaping (Error?) -> Void) { self.handler = handler }
    @MainActor func call(_ error: Error?) { handler(error) }
}

/// The provider retains userInfo. Its delegate property alone would be weak.
final class FinderExport: NSObject, NSFilePromiseProviderDelegate, Sendable {
    let source: FileEntry
    let session: SSHSession
    let queue: TransferQueue

    init(_ source: FileEntry, session: SSHSession, queue: TransferQueue) {
        self.source = source
        self.session = session
        self.queue = queue
    }

    @MainActor func provider() -> NSFilePromiseProvider {
        let type = source.directory ? UTType.folder : UTType.data
        let result = NSFilePromiseProvider(fileType: type.identifier, delegate: self)
        result.userInfo = self
        return result
    }

    @MainActor func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType type: String) -> String {
        source.name
    }

    nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL,
                                         completionHandler: @escaping (Error?) -> Void) {
        let completion = PromiseCompletion(completionHandler)
        Task { @MainActor in
            guard url.isFileURL, session.connected else { completion.call(CancellationError()); return }
            queue.enqueue(TransferRequest(source: source.path, destination: url.path, fromServer: true, toServer: false),
                          session: session, completion: completion.call)
        }
    }
}
