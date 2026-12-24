import Foundation

enum Preferences {
    static let startupServerKey = "startupServerID"
    static let glassKey = "useLiquidGlass"
    static let sidebarKey = "hiddenSidebarItems"
    static let sidebarCollapsedKey = "sidebarCollapsed"
    static let menuKey = "showMenuMetrics"
    static let refreshKey = "overviewRefreshSeconds"
    static let fontKey = "terminalFontSize"
    static let intervals = [1, 3, 5, 10, 15, 30]
    static let defaultInterval = 3
    static let defaultSize = 13
    static let sizes = 10...28

    static func interval(_ value: Int) -> Int { intervals.contains(value) ? value : defaultInterval }
    static func fontSize(_ value: Int) -> Int { sizes.contains(value) ? value : defaultSize }
}
