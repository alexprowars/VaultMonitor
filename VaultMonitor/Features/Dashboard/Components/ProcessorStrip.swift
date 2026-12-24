import SwiftUI

struct ProcessorStrip: View {
    let sample: Reading
    let compact: Bool
    @State private var showCores = false

    var body: some View {
        HStack(spacing: compact ? Spacing.compact : Spacing.panel) {
            Button { showCores.toggle() } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        Text("CPU · \(Format.cores(sample.cores))")
                        Image(systemName: "chevron.down").font(.system(size: 9))
                    }.font(.detailLabel).foregroundStyle(Palette.muted)
                    CoreBars(cores: sample.coreUsage).frame(height: 16)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            .popover(isPresented: $showCores) {
                VStack(alignment: .leading, spacing: Spacing.row) {
                    Text(tr("Logical CPU usage")).font(.groupHeading)
                    CoreRows(cores: sample.coreUsage)
                        .frame(height: min(320, max(34, CGFloat((sample.coreUsage.count + 1) / 2) * 26)))
                }.padding(Spacing.section).frame(width: 452).modifier(AppTheme())
            }
            Divider()
            metric(tr("CPU Temp"), sample.temperature.map { Format.number($0) + " °C" } ?? "—")
                .help(tr("Highest reading from the available CPU or SoC sensors"))
            Divider()
            metric(compact ? "1 / 5 / 15 " + tr("min") : tr("Load Average · 1 / 5 / 15 min"),
                   Format.loadAverage(sample.load, compact: compact))
                .help(tr("Load average"))
                .layoutPriority(1)
            Divider()
            VStack(alignment: .leading, spacing: Spacing.tight) {
                Text(tr("Disk I/O")).foregroundStyle(Palette.muted).font(.detailLabel)
                HStack(spacing: compact ? Spacing.small : Spacing.control) {
                    Text("↓ " + Format.rate(sample.diskRead)).help(tr("Read"))
                    Text("↑ " + Format.rate(sample.diskWrite)).help(tr("Write"))
                }.font(compact ? .detailLabel : .controlLabel).monospacedDigit()
            }.layoutPriority(1)
        }
        .lineLimit(1).minimumScaleFactor(0.75)
        .padding(.horizontal, compact ? Spacing.control : Spacing.panel).padding(.vertical, 9).frame(height: 56).panel()
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.tight) {
            Text(label).font(.detailLabel).foregroundStyle(Palette.muted)
            Text(value).font(.groupHeading).monospacedDigit()
        }
    }
}

struct CoreBars: View {
    let cores: [CoreLoad]

    var body: some View {
        GeometryReader { area in
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(cores.prefix(32)) { core in
                    RoundedRectangle(cornerRadius: 2).fill(Palette.track).frame(maxWidth: 22)
                        .overlay(alignment: .bottom) {
                            if let level = core.percent {
                                RoundedRectangle(cornerRadius: 2).fill(level > 85 ? Palette.amber : Palette.Chart.cpu)
                                    .frame(height: max(1, area.size.height * level / 100))
                            }
                        }.help("CPU \(core.id) · \(Format.percent(core.percent))")
                }
                if cores.isEmpty { Text("—") }
            }
        }
    }
}

struct CoreRows: View {
    let cores: [CoreLoad]

    var body: some View {
        if cores.isEmpty {
            PanelMessage(message: tr("Unavailable"))
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: Spacing.panel)], spacing: 9) {
                    ForEach(cores) { core in
                        HStack(spacing: Spacing.small) {
                            Text("CPU \(core.id)").frame(width: 56, alignment: .leading)
                            ProgressView(value: (core.percent ?? 0) / 100).tint(Palette.Chart.cpu)
                            Text(Format.percent(core.percent)).monospacedDigit().frame(width: 50, alignment: .trailing)
                        }.font(.detailText)
                    }
                }
            }
        }
    }
}
