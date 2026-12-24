import SwiftUI
import WidgetKit

private struct ServerEntry: TimelineEntry {
    let date: Date
    let sample: ServerSnapshot?
    var fresh: Bool { sample?.current(at: date) == true }
}

private struct ServerProvider: TimelineProvider {
    func placeholder(in context: Context) -> ServerEntry {
        let date = Date()
        return ServerEntry(date: date, sample: .preview(at: date))
    }

    func getSnapshot(in context: Context, completion: @escaping (ServerEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : ServerEntry(date: Date(), sample: .load(from: ServerSnapshot.file)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ServerEntry>) -> Void) {
        let now = Date()
        let sample = ServerSnapshot.load(from: ServerSnapshot.file)
        var entries = [ServerEntry(date: now, sample: sample)]
        if let sample, sample.current(at: now) {
            entries.append(ServerEntry(date: sample.date.addingTimeInterval(ServerSnapshot.lifetime), sample: nil))
        }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(600))))
    }
}

private struct MetricsView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ServerEntry
    let network: Bool

    var body: some View {
        WidgetContent(sample: entry.fresh ? entry.sample : nil, network: network, family: family)
            .privacySensitive()
            .containerBackground(for: .widget) { WidgetBackdrop(network: network) }
    }
}

struct ServerWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ServerMetrics", provider: ServerProvider()) { MetricsView(entry: $0, network: false) }
            .configurationDisplayName("Server load")
            .description("CPU, memory and root filesystem usage.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct NetworkWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ServerNetwork", provider: ServerProvider()) { MetricsView(entry: $0, network: true) }
            .configurationDisplayName("Network")
            .description("Download and upload speeds on the connected server.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct VaultWidgets: WidgetBundle {
    var body: some Widget {
        ServerWidget()
        NetworkWidget()
    }
}
