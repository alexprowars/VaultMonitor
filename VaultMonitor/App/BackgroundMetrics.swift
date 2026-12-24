import Foundation
import Observation

/// One SSH request per tick, independent of how many widgets are installed.
@MainActor @Observable
final class BackgroundMetrics {
    private(set) var latest: SystemUsage?
    @ObservationIgnored private var task: Task<Void, Never>?

    func start(on connection: SSHSession, history: DashboardHistory, widgets: WidgetPublisher,
               preferences: UserDefaults) {
        stop()
        guard preferences.bool(forKey: Preferences.menuKey) || preferences.bool(forKey: WidgetPublisher.key) else { return }
        latest = history.latest?.usage
        task = Task { [weak self] in
            var previous = history.value?.last
            var nextWidget = widgets.nextUpdate
            while !Task.isCancelled, connection.connected {
                let menu = preferences.bool(forKey: Preferences.menuKey)
                let sharing = preferences.bool(forKey: WidgetPublisher.key)
                guard menu || sharing else { break }
                let due = sharing && nextWidget <= .now
                let widget = due ? await widgets.hasWidgets() : false
                guard !Task.isCancelled else { return }
                if menu || widget {
                    do {
                        let text = try await connection.inspect(widget ? Debian.widgetSnapshot : Debian.menuSnapshot)
                        try Task.checkCancellation()
                        if menu {
                            self?.latest = try SystemUsage(SnapshotFields(text), previous: self?.latest)
                        }
                        // Failure to read the root filesystem must not hide valid CPU and RAM readings.
                        if widget, let reading = try? Reading(text, previous: previous) {
                            previous = reading
                            widgets.publishBackground(server: connection.server.name, sample: reading, history: history.value ?? [])
                        }
                    } catch {
                        guard !Task.isCancelled else { return }
                        self?.latest = nil
                    }
                }
                if due { nextWidget = Date.now.addingTimeInterval(WidgetPublisher.interval) }
                let interval = Preferences.interval(preferences.integer(forKey: Preferences.refreshKey))
                let delay = menu ? Double(interval) : max(1, nextWidget.timeIntervalSinceNow)
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            self?.latest = nil
            widgets.clear()
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        latest = nil
    }

    deinit { task?.cancel() }
}
