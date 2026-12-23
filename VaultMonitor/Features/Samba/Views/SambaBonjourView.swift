import SwiftUI
import Network

struct SambaBonjourView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var results = [Bonjour.Endpoint]()
    @State private var issue: String?
    @State private var waiting = true

    static func shares(_ record: NWTXTRecord) -> [String] {
        record.compactMap { key, entry -> String? in
            guard key.hasPrefix("dk"), let bytes = entry.data,
                  let text = String(data: bytes, encoding: .utf8) else { return nil }
            let fields = text.split(separator: ",")
            guard let volume = fields.first(where: { $0.hasPrefix("adVN=") }) else { return nil }
            return String(volume.dropFirst(5))
        }.sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            Label(tr("Time Machine on this network"), systemImage: "bonjour").font(.dialogTitle)
            Text(tr("Bonjour announcements visible to this Mac. Compare the server and share names before connecting."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            if let issue {
                Notice(text: issue)
            } else if results.isEmpty {
                HStack {
                    if waiting { ProgressView().controlSize(.small) }
                    Text(waiting ? tr("Searching…") : tr("No backup destinations found. Check Local Network access and mDNS."))
                }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
            } else {
                RecordList(rows: results, error: nil, loading: false, header: { Text(tr("Name")) }) { endpoint in
                    HStack {
                        Glyph(name: "clock.arrow.circlepath", color: Palette.purple, size: 31)
                        VStack(alignment: .leading, spacing: Spacing.tight) {
                            Text(endpoint.name).font(.rowTitle)
                            Text(Self.shares(endpoint.txtRecord).joined(separator: " · ")).font(.detailText).foregroundStyle(Palette.muted)
                        }.textSelection(.enabled)
                        Spacer()
                    }.recordInsets(.detail)
                }
            }
            HStack { Spacer(); Button(tr("Close")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction) }
        }.frame(height: 320).sheetBody(width: 520)
            .task {
                let browser = NetworkBrowser(for: .bonjour("_adisk._tcp", domain: "local.", includeTxtRecord: true))
                browser.onStateUpdate { _, state in
                    switch state {
                    case .waiting(let error), .failed(let error): issue = error.localizedDescription
                    case .ready: issue = nil
                    default: break
                    }
                }
                do {
                    try await browser.run { entries in
                        results = entries.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                    }
                } catch { if !Task.isCancelled { issue = error.localizedDescription } }
            }
            .task {
                try? await Task.sleep(for: .seconds(5))
                waiting = false
            }
    }
}
