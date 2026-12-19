import SwiftUI

enum MenuMetrics {
    static func title(_ sample: Reading?, locked: Bool) -> String {
        guard !locked else { return "VaultMonitor" }
        return "CPU \(Format.percent(sample?.cpu?.rounded()))  RAM \(Format.percent(sample?.memoryPercent.rounded()))"
    }
}
