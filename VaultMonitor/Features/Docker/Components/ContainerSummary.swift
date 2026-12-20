import SwiftUI

struct ContainerSummary: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Environment(\.summaryRowHeight) private var rowHeight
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
        VStack(spacing: 0) {
            PanelHeading(title: tr("Docker Containers")) { model.page = .docker }
            row(nil)
            if let error = records.error {
                PanelMessage(message: error, failed: true)
            } else if let containers = records.value, !containers.isEmpty {
                ForEach(containers.prefix(4)) { container in
                    Button { model.inspect(.container(container)) } label: { row(container).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .background(model.inspectorVisible && model.inspection?.id == container.id ? Palette.accent.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 5))
                }
                Spacer(minLength: 0)
            } else {
                PanelMessage(message: records.loading ? tr("Loading…") : tr("No containers"))
            }
        }.padding(9).panel()
            .task(id: model.refreshID) {
                await model.sections.docker.pollContainers(on: connection, revision: model.refreshID)
            }
    }

    private func row(_ item: ContainerRow?) -> some View {
        GeometryReader { space in
            let width = space.size.width - 16
            HStack(spacing: 0) {
                Group {
                    if let item {
                        HStack(spacing: Spacing.compact) {
                            Image(systemName: "cube").foregroundStyle(Palette.symbol)
                            Text(item.name).fontWeight(.medium).help(item.name)
                        }
                    } else { Text(tr("Container")) }
                }.frame(width: width * 0.29, alignment: .leading)
                Group {
                    if let item {
                        StateLabel(text: item.stateTitle, color: item.state == "running" ? Palette.green : Palette.muted)
                    } else { Text(tr("Status")) }
                }.frame(width: width * 0.22, alignment: .leading)
                Text(item?.image ?? tr("Image")).help(item?.image ?? tr("Image"))
                    .truncationMode(.middle).frame(width: width * 0.27, alignment: .leading)
                Text(item?.uptimeTitle ?? tr("Uptime")).help(item?.statusTitle ?? tr("Uptime"))
                    .frame(width: width * 0.22, alignment: .leading)
            }
            .font(.system(size: width < 448 ? 11 : 12, weight: item == nil ? .medium : .regular))
            .lineLimit(1).minimumScaleFactor(0.83)
            .padding(.horizontal, Spacing.compact).frame(maxHeight: .infinity)
        }.listRowSurface(header: item == nil, height: rowHeight)
    }
}
