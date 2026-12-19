import SwiftUI

struct ResourceGraphs: View {
    let samples: [DockerSample]
    var height: CGFloat = 26
    var body: some View {
        HStack(spacing: Spacing.panel) {
            plot("CPU", values: samples.map(\.cpu))
            plot("RAM", values: samples.map(\.memory))
        }
    }

    private func plot(_ label: String, values: [Double]) -> some View {
        VStack(spacing: Spacing.tight) {
            HStack {
                Text(label).foregroundStyle(Palette.muted)
                Spacer(minLength: 2)
                Text(Format.percent(values.last)).monospacedDigit().fontWeight(.medium)
            }.font(.detailText).lineLimit(1)
            Sparkline(values: values, cpu: true).frame(height: height)
                .overlay(alignment: .bottom) { Palette.grid.frame(height: 1) }
        }.help(tr("Recent samples · \(String(values.count)) of 60"))
    }
}
