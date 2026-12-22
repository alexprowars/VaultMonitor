import SwiftUI

enum MenuMetrics {
    @MainActor static func icon(_ sample: Reading?) -> NSImage? {
        let content = HStack(spacing: 4) {
            Image(systemName: "cpu")
            Text(Format.percent(sample?.cpu?.rounded()))
            Image(systemName: "memorychip").padding(.leading, 5)
            Text(Format.percent(sample?.memoryPercent.rounded()))
        }.font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(.black).fixedSize()
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        let image = renderer.nsImage
        image?.isTemplate = true
        return image
    }

    static func title(_ sample: Reading?, locked: Bool) -> String {
        guard !locked else { return "VaultMonitor" }
        return "CPU \(Format.percent(sample?.cpu?.rounded()))  RAM \(Format.percent(sample?.memoryPercent.rounded()))"
    }
}
