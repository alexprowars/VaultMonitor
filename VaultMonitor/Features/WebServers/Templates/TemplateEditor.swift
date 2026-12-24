import SwiftUI

struct TemplateEditor: View {
    private let original: NginxTemplate?
    private let store: TemplateStore
    @Environment(\.dismiss) private var dismiss
    @State private var template: NginxTemplate
    @State private var page = 0
    @State private var showSource = false
    @State private var tools = CodeText.Tools()
    @State private var parameter: TemplateParameter?
    @State private var values: [String: String] = [:]
    @State private var samples = [
        "domain": "example.org", "server_names": "example.org www.example.org",
        "root": "/var/www/example.org", "php_endpoint": "unix:/run/php/php8.4-fpm.sock", "php_version": "8.4",
        "ssl_certificate": "/etc/letsencrypt/live/example.org/fullchain.pem",
        "ssl_certificate_key": "/etc/letsencrypt/live/example.org/privkey.pem",
        "ssl_trusted_certificate": "/etc/letsencrypt/live/example.org/chain.pem",
        "acme_root": "/var/www/vm-acme-example.org", "auth_file": "/etc/nginx/vaultmonitor-auth/example.org"
    ]
    @State private var issue: String?
    @State private var saving = false

    init(draft: TemplateDraft, store: TemplateStore) {
        self.original = draft.original
        self.store = store
        _template = State(initialValue: draft.original ?? draft.copy ?? NginxTemplate())
    }

    private var dirty: Bool {
        if let original { return original != template }
        return !template.name.isEmpty || !template.source.isEmpty ||
            !template.metadata.description.isEmpty || !template.parameters.isEmpty
    }

    var body: some View {
        EditorSheet(title: original == nil ? tr("New template") : tr("Edit template"), symbol: "doc.text",
                    context: tr("Nginx templates") + " · " + store.root.path, width: LayoutMetrics.documentWidth,
                    dirty: dirty, message: issue) {
            PanelTabs(section: $page, titles: [tr("Configuration"), tr("Parameters"), tr("Preview")])
                .frame(maxWidth: .infinity, alignment: .leading)
            switch page {
            case 0: configuration
            case 1: parameters
            default: preview
            }
        } actions: {
            if saving { ProgressView().controlSize(.small) }
            Button(tr("Save")) { save() }.buttonStyle(ActionStyle(primary: true))
                .keyboardShortcut("s").disabled(!dirty)
        }
        .onChange(of: template) { issue = nil }
        .onChange(of: page) { issue = nil }
        .disabled(saving)
        .sheet(item: $parameter) { field in
            TemplateParameterEditor(initial: field, reserved: Set(template.parameters.map(\.key)).subtracting([field.key])) { result in
                if let index = template.parameters.firstIndex(where: { $0.key == field.key }) {
                    template.metadata.parameters[index] = result
                    values[field.key] = nil
                    if field.key != result.key {
                        template.source = template.source.replacingOccurrences(of: "{{" + field.key + "}}", with: "{{" + result.key + "}}")
                    }
                } else {
                    template.metadata.parameters.append(result)
                }
            }
        }
    }

    private var configuration: some View {
        VStack(alignment: .leading, spacing: Spacing.control) {
            HStack(alignment: .fieldCenter, spacing: Spacing.row) {
                Field(label: tr("Name"), required: true) { TextField("", text: $template.metadata.name).formField() }
                Field(label: tr("Description")) { TextField("", text: $template.metadata.description).formField() }
            }
            HStack {
                Text("nginx.conf.tpl").font(.codeText).foregroundStyle(Palette.muted)
                Spacer()
                Menu(tr("Insert variable")) {
                    ForEach(NginxTemplate.systemKeys, id: \.self) { key in
                        Button("{{" + key + "}}") { tools.insert("{{" + key + "}}") }
                    }
                    if !template.parameters.isEmpty {
                        Divider()
                        ForEach(template.parameters) { field in
                            Button(field.label + " · {{" + field.key + "}}") { tools.insert("{{" + field.key + "}}") }
                        }
                    }
                }.fixedSize()
            }
            CodeText(text: $template.source, nginx: true, tools: tools,
                     variables: Set(NginxTemplate.systemKeys + template.parameters.map(\.key)))
                .frame(height: 210).panel(Palette.field, radius: LayoutMetrics.fieldRadius)
                .clipShape(RoundedRectangle(cornerRadius: LayoutMetrics.fieldRadius))
            Text(tr("Use only trusted configurations. Do not paste passwords or private keys."))
                .font(.detailText).foregroundStyle(Palette.muted)
        }
    }

    private var parameters: some View {
        VStack(alignment: .leading, spacing: Spacing.row) {
            HStack {
                Text(tr("Template parameters")).font(.groupHeading)
                Spacer()
                CreateButton(tr("Add parameter"), primary: false) { parameter = TemplateParameter() }
            }
            Text(tr("Insert each parameter in the configuration as {{name}}. System variables are available without a definition."))
                .font(.detailText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            ForEach(template.parameters) { field in
                HStack(spacing: Spacing.control) {
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        Text(field.label).font(.rowTitle)
                        Text("{{" + field.key + "}}").font(.codeDetail).foregroundStyle(Palette.muted)
                    }
                    Spacer()
                    Text(field.type.title)
                    Text(field.defaultValue.isEmpty ? "—" : field.defaultValue)
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: 130, alignment: .trailing)
                    IconButton("square.and.pencil", tr("Edit"), subject: field.label) { parameter = field }
                    IconButton("trash", tr("Remove"), subject: field.label) {
                        template.metadata.parameters.removeAll { $0.key == field.key }
                        values[field.key] = nil
                    }
                }.padding(Spacing.control).panel()
            }
        }
    }

    private var preview: some View {
        let keys = template.keys
        return VStack(alignment: .leading, spacing: Spacing.row) {
            Text(tr("Test values stay on this Mac. The site wizard checks the configuration on the server."))
                .font(.detailText).foregroundStyle(Palette.muted)
            ForEach(NginxTemplate.systemKeys.filter(keys.contains), id: \.self) { key in
                Field(label: "{{" + key + "}}") {
                    TextField("", text: Binding(get: { samples[key] ?? "" }, set: { samples[key] = $0 })).formField()
                }
            }
            ForEach(template.parameters) { field in
                TemplateValueField(parameter: field, value: Binding(
                    get: { values[field.key] ?? field.defaultValue }, set: { values[field.key] = $0 }))
            }
            PanelTabs(selection: $showSource, titles: (tr("Result"), tr("Template")), label: tr("Preview"))
            if showSource {
                ConfigurationPreview(text: template.source)
            } else {
                switch Result(catching: { try template.example(system: samples, values: values) }) {
                case .success(let output): ConfigurationPreview(text: output)
                case .failure(let error): FieldError(message: error.localizedDescription)
                }
            }
        }
    }

    private func save() {
        saving = true
        Task {
            defer { saving = false }
            do {
                try await store.save(template, replacing: original)
                dismiss()
            } catch { issue = error.localizedDescription }
        }
    }
}

struct ConfigurationPreview: View {
    let text: String

    var body: some View {
        ScrollView(.horizontal) {
            Text(verbatim: text).font(.codeText).textSelection(.enabled).fixedSize().padding(Spacing.row)
        }.panel(Palette.field)
    }
}
