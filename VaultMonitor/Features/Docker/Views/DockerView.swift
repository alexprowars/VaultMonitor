import SwiftUI

struct DockerView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var docker: DockerViewModel
    @State private var environment: ContainerDeployment?
    @State private var creationImage = ""
    @State private var creating = false
    @State private var cleanup = false
    @State private var health: ContainerRow?
    @State private var browsing: ContainerRow?
    @State private var pendingResource: RemoteChange?

    private var pull: Bool { docker.section == .images }

    var body: some View {
        VStack(spacing: Spacing.row) {
            PanelToolbar {
                PanelTabs(.primary, selection: $docker.section, values: DockerSection.allCases) { $0.title }
            } trailing: {
                SearchBox(query: $docker.query, hint: tr("Search")).frame(minWidth: 200, maxWidth: 250)
            }
            if docker.section == .compose {
                RequiresSoftware(.compose) {
                    ComposeView(connection: connection, query: docker.query, vm: docker.compose)
                }
            } else if docker.section == .containers {
                if let error = model.dockerHistory.error { Notice(text: tr("Docker stats · ") + error) }
                PanelToolbar {
                    Toggle(tr("Running only"), isOn: $docker.runningOnly).toggleStyle(.checkbox).fixedSize()
                    if let all = docker.containers.value {
                        CommandDivider()
                        Text(tr("\(String(all.filter(\.isRunning).count)) of \(String(all.count)) running"))
                            .monospacedDigit().foregroundStyle(Palette.muted).fixedSize()
                    }
                } trailing: {
                    if docker.inspecting || model.changing { ProgressView().controlSize(.small) }
                    Button(tr("Clean up")) { cleanup = true }.buttonStyle(ActionStyle()).fixedSize().disabled(model.changing)
                    CreateButton(tr("Create container")) { creationImage = ""; creating = true }.disabled(model.changing)
                }
                let grid = Self.containerGrid
                RecordList(rows: docker.visibleContainers, error: docker.containers.error, loading: docker.containers.loading,
                           filtered: !docker.query.isEmpty || docker.runningOnly,
                           selected: model.inspectorVisible ? model.inspection?.id : nil,
                           rowStyle: .detail, header: { grid.header }) { item in
                    container(item, grid: grid)
                }
                .task(id: model.refreshID) {
                    await docker.pollContainers(on: connection, revision: model.refreshID)
                }
            } else {
                let section = docker.section, draft = docker.name
                HStack {
                    if pull {
                        Button(docker.checking ? tr("Cancel") : tr("Check updates")) {
                            docker.toggleChecks()
                        }.buttonStyle(ActionStyle()).disabled(docker.resources.value?.isEmpty != false)
                    }
                    TextField(pull ? tr("Image name, such as nginx:stable") : docker.section == .networks ? tr("Network name") : tr("Volume name"),
                              text: $docker.name).formField()
                    Group {
                        if pull {
                            Button(tr("Pull Image")) { createResource() }.buttonStyle(ActionStyle(primary: true)).fixedSize()
                        } else {
                            CreateButton(docker.section == .networks ? tr("Create Network") : tr("Create Volume")) { createResource() }
                        }
                    }.disabled(docker.name.isEmpty || model.changing)
                }.modifier(ConfirmSheetAction(action: $pendingResource, connection: connection, dismissOnSuccess: false) { _ in
                    docker.finishCreation(draft, in: section)
                })
                let grid = resourceGrid
                RecordList(rows: docker.visibleResources, error: docker.resources.error, loading: docker.resources.loading,
                           filtered: !docker.query.isEmpty, selected: model.inspectorVisible ? model.inspection?.id : nil,
                           rowStyle: .singleLine, header: { grid.header }) { item in
                    resource(item, grid: grid)
                }
                .task(id: docker.checkID) { await docker.checkImages(on: connection) }
                .task(id: docker.section.rawValue + model.refreshID.uuidString) {
                    await docker.pollResources(on: connection, revision: model.refreshID)
                }
            }
        }
        .sheet(item: $health) { ContainerHealthView(item:$0,connection:connection) }
        .sheet(isPresented: $creating) { ContainerCreator(connection: connection, draft: ContainerDraft(image: creationImage)) }
        .sheet(isPresented: $cleanup) { DockerCleanup(connection: connection) }
        .sheet(item: $browsing) { DockerBrowser(connection: connection, item: $0) }
        .sheet(item: $environment) { deployment in
            EnvironmentEditor(connection: connection, deployment: deployment)
        }
        .onChange(of: docker.section) {
            model.sectionRequests.cancel()
            model.inspection = nil
        }
    }

    private func inspect(_ item: ContainerRow, edit: Bool) {
        docker.inspect(item, edit: edit, on: connection, workspace: model) { environment = $0 }
    }

    private func createResource() {
        do {
            pendingResource = try docker.change(docker.name, remove: false)
                .requiring { [weak docker, section = docker.section, name = docker.name] in
                    docker?.section == section && docker?.name == name
                }
        } catch { model.error = error.localizedDescription }
    }

    private var resourceGrid: RecordGrid {
        let images = docker.section == .images
        return RecordGrid(columns: [
            .init(tr("Resource"), weight: 64, minimum: 164),
            .init(images ? tr("Status") : tr("Driver"), weight: 24, minimum: 140),
            .init(images ? tr("Size") : docker.section == .networks ? "ID" : tr("Scope"),
                  weight: 12, minimum: 110, numeric: images)
        ], actionsWidth: images ? 92 : LayoutMetrics.rowActionSize)
    }

    private func resource(_ item: DockerResource, grid: RecordGrid) -> some View {
        let section = docker.section
        let pull = section == .images
        return grid.row(open: {
            model.inspect(.record(item, title: item.name, symbol: section.symbol, in: docker.resources) { row in
                [(tr("Type"), section.title), (tr("Resource"), row.reference),
                 (pull ? tr("Created") : tr("Driver"), row.subtitle),
                 (pull ? tr("Size") : section == .networks ? "ID" : tr("Scope"), row.detail)]
            })
        }) {
            HStack(spacing: Spacing.small) {
                Glyph(name: section.symbol)
                Text(item.name).font(.rowTitle).truncationMode(.middle).help(item.name)
            }
            if pull, let update = docker.updates[item.id] {
                switch update {
                case .unknown(let issue):
                    StateLabel(.init(update.label, .unknown)).help(issue)
                case .available, .current:
                    StateLabel(.init(update.label, update == .current ? .healthy : .warning))
                }
            } else if pull && docker.checking { ProgressView().controlSize(.mini) }
            else { Text(item.subtitle).foregroundStyle(Palette.muted).help(item.subtitle) }
            Text(item.detail).help(item.detail)
        } commands: {
            HStack(spacing: Spacing.tight) {
                if pull && !item.reference.hasPrefix("sha256:") {
                    IconButton("plus.square", tr("Create container"), subject: item.name) {
                        creationImage = item.reference
                        creating = true
                    }.disabled(model.changing)
                }
                if pull && docker.updates[item.id] == .available {
                    IconButton("arrow.down.circle", tr("Pull Image"), subject: item.name) {
                        model.propose { try docker.change(for: item, remove: false) }
                    }.disabled(model.changing)
                }
                IconButton("trash", tr("Remove \(item.name)")) {
                    model.propose { try docker.change(for: item, remove: true) }
                }.disabled(model.changing || (section == .networks && ["bridge", "host", "none"].contains(item.name)))
            }.frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    static var containerGrid: RecordGrid {
        RecordGrid(columns: [
            .init(tr("Container"), weight: 28, minimum: 132),
            .init(tr("Status"), weight: 12, minimum: 100),
            .init(tr("Ports"), weight: 20, minimum: 76),
            .init("CPU", weight: 20, minimum: 56, numeric: true),
            .init("RAM", weight: 20, minimum: 56, numeric: true)
        ], actionsWidth: 164)
    }

    private func container(_ item: ContainerRow, grid: RecordGrid) -> some View {
        let running = item.isRunning
        let samples = running ? model.dockerHistory.samples(for: item.id) : []
        let bindings = PublishedPort.parse(item.ports)
        let current: @MainActor () -> Bool = { [weak docker] in docker?.isCurrent(item) == true }
        let open = { if current() { model.inspect(.container(item)) } }
        return grid.row {
            Button(action: open) {
                HStack(spacing: Spacing.compact) {
                    Glyph(name: "cube")
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        ContainerNameLabel(item: item)
                        Text(item.image).font(.detailText).foregroundStyle(Palette.muted).help(item.image)
                    }.truncationMode(.middle)
                }.frame(maxWidth: .infinity, minHeight: LayoutMetrics.rowActionSize, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
            VStack(alignment: .leading, spacing: Spacing.tight) {
                if !running { StateLabel(item.displayStatus) }
                if let health = item.healthStatus {
                    ContainerHealthLabel(health: health)
                } else if let exit = item.exitInfo {
                    ViewThatFits(in: .horizontal) {
                        Text(exit.title).fixedSize()
                        Text(exit.code)
                    }.font(.detailText).foregroundStyle(Palette.muted).accessibilityLabel(exit.title)
                } else if (running || item.ports.isEmpty) && !item.runtimeTitle.isEmpty {
                    Text(item.runtimeTitle).font(.detailText).foregroundStyle(Palette.muted)
                }
            }
            .frame(maxWidth: .infinity, minHeight: LayoutMetrics.rowActionSize, alignment: .leading)
            .help(item.statusTitle).contentShape(Rectangle()).onTapGesture(perform: open)
            if bindings.isEmpty {
                Text(item.ports.isEmpty ? "—" : item.ports).foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, minHeight: LayoutMetrics.rowActionSize, alignment: .leading)
                    .help(item.ports.isEmpty ? item.statusTitle : item.ports).contentShape(Rectangle()).onTapGesture(perform: open)
            } else {
                DockerPortLinks(bindings: bindings, ports: item.ports, server: connection.server, subject: item.name) {
                    docker.isCurrent(item, matchingPorts: true)
                }
            }
            ContainerMetric(label: "CPU", values: samples.map(\.cpu), color: Palette.Chart.cpu)
                .contentShape(Rectangle()).onTapGesture(perform: open)
            ContainerMetric(label: "RAM", values: samples.map(\.memory), color: Palette.Chart.memory)
                .contentShape(Rectangle()).onTapGesture(perform: open)
        } commands: {
            HStack(spacing: Spacing.tight) {
                IconButton("doc.text", tr("Container logs"), subject: item.name) {
                    if current() { model.openLogs(.container(id: item.id, name: item.name)) }
                }
                IconButton("terminal", tr("Open /bin/sh"), subject: item.name) {
                    if current() { model.openShell(in: item) }
                }
                .contextMenu {
                    Button(tr("Open /bin/bash")) {
                        if current() { model.openShell(in: item, bash: true) }
                    }.disabled(!running)
                }
                .disabled(!running)
                CommandDivider()
                ContainerControls(item: item, isAvailable: current)
                    .frame(width: 2 * LayoutMetrics.rowActionSize + Spacing.tight, alignment: .leading)
                MoreMenu(subject: item.name) {
                    Button(tr("Health and resource limits")) { if current() { health = item } }
                    Button(tr("Container files")) { if current() { browsing = item } }
                    Button(tr("Update container")) { if current() { inspect(item, edit: false) } }
                    Button(tr("Environment variables")) { if current() { inspect(item, edit: true) } }
                }.disabled(docker.inspecting || model.changing)
            }
        }
    }
}
