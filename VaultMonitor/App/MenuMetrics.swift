import SwiftUI

/// Only the status item label observes new samples. The open menu stays unchanged.
struct MenuMetricsLabel: View {
    let model: Workspace

    var body: some View {
        let sample = model.windowClosed ? model.backgroundMetrics.latest : model.history.latest?.usage
        let title = MenuMetrics.title(sample, locked: false)
        if let image = MenuMetrics.icon(sample) {
            Image(nsImage: image).accessibilityLabel(Text(verbatim: title))
        } else {
            Text(verbatim: title)
        }
    }
}

enum MenuMetrics {
    private static func indicator(_ symbol: String, _ text: String) -> some View {
        // Compensate for the side bearings of the 13 pt tabular digits so the
        // visible gap stays at 4 pt, including readings that start with 1.
        let inset: CGFloat = switch text.first {
        case "1": 1
        case "2", "5": 0.5
        default: 0
        }
        return HStack(spacing: 2) {
            Image(systemName: symbol)
            Text(verbatim: text).padding(.leading, -inset)
        }
    }

    private static func indicators(cpu: String, memory: String) -> some View {
        // The percent sign and memory symbol already contribute 2.5 pt of whitespace.
        HStack(spacing: 12 - 2.5) {
            indicator("cpu", cpu)
            indicator("memorychip", memory)
        }
    }

    @MainActor static func icon(_ sample: SystemUsage?) -> NSImage? {
        // Reserve width for the whole item so short readings don't widen the gap between groups.
        let content = ZStack {
            indicators(cpu: "100%", memory: "100%").hidden()
            indicators(cpu: Format.percent(sample?.cpu?.rounded()), memory: Format.percent(sample?.memoryPercent.rounded()))
        }.font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(.black).fixedSize()
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        let image = renderer.nsImage
        image?.isTemplate = true
        return image
    }

    static func title(_ sample: SystemUsage?, locked: Bool) -> String {
        guard !locked else { return "VaultMonitor" }
        return "CPU \(Format.percent(sample?.cpu?.rounded()))  RAM \(Format.percent(sample?.memoryPercent.rounded()))"
    }
}
