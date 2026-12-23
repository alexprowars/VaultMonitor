import SwiftUI

struct TransferBar: View {
    let queue: TransferQueue
    @State private var show = false
    var body: some View {
        HStack(spacing: Spacing.control) {
            Button { show.toggle() } label: {
                Label(tr("Transfers") + " · \(queue.pending)", systemImage: "list.bullet")
            }.buttonStyle(ActionStyle())
                .popover(isPresented: $show, arrowEdge: .top) {
                    VStack(spacing: Spacing.control) {
                        HStack {
                            Text(tr("Transfer queue")).font(.groupHeading)
                            Spacer()
                            Button(tr("Clear completed")) { queue.clear() }.buttonStyle(ActionStyle())
                                .disabled(!queue.jobs.contains(where: \.finished))
                        }
                        ScrollView {
                            LazyVStack(spacing: 7) {
                                ForEach(queue.jobs) { job in
                                    VStack(alignment: .leading, spacing: 5) {
                                        transfer(job)
                                        Text(job.request.destination).lineLimit(1).truncationMode(.middle).foregroundStyle(Palette.muted)
                                        if let error = job.error { Text(error).foregroundStyle(Palette.red).textSelection(.enabled) }
                                    }.padding(9).panel()
                                }
                            }
                        }
                    }.frame(width: 520, height: 300).padding(Spacing.panel).modifier(AppTheme())
                }
            if let job = queue.active ?? queue.jobs.first(where: { !$0.finished }) ?? queue.jobs.last { transfer(job) }
            if queue.jobs.contains(where: { $0.status == .failed }) {
                IconButton("exclamationmark.triangle", tr("Failed")) { show = true }.foregroundStyle(Palette.amber)
            }
            if queue.pending == 0 { IconButton("xmark", tr("Clear completed")) { queue.clear() } }
        }.padding(.horizontal, 9).padding(.vertical, Spacing.small).panel()
    }

    private func transfer(_ job: TransferJob) -> some View {
        HStack(spacing: 7) {
            Image(systemName: job.request.fromServer == job.request.toServer ? "doc.on.doc" :
                    job.request.toServer ? "arrow.up.circle" : "arrow.down.circle").foregroundStyle(Palette.accent)
            Text(job.request.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            if let total = job.total, total > 0 {
                ProgressView(value: Double(job.completed), total: Double(total)).frame(width: 80)
                Text(Format.bytes(Double(job.completed)) + " / " + Format.bytes(Double(total))).monospacedDigit().font(.detailText)
            }
            switch job.status {
            case .queued: Text(tr("Queued")).foregroundStyle(Palette.muted)
            case .paused: Text(tr("Paused")).foregroundStyle(Palette.amber)
            case .failed: Text(tr("Failed")).foregroundStyle(Palette.red)
            case .cancelled: Text(tr("Cancelled")).foregroundStyle(Palette.muted)
            case .copying:
                if job.total == nil { ProgressView().controlSize(.small) }
                else if let rate = job.bytesPerSecond {
                    Text(Format.rate(rate)).monospacedDigit().font(.detailText).foregroundStyle(Palette.muted)
                }
            case .finished: Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.green)
            }
            if !job.finished {
                IconButton(job.status == .paused ? "play.fill" : "pause.fill",
                           job.status == .paused ? tr("Resume") : tr("Pause")) { queue.toggle(job) }
                IconButton("xmark", tr("Cancel")) { queue.cancel(job) }
            }
        }
        .lineLimit(1)
    }
}
