import SwiftUI

struct ProcessorStrip: View {
    let sample: Reading
    @State private var showCores = false

    var body: some View {
        HStack(spacing: Spacing.panel) {
            Button { showCores.toggle() } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        Text("CPU · \(Format.cores(sample.cores))")
                        Image(systemName: "chevron.down").font(.system(size: 9))
                    }.font(.detailLabel).foregroundStyle(Palette.muted)
                    HStack(alignment: .bottom, spacing: 2) {
                        ForEach(sample.coreUsage.prefix(32)) { core in
                            let level = core.percent ?? 0
                            RoundedRectangle(cornerRadius: 2).fill(Palette.track).frame(maxWidth: 22)
                                .overlay(alignment: .bottom) {
                                    RoundedRectangle(cornerRadius: 2).fill(level > 85 ? Palette.amber : Palette.Chart.cpu)
                                        .frame(height: max(1, 16 * level / 100))
                                }.help("CPU \(core.id) · \(Format.percent(core.percent))")
                        }
                        if sample.coreUsage.isEmpty { Text("—") }
                    }.frame(height: 16)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            .popover(isPresented: $showCores) {
                VStack(alignment: .leading, spacing: Spacing.row) {
                    Text(tr("Logical CPU usage")).font(.groupHeading)
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 9) {
                            ForEach(sample.coreUsage) { core in
                                HStack {
                                    Text("CPU \(core.id)").frame(width: 56, alignment: .leading)
                                    ProgressView(value: (core.percent ?? 0) / 100).tint(Palette.Chart.cpu)
                                    Text(Format.percent(core.percent)).monospacedDigit().frame(width: 55, alignment: .trailing)
                                }.font(.detailText)
                            }
                        }
                    }.frame(height: min(320, max(34, CGFloat((sample.coreUsage.count + 1) / 2) * 26)))
                }.padding(Spacing.section).frame(width: 452).modifier(AppTheme())
            }
            Divider()
            metric(tr("CPU Temp"), sample.temperature.map { Format.number($0) + " °C" } ?? "—")
                .help(tr("Highest reading from the available CPU or SoC sensors"))
            Divider()
            metric(tr("Load Average · 1 / 5 / 15 min"), Format.loadAverage(sample.load))
            Divider()
            VStack(alignment: .leading, spacing: Spacing.tight) {
                Text(tr("Disk I/O")).foregroundStyle(Palette.muted).font(.detailLabel)
                HStack(spacing: Spacing.control) {
                    Label(Format.rate(sample.diskRead), systemImage: "arrow.down").help(tr("Read"))
                    Label(Format.rate(sample.diskWrite), systemImage: "arrow.up").help(tr("Write"))
                }.font(.controlLabel).monospacedDigit()
            }
        }
        .lineLimit(1).minimumScaleFactor(0.75)
        .padding(.horizontal, Spacing.panel).padding(.vertical, 9).frame(height: 56).panel()
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.tight) {
            Text(label).font(.detailLabel).foregroundStyle(Palette.muted)
            Text(value).font(.groupHeading).monospacedDigit()
        }
    }
}
