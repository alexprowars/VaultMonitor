import Foundation
import Observation

/// Keep the last parsed value while a new one loads. Only the newest poll
/// may publish a result, even if a backend ignores cancellation.
@MainActor @Observable
final class Feed<Value> {
    var value: Value?
    var error: String?
    private(set) var loading = false
    private(set) var updated: Date?
    @ObservationIgnored private var owner = UUID()
    @ObservationIgnored private var revision: UUID?
    @ObservationIgnored private var timestamp: ContinuousClock.Instant?

    func hasValue(for revision: UUID) -> Bool {
        self.revision == revision && value != nil && error == nil
    }

    func reset() {
        owner = UUID()
        value = nil
        error = nil
        loading = false
        updated = nil
        timestamp = nil
        revision = nil
    }

    /// The revision changes after a manual refresh or a confirmed operation.
    /// Use a separate feed for each data source or reset it when the key changes.
    func poll(every seconds: Int? = nil, revision: UUID? = nil, freshFor lifetime: Int = 0,
              load: @MainActor () async throws -> Value) async {
        guard !Task.isCancelled else { return }
        let token = UUID()
        owner = token
        loading = false
        defer { if owner == token { loading = false } }
        if let revision, hasValue(for: revision), lifetime > 0,
           let timestamp, timestamp.advanced(by: .seconds(lifetime)) > .now {
            guard let seconds else { return }
            do { try await Task.sleep(until: timestamp.advanced(by: .seconds(min(seconds, lifetime))), clock: .continuous) }
            catch { return }
        }
        repeat {
            guard owner == token, !Task.isCancelled else { return }
            loading = true
            do {
                let response = try await load()
                guard owner == token, !Task.isCancelled else { return }
                value = response
                error = nil
                updated = .now
                timestamp = .now
                self.revision = revision
            } catch {
                guard owner == token, !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
            loading = false
            guard let seconds else { return }
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
        } while !Task.isCancelled
    }
}
