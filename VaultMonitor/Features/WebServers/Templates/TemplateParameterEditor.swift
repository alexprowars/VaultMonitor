import SwiftUI

struct TemplateParameterEditor: View {
    let initial: TemplateParameter
    let reserved: Set<String>
    let save: (TemplateParameter) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var parameter: TemplateParameter
    @State private var minimum: String
    @State private var maximum: String
    @State private var choices: String
    @State private var issue: String?

    init(initial: TemplateParameter, reserved: Set<String>, save: @escaping (TemplateParameter) -> Void) {
        self.initial = initial
        self.reserved = reserved
        self.save = save
        _parameter = State(initialValue: initial)
        _minimum = State(initialValue: initial.min.map(String.init) ?? "")
        _maximum = State(initialValue: initial.max.map(String.init) ?? "")
        _choices = State(initialValue: initial.choices.joined(separator: "\n"))
    }

    private var dirty: Bool {
        parameter != initial || choices != initial.choices.joined(separator: "\n") ||
        minimum != (initial.min.map(String.init) ?? "") || maximum != (initial.max.map(String.init) ?? "")
    }

    var body: some View {
        EditorSheet(title: initial.key.isEmpty ? tr("Add parameter") : tr("Edit parameter"), symbol: "curlybraces",
                    context: "{{" + parameter.key + "}}", width: LayoutMetrics.formWidth, dirty: dirty, message: issue) {
            HStack(alignment: .fieldCenter, spacing: Spacing.row) {
                Field(label: tr("Variable name"), required: true) {
                    TextField("backend_port", text: $parameter.key).formField()
                }
                Field(label: tr("Field label"), required: true) {
                    TextField(tr("Port"), text: $parameter.label).formField()
                }
            }
            HStack(alignment: .fieldCenter, spacing: Spacing.row) {
                Field(label: tr("Type")) {
                    FieldMenu(label: tr("Type"), selection: $parameter.type, values: TemplateParameter.Kind.allCases) { $0.title }
                }
                Field(label: tr("Default value")) { TextField("", text: $parameter.defaultValue).formField() }
            }
            if parameter.type == .integer {
                HStack(alignment: .fieldCenter, spacing: Spacing.row) {
                    Field(label: tr("Minimum")) { TextField("", text: $minimum).formField() }
                    Field(label: tr("Maximum")) { TextField("", text: $maximum).formField() }
                }
            }
            if parameter.type == .list {
                Field(label: tr("Choices, one per line"), required: true) {
                    TextEditor(text: $choices).font(.codeText).frame(height: 76)
                        .scrollContentBackground(.hidden).padding(Spacing.small).panel(Palette.field)
                }
            }
            Field(label: tr("Hint")) { TextField("", text: $parameter.hint).formField() }
            Toggle(tr("Required"), isOn: $parameter.required).toggleStyle(.checkbox)
            Text(tr("Values are single Nginx arguments. Leave passwords and keys out of defaults."))
                .font(.detailText).foregroundStyle(Palette.muted)
        } actions: {
            Button(tr("Save")) { submit() }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
        }
    }

    private func submit() {
        do {
            var result = parameter
            guard !reserved.contains(result.key) else { throw Failure(tr("Duplicate variable \(result.key).")) }
            if result.type == .integer && ((!minimum.isEmpty && Int(minimum) == nil) || (!maximum.isEmpty && Int(maximum) == nil)) {
                throw Failure(tr("Check the numeric range."))
            }
            result.min = result.type == .integer ? Int(minimum) : nil
            result.max = result.type == .integer ? Int(maximum) : nil
            result.choices = result.type == .list ? choices.split(whereSeparator: \.isNewline).map(String.init) : []
            try result.validateDefinition()
            save(result)
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}

struct TemplateValueField: View {
    let parameter: TemplateParameter
    @Binding var value: String
    var connection: SSHSession?
    var problem: SiteWizardModel.Issue?
    @State private var choosing = false

    var body: some View {
        Field(label: parameter.label, hint: "{{" + parameter.key + "}}", required: parameter.required) {
            if parameter.type == .list {
                FieldMenu(label: parameter.label, selection: $value, values: [""] + parameter.choices) {
                    $0.isEmpty ? "—" : $0
                }.formTarget(.parameter(parameter.key), problem)
            } else {
                HStack(alignment: .top, spacing: Spacing.compact) {
                    TextField(parameter.type.title, text: $value).formField().formTarget(.parameter(parameter.key), problem)
                    if parameter.type == .path, let connection {
                        Button(tr("Choose…")) { choosing = true }.buttonStyle(ActionStyle()).fieldControl()
                            .sheet(isPresented: $choosing) {
                                RemoteFolderPicker(connection: connection, folder: FolderTab(value.hasPrefix("/") ? value : "/")) {
                                    value = $0
                                }
                            }
                    }
                }
            }
            if !parameter.hint.isEmpty {
                Text(parameter.hint).font(.detailText).foregroundStyle(Palette.muted)
            }
        }
    }
}
