import SwiftUI

struct PowerCard: View {
    let sensorID: String?
    let available: Bool?
    let feed: Feed<DashboardViewModel.AgentWindow>
    @State private var highlighted: Int64?
    @State private var selection: String?

    var body: some View {
        if available == nil {
            message(tr("Loading…"))
        } else if available == false {
            message(tr("Power readings require VaultMonitor Agent 1.2 or later and a supported sensor."))
        } else if let error = feed.error {
            message(error, failed: true)
        } else if let response = feed.value?.response {
            if let warning = response.message {
                message(warning)
            } else if let data = response.history, !data.powerSensors.isEmpty {
                chart(data)
            } else {
                message(tr("Power readings require VaultMonitor Agent 1.2 or later and a supported sensor."))
            }
        } else {
            message(tr("Loading…"))
        }
    }

    @ViewBuilder private func chart(_ data: MonitorHistory) -> some View {
        // Different channels may cover the same components. Never sum them.
        let sensors = data.powerSensors
        let requested = selection ?? sensorID
        if let sensor = sensors.first(where: { requested == nil || $0.id == requested }) {
            MonitorChart(symbol: DashboardKind.power.symbol, fields: [.watts], samples: sensor.samples(data.points),
                         step: data.step, period: .hour, end: data.end, highlighted: $highlighted,
                         iops: .constant(false), height: nil) {
                Text(DashboardKind.power.title).minimumScaleFactor(0.75)
                Text(MonitorPeriod.hour.title).font(.detailLabel).foregroundStyle(Palette.muted)
                if sensors.count > 1 {
                    Picker(tr("Sensor"), selection: Binding(get: { sensor.id }, set: { selection = $0 })) {
                        ForEach(sensors) { Text($0.label).tag($0.id) }
                    }.labelsHidden().fittedPicker(maxWidth: 180).help(sensor.label)
                } else {
                    Text(sensor.label).font(.detailLabel).foregroundStyle(Palette.muted).help(sensor.label)
                }
            }
        } else {
            message(tr("The selected sensor is unavailable. Choose a different sensor in widget settings."))
        }
    }

    private func message(_ text: String, failed: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: Spacing.compact) {
            DashboardTitle(kind: .power)
            PanelMessage(message: text, failed: failed)
        }.padding(Spacing.panel).panel()
    }
}
