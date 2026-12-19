import SwiftUI

struct ContainerCreator: View {
    let connection: SSHSession
    @Environment(\.dismiss) private var dismiss
    @State var draft = ContainerDraft()
    @State private var action: RemoteChange?
    @State private var issue: String?
    @State private var choices = ContainerChoices()

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Label(tr("Create container"), systemImage: "shippingbox").font(.dialogTitle)
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    HStack {
                        TextField(tr("Container name"), text: $draft.name).formField().frame(width: 212)
                        field(tr("Image name, such as nginx:stable"), $draft.image, choices.images)
                    }
                    HStack {
                        field(tr("Network (default bridge)"), $draft.network, choices.networks)
                        Picker(tr("Restart policy"), selection: $draft.policy) {
                            Text(tr("Never")).tag("no")
                            Text(tr("Unless stopped")).tag("unless-stopped")
                            Text(tr("On failure")).tag("on-failure")
                            Text(tr("Always")).tag("always")
                        }.frame(width: 280)
                    }
                    portRows
                    mountRows
                    variables
                    DisclosureGroup(tr("Override image command")) {
                        TextEditor(text: $draft.arguments).font(.codeText)
                            .scrollContentBackground(.hidden).frame(height: 75).padding(7).panel(Palette.field)
                        Text(tr("One argument per line. Leave empty to use the image defaults.")).foregroundStyle(Palette.muted)
                    }
                    Text(tr("Missing images will be pulled. New named volumes are created if needed."))
                        .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }.padding(.trailing, 5)
            }
            if let issue { Notice(text: issue) }
            HStack {
                Toggle(tr("Start after creation"), isOn: $draft.start).toggleStyle(.checkbox)
                Spacer()
                Button(tr("Cancel")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Button(tr("Create")) {
                    do { action = try draft.change() }
                    catch { issue = error.localizedDescription }
                }.buttonStyle(ActionStyle(primary: true)).disabled(draft.name.isEmpty || draft.image.isEmpty)
            }
        }.frame(height: 470).sheetBody(width: 665)
        .modifier(ConfirmSheetAction(action: $action, connection: connection))
        .task { await choices.load(on: connection) }
    }

    private func field(_ title: String, _ value: Binding<String>, _ choices: [String]) -> some View {
        HStack(spacing: Spacing.tight) {
            TextField(title, text: value).formField()
            if !choices.isEmpty {
                Menu {
                    ForEach(choices, id: \.self) { name in Button(name) { value.wrappedValue = name } }
                } label: { Image(systemName: "chevron.down") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(tr("Choose existing"))
            }
        }
    }

    private func add(_ title: String, _ perform: @escaping () -> Void) -> some View {
        HStack {
            Text(title).fontWeight(.semibold)
            Spacer()
            IconButton("plus.circle", tr("Add") + " · " + title, action: perform)
        }
    }

    private var portRows: some View {
        VStack(spacing: 7) {
            add(tr("Ports")) { draft.ports.append(.init()) }
            ForEach($draft.ports) { $port in
                HStack {
                    TextField(tr("Host port"), text: $port.host).formField()
                    Image(systemName: "arrow.right")
                    TextField(tr("Container port"), text: $port.target).formField()
                    Picker("", selection: $port.transport) { Text("TCP").tag("tcp"); Text("UDP").tag("udp") }.labelsHidden().fixedSize()
                    Toggle("127.0.0.1", isOn: $port.local).toggleStyle(.checkbox).help(tr("Bind only to localhost"))
                    IconButton("minus.circle", tr("Delete")) { draft.ports.removeAll { $0.id == port.id } }
                }
            }
        }.padding(.horizontal, Spacing.control).padding(.vertical, Spacing.small).panel()
    }

    private var mountRows: some View {
        VStack(spacing: 7) {
            add(tr("Volumes")) { draft.mounts.append(.init()) }
            ForEach($draft.mounts) { $mount in
                HStack {
                    field(tr("Volume name"), $mount.volume, choices.volumes)
                    Image(systemName: "arrow.right")
                    TextField(tr("Container path"), text: $mount.target).formField()
                    Toggle(tr("Read only"), isOn: $mount.readOnly).toggleStyle(.checkbox)
                    IconButton("minus.circle", tr("Delete")) { draft.mounts.removeAll { $0.id == mount.id } }
                }
            }
        }.padding(.horizontal, Spacing.control).padding(.vertical, Spacing.small).panel()
    }

    private var variables: some View {
        VStack(spacing: 7) {
            add(tr("Environment variables")) { draft.environment.append(.init(key: "", value: "")) }
            ForEach($draft.environment) { $row in
                HStack {
                    TextField(tr("Name"), text: $row.key).formField()
                    if row.visible { TextField(tr("Value"), text: $row.value).formField() }
                    else { SecureField(tr("Value"), text: $row.value).formField() }
                    IconButton(row.visible ? "eye.slash" : "eye", row.visible ? tr("Hide value") : tr("Show value")) { row.visible.toggle() }
                    IconButton("minus.circle", tr("Delete")) { draft.environment.removeAll { $0.id == row.id } }
                }
            }
        }.padding(.horizontal, Spacing.control).padding(.vertical, Spacing.small).panel()
    }
}
