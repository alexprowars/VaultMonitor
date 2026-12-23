import SwiftUI

/// Keep the value and the graph together even when the inspector is open.
struct ContainerMetric: View {
    let label: String
    let values: [Double]
    let color: Color

    var body: some View {
        let value = Format.percent(values.last)
        let graph = Sparkline(values: values, color: color, minimumPeak: 30)
        Group {
            if values.isEmpty {
                Text("—").foregroundStyle(Palette.muted)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.compact) {
                        graph.frame(minWidth: 42, idealWidth: 52, maxWidth: 90).frame(height: 18)
                        Text(value).fixedSize().frame(minWidth: 42, alignment: .trailing)
                    }
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(value)
                        graph.frame(height: 14)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: LayoutMetrics.rowActionSize, alignment: .trailing)
        .accessibilityElement(children: .ignore).accessibilityLabel(label).accessibilityValue(value)
        .help(label + " · " + value + "\n" + tr("Recent samples · \(String(values.count)) of 60"))
    }
}

struct ResourceGraphs: View {
    let samples: [DockerSample]
    var height: CGFloat = 26
    var body: some View {
        HStack(spacing: Spacing.panel) {
            plot("CPU", values: samples.map(\.cpu), color: Palette.Chart.cpu)
            plot("RAM", values: samples.map(\.memory), color: Palette.Chart.memory)
        }
    }

    private func plot(_ label: String, values: [Double], color: Color) -> some View {
        VStack(spacing: Spacing.tight) {
            HStack {
                Text(label).foregroundStyle(Palette.muted)
                Spacer(minLength: 2)
                Text(Format.percent(values.last)).monospacedDigit().fontWeight(.medium)
            }.font(.detailText).lineLimit(1)
            Sparkline(values: values, color: color, minimumPeak: 30).frame(height: height)
                .overlay(alignment: .bottom) { Hairline() }
        }.help(tr("Recent samples · \(String(values.count)) of 60"))
    }
}
