import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, appearance, sidebar, monitoring, terminal, security
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: tr("General")
        case .appearance: tr("Appearance")
        case .sidebar: tr("Sidebar")
        case .monitoring: tr("Monitoring")
        case .terminal: tr("Terminal")
        case .security: tr("Security")
        }
    }

    var icon: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "circle.lefthalf.filled"
        case .sidebar: "sidebar.left"
        case .monitoring: "waveform.path.ecg"
        case .terminal: "terminal"
        case .security: "lock.shield"
        }
    }

    private var keywords: [String] {
        switch self {
        case .general: [tr("External editor"), tr("Choose editor…"), tr("Local copies"), tr("Show in Finder"),
                        tr("App Language"), tr("System Language"), tr("Language, English, Russian"), "English", "Русский", "language", "язык"]
        case .appearance: [tr("Theme"), tr("Light, dark, system"), tr("Use Liquid Glass in the toolbar and search fields")]
        case .sidebar: [tr("Visible sections")] + Page.allCases.map(\.title)
        case .monitoring: ["VaultMonitor Agent", tr("Monitoring agent"), "SQLite", tr("Overview refresh interval"), tr("Interval"),
                           tr("CPU, charts, metrics"), tr("Menu Bar"), "RAM", tr("Show VaultMonitor in the menu bar"),
                           tr("Shows server CPU and RAM while connected and unlocked. Closing the window hides the Dock icon and keeps these readings up to date."),
                           "док", "tray", "трей", tr("Desktop widgets"), tr("Share server metrics with widgets"),
                           "SSH", tr("Connect at launch"), tr("Automatically reconnect after a lost SSH connection")]
        case .terminal: [tr("Default font size"), tr("Text, size, font, SSH")]
        case .security: [tr("Confirm critical operations with Touch ID"), tr("App Lock"), tr("Protect VaultMonitor with Touch ID"), tr("Lock VaultMonitor"), "Touch ID", tr("Password, fingerprint, lock")]
        }
    }

    func matches(_ query: String) -> Bool {
        let terms = query.split(whereSeparator: \.isWhitespace)
        var termsToSearch = [title] + keywords
        #if VAULTMONITOR_UPDATES
        if self == .general { termsToSearch += [tr("Software Updates"), tr("Check for Updates…")] }
        #endif
        let text = termsToSearch.joined(separator: " ")
        return terms.allSatisfy { text.localizedStandardContains(String($0)) }
    }
}
