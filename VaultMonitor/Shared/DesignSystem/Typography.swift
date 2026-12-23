import SwiftUI

extension Font {
    static let metricValue = Font.system(size: 26, weight: .bold)
    static let memoryValue = Font.system(size: 23, weight: .bold)
    static let serverTitle = Font.system(size: 24, weight: .bold)
    static let settingsTitle = Font.system(size: 21, weight: .bold)
    static let dialogTitle = Font.system(size: 16, weight: .bold)
    static let sectionTitle = Font.system(size: 15, weight: .semibold)
    static let groupHeading = Font.system(size: 13, weight: .semibold)
    static let itemLabel = Font.system(size: 13, weight: .medium)
    static let rowTitle = itemLabel
    static let fieldText = Font.system(size: 13)
    static let controlLabel = Font.system(size: 12, weight: .medium)
    static let panelText = Font.system(size: 12)
    static let detailLabel = Font.system(size: 11, weight: .medium)
    static let detailText = Font.system(size: 11)

    static let codeText = Font.system(size: 12, design: .monospaced)
    static let codeDetail = Font.system(size: 11, design: .monospaced)
    static let smallSymbol = Font.system(size: 14)
    static let panelSymbol = Font.system(size: 16)
    static let featureSymbol = Font.system(size: 20)
    static let countdown = Font.system(size: 18, weight: .medium).monospacedDigit()
}
