import CoreGraphics

enum Spacing {
    static let tight: CGFloat = 4
    static let small: CGFloat = 6
    static let compact: CGFloat = 8
    static let control: CGFloat = 10
    static let row: CGFloat = 12
    static let panel: CGFloat = 14
    static let section: CGFloat = 16
    static let workspace: CGFloat = 20
    static let sheet: CGFloat = 24
}

enum LayoutMetrics {
    static let minimumWindowSize = CGSize(width: 1024, height: 650)
    static let minimumSidebarWidth: CGFloat = 224
    static let iconButtonSize: CGFloat = 30
    static let rowIconWidth: CGFloat = 20
    static let rowActionSize: CGFloat = 28
    static func rowActionsWidth(_ count: Int) -> CGFloat {
        CGFloat(count) * rowActionSize + CGFloat(max(0, count - 1)) * Spacing.tight
    }

    static let tableHeaderHeight: CGFloat = 30
    static let rowHeight = rowActionSize + 2 * Spacing.tight
    static let detailRowHeight: CGFloat = 48
    static let summaryHeadingHeight: CGFloat = 34
    static let settingsRowHeight: ClosedRange<CGFloat> = 40...44
    static let settingsControlHeight: ClosedRange<CGFloat> = 30...32
    static let settingsWindow = CGSize(width: 718, height: 440)
    static let settingsSidebarWidth: CGFloat = 207
    static let settingsFooterHeight: CGFloat = 58
    static let toolbarHeight: CGFloat = 52
    static let toolbarControlHeight: CGFloat = 38
    static let toolbarInset: CGFloat = 3
    static let toolbarItemHeight = toolbarControlHeight - 2 * toolbarInset
    static let buttonHeight = toolbarItemHeight
    static let fieldHeight: CGFloat = 34
    static let fieldRadius: CGFloat = 8
    static let promptWidth: CGFloat = 480
    static let formWidth: CGFloat = 560
    static let editorWidth: CGFloat = 700
    static let documentWidth: CGFloat = 840
    static let editorHeight: CGFloat = 560
    static let buttonRadius: CGFloat = 9
    static let panelRadius: CGFloat = 12
}
