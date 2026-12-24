import SwiftUI

struct DatabaseFailureView: View {
    let monitor: any DatabaseMonitor
    let connection: SSHSession
    let message: String
    @Environment(Workspace.self) private var model

    var body: some View {
        if let result = monitor.databaseStatus(for: model.refreshID) {
            DatabaseStatusPanel(client: monitor.engine.client, diagnosis: result, message: message,
                                readOnly: connection.profile.readOnly) {
                model.refreshID = UUID()
            } start: { target in
                model.propose { try monitor.startDatabase(target, revision: model.refreshID) }
            }.disabled(model.changing)
        } else {
            ProgressView(tr("Checking \(monitor.engine.title)…")).controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity).panel()
        }
    }
}

struct DatabaseStatusPanel: View {
    let client: String
    let diagnosis: DatabaseDiagnosis
    let message: String
    let readOnly: Bool
    let refresh: () -> Void
    let start: (DatabaseDiagnosis.Target) -> Void
    @State private var expanded = false

    var body: some View {
        ViewThatFits(in: .vertical) {
            details
            ScrollView { details.frame(maxWidth: .infinity) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
    }

    private var details: some View {
        VStack(spacing: Spacing.panel) {
            Glyph(name: "cylinder", size: 50)
            StateLabel(diagnosis.status).font(.sectionTitle)
            Text(diagnosis.detail).font(.fieldText).foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if readOnly && diagnosis.target != nil {
                Text(tr("This connection is read only.")).font(.detailText).foregroundStyle(Palette.muted)
            }
            HStack(spacing: Spacing.control) {
                Button(action: refresh) {
                    Label(tr("Check again"), systemImage: "arrow.clockwise")
                }.buttonStyle(ActionStyle())
                if let target = diagnosis.target, !readOnly {
                    let action = Debian.ServiceAction.start
                    Button { start(target) } label: {
                        Label(action.label, systemImage: action.symbol)
                    }.buttonStyle(ActionStyle(primary: true))
                }
            }
            FormSection(title: tr("Details"), symbol: "terminal", summary: client, expanded: $expanded) {
                Text(message).font(.codeDetail).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: LayoutMetrics.promptWidth).padding(Spacing.sheet)
    }
}
