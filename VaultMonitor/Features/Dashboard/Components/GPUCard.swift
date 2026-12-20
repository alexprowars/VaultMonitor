import SwiftUI

struct GPUCard: View {
    let gpu: GraphicsSample
    let samples: [Reading]
    var body: some View {
        let series = samples.compactMap { reading in reading.graphics.first { $0.id == gpu.id } }
        HStack(spacing: Spacing.panel) {
            Glyph(name: "display", size: 32)
            VStack(alignment: .leading, spacing: Spacing.tight) {
                Text(gpu.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle).help(gpu.name)
                Text(gpu.id).foregroundStyle(Palette.muted).font(.caption)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text("GPU  " + Format.percent(gpu.percent)).monospacedDigit()
            Sparkline(values: series.compactMap(\.percent), cpu: true).frame(width: 85, height: 28)
            Divider()
            VStack(alignment: .leading, spacing: Spacing.tight) {
                if let total = gpu.total, let used = gpu.used {
                    Text("VRAM  " + Format.capacity(used, total)).monospacedDigit()
                    ProgressView(value: min(1, used / total)).tint(Palette.accent)
                } else { Text("VRAM  —").foregroundStyle(Palette.muted) }
            }.frame(width: 170)
            if let heat = gpu.temperature { Text(Format.number(heat) + " °C").monospacedDigit().foregroundStyle(Palette.muted) }
        }.lineLimit(1).minimumScaleFactor(0.82).padding(.horizontal, Spacing.panel).frame(height: 58).panel()
    }
}
