import SwiftUI

struct ContainerNameLabel: View {
    let item: ContainerRow

    var body: some View {
        HStack(spacing: Spacing.small) {
            Text(item.name).font(.rowTitle).lineLimit(1).truncationMode(.middle).help(item.name)
            if item.isRunning {
                StatusDot(color: item.displayStatus.kind.color).help(item.stateTitle)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.isRunning ? item.name + " · " + item.stateTitle : item.name)
    }
}

struct ContainerHealthLabel: View {
    let health: StatusPresentation

    var body: some View {
        ViewThatFits(in: .horizontal) {
            StateLabel(health).font(.detailText).fixedSize()
            if health.kind == .failure {
                StateLabel(.init(tr("Unhealthy"), .failure)).font(.detailText).fixedSize()
            }
            Image(systemName: health.kind.symbol).foregroundStyle(health.kind.color)
        }.help(health.text).accessibilityLabel(health.text)
    }
}

struct ContainerSummary: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    private var records: Feed<[ContainerRow]> { model.sections.docker.containers }

    var body: some View {
        if model.sections.checkingSoftware {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).panel()
        } else if let plan = model.sections.inventory?.plan(for: .docker) {
            VStack(spacing: Spacing.control) {
                PanelHeading(title: tr("Docker Containers")) { model.page = .docker }
                Spacer(minLength: 0)
                Text(tr("\(plan.component.rawValue) is not installed")).foregroundStyle(Palette.muted)
                InstallSoftwareButton(plan: plan)
                Spacer(minLength: 0)
            }.padding(9).panel()
        } else {
            summary
        }
    }

    private var summary: some View {
        let grid = RecordGrid(columns: [
            .init(tr("Container"), weight: 33, minimum: 82),
            .init(tr("Status"), weight: 16, minimum: 92),
            .init(tr("Image"), weight: 28, minimum: 58),
            .init(tr("Uptime"), weight: 23, minimum: 64, numeric: true)
        ])
        return VStack(spacing: 0) {
            PanelHeading(title: tr("Docker Containers")) { model.page = .docker }
            grid.header.font(.detailLabel).foregroundStyle(Palette.muted)
                .padding(.horizontal, Spacing.compact)
                .listRowSurface(header: true, height: LayoutMetrics.tableHeaderHeight)
            if let error = records.error {
                PanelMessage(message: error, failed: true)
            } else if let containers = records.value, !containers.isEmpty {
                SummaryRows(rows: containers, selected: model.inspectorVisible ? model.inspection?.id : nil) { item in
                    grid.row(open: { model.inspect(.container(item)) }) {
                        HStack(spacing: Spacing.small) {
                            Glyph(name: "cube", color: Palette.symbol)
                            ContainerNameLabel(item: item)
                        }
                        HStack(spacing: Spacing.tight) {
                            if !item.isRunning {
                                StateLabel(item.displayStatus)
                                if let health = item.healthStatus, health.kind == .failure {
                                    Image(systemName: health.kind.symbol).foregroundStyle(health.kind.color)
                                        .help(health.text).accessibilityLabel(health.text).fixedSize()
                                }
                            } else if let health = item.healthStatus {
                                ContainerHealthLabel(health: health)
                            } else {
                                Text("—").foregroundStyle(Palette.muted).accessibilityLabel(tr("No health check"))
                            }
                        }.help(item.statusTitle)
                        Text(item.image).truncationMode(.middle).help(item.image)
                        Text(item.uptimeTitle).help(item.statusTitle)
                    }
                }
            } else {
                PanelMessage(message: records.loading ? tr("Loading…") : tr("No containers"))
            }
        }.padding(Spacing.compact).panel()
            .task(id: model.refreshID) {
                await model.sections.docker.pollContainers(on: connection, revision: model.refreshID)
            }
    }
}
