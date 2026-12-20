import CoreGraphics

enum Spacing {
    static let tight: CGFloat = 4
    static let small: CGFloat = 6
    static let compact: CGFloat = 8
    static let control: CGFloat = 10
    static let row: CGFloat = 12
    static let panel: CGFloat = 14
    static let section: CGFloat = 16
    static let sheet: CGFloat = 24
}

enum LayoutMetrics {
    static let minimumWindowSize = CGSize(width: 1024, height: 650)
    static let minimumSidebarWidth: CGFloat = 224
    static let iconButtonSize: CGFloat = 30
    static let toolbarButtonWidth: CGFloat = 41
    static let buttonHeight: CGFloat = 32
    static let fieldHeight: CGFloat = 34
    static let fieldRadius: CGFloat = 8
    static let buttonRadius: CGFloat = 9
    static let panelRadius: CGFloat = 12
}
