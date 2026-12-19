import SwiftUI

struct DockerView: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @Bindable var docker: DockerViewModel
    @State private var environment: ContainerDeployment?
    @State private var creationImage = ""
    @State private var creating = false
    @State private var cleanup = false
    @State private var graph = false
    @State private var health: ContainerRow?
    @State private var browsing: ContainerRow?

    private var pull: Bool { docker.section == .images }

    var body: some View {
        VStack(spacing: Spacing.row) {
            HStack(spacing: Spacing.row) {
                Picker(tr("Category"), selection: $docker.section) {
                    ForEach(DockerSection.allCases) { Text($0.title).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer(minLength: 0)
                SearchBox(query: $docker.query, hint: tr("Search")).frame(maxWidth: 250)
            }
            if docker.section == .compose {
                ComposeView(connection: connection, query: docker.query, vm: docker.compose)
            } else if docker.section == .containers {
                if let error = model.dockerHistory.error { Notice(text: tr("Docker stats · ") + error) }
                HStack {
                    Button(tr("Create container")) { creationImage = ""; creating = true }.buttonStyle(ActionStyle(primary: true)).disabled(model.changing)
                    Button(tr("Clean up")) { cleanup = true }.buttonStyle(ActionStyle()).disabled(model.changing)
                    IconButton("point.3.connected.trianglepath.dotted", tr("Resource map")) { graph = true }.barControl()
                    if docker.inspecting || model.changing { ProgressView().controlSize(.small) }
                    Toggle(tr("Running only"), isOn: $docker.runningOnly).toggleStyle(.checkbox)
                    Spacer()
                    if let all = docker.containers.value {
                        Text(tr("\(String(all.filter { $0.state == "running" }.count)) of \(String(all.count)) running"))
                            .monospacedDigit().foregroundStyle(Palette.muted)
                    }
                }
                RecordList(rows: docker.visibleContainers, error: docker.containers.error, loading: docker.containers.loading) { item in
                    container(item)
                }
                .task(id: model.refreshID) {
                    await docker.pollContainers(on: connection, revision: model.refreshID)
                }
            } else {
                HStack {
                    if pull {
                        Button(docker.checking ? tr("Cancel") : tr("Check updates")) {
                            docker.toggleChecks()
                        }.buttonStyle(ActionStyle()).disabled(docker.resources.value?.isEmpty != false)
                    }
                    TextField(pull ? tr("Image name, such as nginx:stable") : docker.section == .networks ? tr("Network name") : tr("Volume name"),
                              text: $docker.name).formField()
                    Button(pull ? tr("Pull Image") : docker.section == .networks ? tr("Create Network") : tr("Create Volume")) {
                        change(docker.name, remove: false)
                    }.buttonStyle(ActionStyle(primary: true)).disabled(docker.name.isEmpty || model.changing)
                }
                RecordList(rows: docker.visibleResources, error: docker.resources.error, loading: docker.resources.loading) { item in
                    resource(item)
                }
                .task(id: docker.checkID) { await docker.checkImages(on: connection) }
                .task(id: docker.section.rawValue + model.refreshID.uuidString) {
                    await docker.pollResources(on: connection, revision: model.refreshID)
                }
            }
        }
        .sheet(isPresented: $graph) { DockerGraphView(connection:connection) }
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

    private func change(_ value: String, remove: Bool, title: String? = nil) {
        model.propose { try docker.change(value, remove: remove, title: title) }
    }

    private func resource(_ item: DockerResource) -> some View {
        let section = docker.section
        let pull = section == .images
        return HStack(spacing: Spacing.row) {
            Button {
                model.inspect(.details(item.name, section.symbol, { [(tr("Type"), section.title), (tr("Resource"), item.reference),
                    (pull ? tr("Created") : tr("Driver"), item.subtitle), (pull ? tr("Size") : section == .networks ? "ID" : tr("Scope"), item.detail)] }))
            } label: {
                HStack(spacing: Spacing.control) {
                    Glyph(name: section.symbol, size: 32)
                    Text(item.name).fontWeight(.semibold).truncationMode(.middle).help(item.name)
                    Spacer()
                    if pull, let update = docker.updates[item.id] {
                        switch update {
                        case .unknown(let issue):
                            Label(update.label, systemImage: "questionmark.circle").foregroundStyle(Palette.muted).help(issue)
                        case .available, .current:
                            StateLabel(text: update.label, color: update == .current ? Palette.green : Palette.amber)
                        }
                    } else if pull && docker.checking { ProgressView().controlSize(.mini) }
                    else { Text(item.subtitle).foregroundStyle(Palette.muted) }
                    Text(item.detail).monospacedDigit().frame(width: 108, alignment: .trailing)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if pull && !item.reference.hasPrefix("sha256:") {
                IconButton("plus.square", tr("Create container")) {
                    creationImage = item.reference
                    creating = true
                }.disabled(model.changing)
            }
            if pull && docker.updates[item.id] == .available {
                IconButton("arrow.down.circle", tr("Pull Image")) { change(item.reference, remove: false) }
                    .disabled(model.changing)
            }
            IconButton("trash", tr("Remove \(item.name)")) { change(item.reference, remove: true, title: item.name) }
                .disabled(model.changing || (section == .networks && ["bridge", "host", "none"].contains(item.name)))
        }.lineLimit(1).padding(.vertical, 9).padding(.horizontal, Spacing.row)
    }

    private func container(_ item: ContainerRow) -> some View {
        let running = item.state == "running"
        let samples = model.dockerHistory.samples(for: item.id)
        let ports = PublishedPort.parse(item.ports)
        return HStack(spacing: Spacing.control) {
            Button { model.inspect(.container(item)) } label: {
                HStack(spacing: Spacing.row) {
                    Glyph(name: "cube", size: 34)
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        HStack(spacing: 7) {
                            Text(item.name).font(.headline).help(item.name)
                            StateLabel(text: item.stateTitle, color: running ? Palette.green : Palette.muted)
                                .font(.detailText).fixedSize()
                        }
                        HStack(spacing: 7) {
                            if !item.health.isEmpty { HealthBadge(status:item.health).font(.caption).fixedSize() }
                            Text(item.image).foregroundStyle(Palette.muted).truncationMode(.middle).help(item.image)
                        }
                        Text(item.ports.isEmpty ? item.statusTitle : item.ports).foregroundStyle(Palette.muted)
                            .font(.detailText).help(item.statusTitle + " · " + item.ports)
                    }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    if running {
                        ResourceGraphs(samples: samples).frame(minWidth: 165, idealWidth: 215, maxWidth: 255)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            HStack(spacing: 2) {
                if !ports.isEmpty { DockerPortsMenu(bindings:ports,server:connection.server) }
                IconButton("doc.text", tr("Container logs")) { model.openLogs(.container(id: item.id, name: item.name)) }
                IconButton("terminal", tr("Open /bin/sh")) { model.openShell(in: item) }.disabled(!running)
                    .contextMenu { Button(tr("Open /bin/bash")) { model.openShell(in: item, bash: true) } }
                ContainerControls(item: item)
                Menu {
                    Button(tr("Health and resource limits")) { health = item }
                    Button(tr("Container files")) { browsing = item }
                    Button(tr("Update container")) { inspect(item, edit: false) }
                    Button(tr("Environment variables")) { inspect(item, edit: true) }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize().disabled(docker.inspecting || model.changing)
            }
        }
        .padding(.horizontal, Spacing.row).padding(.vertical, Spacing.row)
        .background(model.inspectorVisible && model.inspection?.id == item.id ? Palette.blue.opacity(0.13) : Color.clear)
    }
}
