import Foundation

/// Session-owned models outlive individual SwiftUI views. No static or disk
/// cache is shared between users, profiles, or successive SSH connections.
@MainActor
final class SessionModels {
    // Only restorable selections with live data sources. Detail closures
    // can capture a view and may contain a snapshot that is no longer valid.
    private var selections: [Page: Inspection] = [:]

    func switchInspector(from old: Page, to new: Page, selection: Inspection?) -> Inspection? {
        switch selection {
        case .guest, .container, .service, .process: selections[old] = selection
        case .details, nil: selections[old] = nil
        }
        return selections[new]
    }

    init(server: UUID? = nil, preferences: UserDefaults = .standard) {
        dashboard = DashboardViewModel(server: server, preferences: preferences)
    }

    let dashboard: DashboardViewModel
    let agent = AgentViewModel()
    let terminal = TerminalTabs()
    let files = FileBrowser()
    let vm = VMViewModel()
    let docker = DockerViewModel()
    let databases = DatabasesViewModel()
    let web = WebServersViewModel()
    let versions = ConfigHistoryModel()
    let processes = ProcessesViewModel()
    let services = ServicesViewModel()
    let serviceSummary = ServicesViewModel(summary: true)
    let packages = PackagesViewModel()
    let software = Feed<ServerSoftware>()
    var inventory: ServerSoftware? { software.error == nil ? software.value : nil }
    var checkingSoftware: Bool { software.value == nil && software.error == nil }
    let users = UsersViewModel()
    let samba = SambaViewModel()
    let cron = CronViewModel()
    let storage = StorageViewModel()
    let logs = LogsViewModel()
    let network = NetworkViewModel()
    let security = SecurityViewModel()
}
