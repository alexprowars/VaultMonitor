import SwiftUI

struct GPUCard: View {
    nonisolated static let height: CGFloat = 58
    let gpu: GraphicsSample
    let samples: [Reading]
    let compact: Bool
    var body: some View {
        let series = samples.compactMap { reading in reading.graphics.first { $0.id == gpu.id } }
        HStack(spacing: compact ? Spacing.compact : Spacing.panel) {
            Glyph(name: "display", color: Palette.Chart.gpu, size: 32)
            VStack(alignment: .leading, spacing: Spacing.tight) {
                Text(gpu.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle).help(gpu.name)
                Text(gpu.id).foregroundStyle(Palette.muted).font(.detailText)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text("GPU  " + Format.percent(gpu.percent)).monospacedDigit()
            Sparkline(values: series.compactMap(\.percent), color: Palette.Chart.gpu, minimumPeak: 30)
                .frame(width: compact ? 56 : 85, height: 28)
            Divider()
            VStack(alignment: .leading, spacing: Spacing.tight) {
                if let total = gpu.total, let used = gpu.used {
                    Text("VRAM  " + Format.capacity(used, total)).monospacedDigit()
                    ProgressView(value: min(1, used / total)).tint(Palette.Chart.memory)
                } else { Text("VRAM  —").foregroundStyle(Palette.muted) }
            }.frame(width: compact ? 142 : 170)
            if let heat = gpu.temperature { Text(Format.number(heat) + " °C").monospacedDigit().foregroundStyle(Palette.muted) }
        }.lineLimit(1).minimumScaleFactor(0.82).padding(.horizontal, Spacing.panel).frame(height: Self.height).panel()
    }
}
