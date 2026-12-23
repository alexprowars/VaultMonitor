import SwiftUI

struct ContainerCreator: View {
    let connection: SSHSession
    @State var draft = ContainerDraft()
    @State private var initial: ContainerDraft?
    @State private var action: RemoteChange?
    @State var issue: ContainerDraft.Issue?
    @State private var error: String?
    @State var expanded: Set<ContainerDraft.Section> = []
    @State private var choices = ContainerChoices()
    private var hiddenIssue: Bool {
        guard let section = issue?.target.section else { return false }
        return !expanded.contains(section)
    }

    var body: some View {
        EditorSheet(title: tr("Create container"), symbol: "shippingbox",
                    context: connection.server.name + " · " + connection.server.address,
                    dirty: initial.map { $0 != draft } ?? false,
                    message: hiddenIssue ? issue?.message : error, reveal: hiddenIssue ? { prepare() } : nil) {
            HStack(alignment: .top, spacing: Spacing.row) {
                Field(label: tr("Container name")) {
                    TextField("nginx-web", text: $draft.name).formField().formTarget(.name, issue)
                }.frame(width: 215)
                Field(label: tr("Image")) {
                    choice("nginx:stable", $draft.image, choices.images, .image)
                }
            }
            HStack(alignment: .top, spacing: Spacing.row) {
                Field(label: tr("Network")) {
                    choice("bridge", $draft.network, choices.networks, .network)
                }.frame(width: 215)
                Field(label: tr("Restart policy")) {
                    FieldMenu(label: tr("Restart policy"), selection: $draft.policy,
                              values: ["no", "unless-stopped", "on-failure", "always"]) { value in
                        switch value {
                        case "unless-stopped": tr("Unless stopped")
                        case "on-failure": tr("On failure")
                        case "always": tr("Always")
                        default: tr("Never")
                        }
                    }
                }
            }
            Toggle(tr("Start after creation"), isOn: $draft.start).toggleStyle(.checkbox)
            sections
            Text(tr("Missing images will be pulled. New named volumes are created if needed."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        } actions: {
            CreateButton(tr("Create"), action: prepare).keyboardShortcut(.defaultAction)
                .disabled(issue != nil)
        }
        .onAppear { if initial == nil { initial = draft } }
        .onChange(of: draft) {
            error = nil
            guard let issue else { return }
            // Recheck the offending control without stealing focus on every keystroke.
            do { _ = try draft.change(); self.issue = nil }
            catch let next as ContainerDraft.Issue where next.target == issue.target { }
            catch { self.issue = nil }
        }
        .modifier(ConfirmSheetAction(action: $action, connection: connection))
        .task { await choices.load(on: connection) }
    }

    private var sections: some View {
        VStack(spacing: Spacing.compact) {
            section(.ports, tr("Ports"), "network", draft.portSummary) { portRows }
            section(.mounts, tr("Volumes"), "externaldrive", draft.mountSummary) { mountRows }
            section(.environment, tr("Environment variables"), "list.bullet.rectangle", String(draft.environment.count)) {
                variables
            }
            section(.arguments, tr("Command"), "terminal", draft.arguments.isEmpty ? tr("Image default") : tr("Custom")) {
                TextEditor(text: $draft.arguments).font(.codeText).accessibilityLabel(tr("Override image command"))
                    .scrollContentBackground(.hidden).frame(height: 75).padding(Spacing.compact)
                    .panel(Palette.field, radius: LayoutMetrics.fieldRadius).formTarget(.arguments, issue)
                Text(tr("One argument per line. Leave empty to use the image defaults.")).foregroundStyle(Palette.muted)
            }
        }
    }

    private func prepare() {
        do { action = try draft.change() }
        catch let problem as ContainerDraft.Issue {
            if let section = problem.target.section { expanded.insert(section) }
            issue = problem
        } catch { self.error = error.localizedDescription }
    }

    private func section<C: View>(_ key: ContainerDraft.Section, _ title: String, _ symbol: String,
                                  _ summary: String, @ViewBuilder content: @escaping () -> C) -> some View {
        FormSection(title: title, symbol: symbol, summary: summary, expanded: Binding(
            get: { expanded.contains(key) },
            set: { if $0 { expanded.insert(key) } else { expanded.remove(key) } }),
            invalid: issue?.target.section == key, content: content)
    }

    private func choice(_ hint: String, _ value: Binding<String>, _ choices: [String],
                        _ input: ContainerDraft.Input) -> some View {
        HStack(alignment: .top, spacing: Spacing.tight) {
            TextField(hint, text: value).formField().formTarget(input, issue)
            if !choices.isEmpty {
                Menu {
                    ForEach(choices, id: \.self) { name in Button(name) { value.wrappedValue = name } }
                } label: { Image(systemName: "chevron.down").frame(width: LayoutMetrics.rowActionSize) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().fieldControl()
                .accessibilityLabel(tr("Choose existing")).help(tr("Choose existing"))
            }
        }
    }

    private func add(_ title: String, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: "plus").font(.controlLabel).foregroundStyle(Palette.accent)
                .frame(minHeight: LayoutMetrics.rowActionSize).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @ViewBuilder private var portRows: some View {
        Grid(alignment: .topLeading, horizontalSpacing: Spacing.compact, verticalSpacing: Spacing.small) {
            if !draft.ports.isEmpty {
                GridRow {
                    Text(tr("Host port"))
                    Text(tr("Container port"))
                    Text(tr("Protocol"))
                }.font(.controlLabel).foregroundStyle(Palette.muted)
            }
            ForEach($draft.ports) { $port in
                GridRow {
                    TextField("8080", text: $port.host).formField().accessibilityLabel(tr("Host port"))
                        .formTarget(.host(port.id), issue)
                    TextField("80", text: $port.target).formField().accessibilityLabel(tr("Container port"))
                        .formTarget(.target(port.id), issue)
                    FieldMenu(label: tr("Protocol"), selection: $port.transport, values: ["tcp", "udp"]) {
                        $0.uppercased()
                    }.frame(width: 92)
                    Toggle("127.0.0.1", isOn: $port.local).toggleStyle(.checkbox).fixedSize()
                        .frame(height: LayoutMetrics.fieldHeight).help(tr("Bind only to localhost"))
                    IconButton("minus.circle", tr("Delete"), subject: rowName(tr("Ports"), port.id, draft.ports)) {
                        draft.ports.removeAll { $0.id == port.id }
                    }.fieldControl()
                }
            }
        }
        add(tr("Add port")) { draft.ports.append(.init()) }
    }

    @ViewBuilder private var mountRows: some View {
        Grid(alignment: .topLeading, horizontalSpacing: Spacing.compact, verticalSpacing: Spacing.small) {
            if !draft.mounts.isEmpty {
                GridRow {
                    Text(tr("Volume name"))
                    Text(tr("Container path"))
                }.font(.controlLabel).foregroundStyle(Palette.muted)
            }
            ForEach($draft.mounts) { $mount in
                GridRow {
                    choice(tr("Volume name"), $mount.volume, choices.volumes, .volume(mount.id))
                    TextField("/data", text: $mount.target).formField().accessibilityLabel(tr("Container path"))
                        .formTarget(.path(mount.id), issue)
                    Toggle(tr("Read only"), isOn: $mount.readOnly).toggleStyle(.checkbox).fixedSize()
                        .frame(height: LayoutMetrics.fieldHeight)
                    IconButton("minus.circle", tr("Delete"), subject: rowName(tr("Volumes"), mount.id, draft.mounts)) {
                        draft.mounts.removeAll { $0.id == mount.id }
                    }.fieldControl()
                }
            }
        }
        add(tr("Add volume")) { draft.mounts.append(.init()) }
    }

    @ViewBuilder private var variables: some View {
        Grid(alignment: .topLeading, horizontalSpacing: Spacing.compact, verticalSpacing: Spacing.small) {
            if !draft.environment.isEmpty {
                GridRow {
                    Text(tr("Name"))
                    Text(tr("Value"))
                }.font(.controlLabel).foregroundStyle(Palette.muted)
            }
            ForEach($draft.environment) { $row in
                let subject = rowName(tr("Environment variables"), row.id, draft.environment)
                GridRow {
                    TextField(tr("Name"), text: $row.key).formField().formTarget(.key(row.id), issue)
                    Group {
                        if row.visible { TextField(tr("Value"), text: $row.value) }
                        else { SecureField(tr("Value"), text: $row.value) }
                    }.formField().formTarget(.value(row.id), issue)
                    IconButton(row.visible ? "eye.slash" : "eye", row.visible ? tr("Hide value") : tr("Show value"),
                               subject: subject) { row.visible.toggle() }.fieldControl()
                    IconButton("minus.circle", tr("Delete"), subject: subject) {
                        draft.environment.removeAll { $0.id == row.id }
                    }.fieldControl()
                }
            }
        }
        add(tr("Add variable")) { draft.environment.append(.init(key: "", value: "")) }
    }

    private func rowName<T: Identifiable>(_ title: String, _ id: T.ID, _ rows: [T]) -> String {
        title + " " + String(1 + (rows.firstIndex { $0.id == id } ?? 0))
    }
}
