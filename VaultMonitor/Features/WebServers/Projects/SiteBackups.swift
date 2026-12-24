import SwiftUI

struct SiteArchivePlan: Decodable, Sendable {
    let root, rootIssue, database: String?
    let configs: [String]
    let stamp: String
    let archives: DumpList

    var fileRestriction: String? {
        guard root == nil else { return nil }
        switch rootIssue {
        case "noRoot": return tr("No unique absolute document root found.")
        case "protected": return tr("This folder is protected and cannot be archived.")
        case "linkedRoot": return tr("The project path contains a symbolic link.")
        case "missingRoot": return tr("The project folder or its public directory is missing.")
        case "access": return tr("The SSH account cannot read this folder.")
        default: return tr("Could not verify this resource.")
        }
    }

    func components(files: Bool, sql: Bool, config: Bool) -> [String] {
        var result: [String] = []
        if files && root != nil { result.append("files") }
        if sql && database != nil { result.append("database") }
        if config { result.append("config") }
        return result
    }
}

struct SiteBackups: View {
    let connection: SSHSession
    let site: NginxSite
    let report: SiteReport
    @Environment(Workspace.self) private var model
    @State private var plans = Feed<SiteArchivePlan>()
    @State private var files = true
    @State private var database = true
    @State private var config = true

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.control) {
            Label(tr("Site archive"), systemImage: "archivebox").font(.groupHeading)
            if let error = plans.error { Notice(text: error) }
            if let plan = plans.value {
                let parts = plan.components(files: files, sql: database, config: config)
                option(tr("Files"), plan.root, $files, unavailable: plan.fileRestriction)
                option(tr("Database"), plan.database, $database, unavailable: report.metadataError == true
                       ? tr("Cannot read the site metadata. Check the JSON file and SSH account permissions.")
                       : tr("No database linked."))
                option(tr("Configuration"), plan.configs.joined(separator: "\n"), $config)
                Text(tr("Private server archive. Files may contain secrets. External links and special files are skipped."))
                    .font(.detailText).foregroundStyle(Palette.amber).fixedSize(horizontal: false, vertical: true)
                Button(tr("Create archive")) {
                    model.propose { try change(plan, parts) }
                }.buttonStyle(ActionStyle(primary: true))
                    .disabled(parts.isEmpty || plans.loading || plans.error != nil || connection.profile.readOnly)
                if !plan.archives.files.isEmpty {
                    HStack {
                        Text(tr("Recent archives")).font(.itemLabel)
                        Spacer()
                        Button(tr("Open in Files")) {
                            model.files.remote.add(plan.archives.path)
                            model.page = .files
                        }.buttonStyle(ActionStyle())
                    }
                    ForEach(plan.archives.files.prefix(5)) { file in
                        HStack {
                            Text(verbatim: file.name).font(.codeDetail).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(Format.bytes(Double(file.size))).foregroundStyle(Palette.muted)
                            IconButton("arrow.down.to.line", tr("Download to Mac")) {
                                download(file, folder: plan.archives.path)
                            }
                        }
                    }
                }
            } else if plans.loading { ProgressView() }
        }
        .task(id: "\(site.id)-\(report.revision)-\(report.database?.revision ?? "")-\(model.refreshID)") {
            let request = WebRequest(action: "backupPlan", path: site.path, revision: report.revision)
            plans.reset()
            await plans.poll { try await request.read(SiteArchivePlan.self, on: connection) }
        }
    }

    private func option(_ title: String, _ detail: String?, _ selected: Binding<Bool>,
                        unavailable: String? = nil) -> some View {
        Toggle(isOn: detail == nil ? .constant(false) : selected) {
            VStack(alignment: .leading, spacing: Spacing.tight) {
                Text(title).font(.itemLabel)
                Text(detail ?? unavailable ?? tr("Unavailable"))
                    .font(detail == nil ? .detailText : .codeDetail).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }.toggleStyle(.checkbox).disabled(detail == nil)
    }

    private func change(_ plan: SiteArchivePlan, _ parts: [String]) throws -> RemoteChange {
        let request = WebRequest(action: "backup", path: site.path, revision: report.revision,
                                 parts: parts, backupStamp: plan.stamp)
        let details: [String?] = [parts.contains("files") ? plan.root : nil, parts.contains("database") ? plan.database : nil,
                       parts.contains("config") ? plan.configs.joined(separator: "\n") : nil, plan.archives.path]
        return try RemoteChange(title: tr("Create archive"), detail: details.compactMap { $0 }.joined(separator: "\n"),
                                command: RemoteTool.python(.web), input: JSONEncoder().encode(request),
                                resultMessage: { text in
            struct Result: Decodable { let name: String; let skipped: Int }
            guard let result = try? JSONDecoder().decode(Result.self, from: Data(text.utf8)) else { return tr("Refresh") }
            return tr("Site archive") + " · " + result.name + "\n" + tr("Skipped") + " · " + String(result.skipped)
        }, timeout: 7200).requiring(plans) { $0.stamp == plan.stamp }
    }

    private func download(_ file: DumpFile, folder: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.name
        panel.begin { response in
            guard response == .OK, let url = panel.url, model.session === connection, !model.access.locked else { return }
            do {
                try FilePath.validate(file.name)
                guard !FileManager.default.fileExists(atPath: url.path) else { throw Failure(tr("Choose a new file name.")) }
                let transfer = TransferRequest(source: FilePath.join(folder, file.name), destination: url.path,
                                               fromServer: true, toServer: false, expectedFileSize: file.size)
                model.files.transfers.enqueue(transfer, session: connection)
                model.files.local.add(url.deletingLastPathComponent().path)
                model.page = .files
            } catch { model.error = error.localizedDescription }
        }
    }
}
