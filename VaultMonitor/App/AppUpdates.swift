#if VAULTMONITOR_UPDATES
import Combine
import Sparkle
import SwiftUI

@MainActor
final class AppUpdates: ObservableObject {
    static let shared = AppUpdates()
    private let controller: SPUStandardUpdaterController
    @Published private(set) var canCheck = false
    @Published private(set) var automatic = false

    private init() {
        controller = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil
        )
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        controller.updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$automatic)
    }

    func check() { controller.checkForUpdates(nil) }
    func setAutomatic(_ enabled: Bool) { controller.updater.automaticallyChecksForUpdates = enabled }
}

struct CheckForUpdatesButton: View {
    @ObservedObject private var updates = AppUpdates.shared

    var body: some View {
        Button(tr("Check for Updates…"), action: updates.check)
            .disabled(!updates.canCheck)
    }
}

struct UpdateSettings: View {
    @ObservedObject private var updates = AppUpdates.shared

    var body: some View {
        SettingsGroup(title: tr("Software Updates")) {
            SettingsToggle(title: tr("Automatically check for VaultMonitor updates"),
                           isOn: Binding(get: { updates.automatic }, set: updates.setAutomatic))
            CheckForUpdatesButton().buttonStyle(ActionStyle())
                .frame(maxWidth: .infinity, minHeight: LayoutMetrics.settingsRowHeight.upperBound, alignment: .trailing)
        }
    }
}
#endif
