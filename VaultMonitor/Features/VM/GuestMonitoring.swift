import ImageIO
import SwiftUI

struct GuestDetails: Decodable, Sendable {
    let addresses: [String]
    let os: String?
    let uptime: Double?
}

struct GuestMonitoring: View {
    let connection: SSHSession
    let guest: VMGuest
    let points: [VMPoint]
    var openAgent: () -> Void = {}

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.row) {
                GuestSummary(connection: connection, guest: guest, openAgent: openAgent)
                    .id(guest.stamp + guest.state + String(guest.boot))
                MonitoringView(connection: connection, series: guest.id, live: points.map(\.sample))
            }
        }
    }
}

private struct GuestSummary: View {
    let connection: SSHSession
    let guest: VMGuest
    let openAgent: () -> Void
    @Environment(Workspace.self) private var model
    @State private var details = Feed<GuestDetails>()
    @State private var preview = false
    @State private var screen = Feed<CGImage>()

    var body: some View {
        HStack(spacing: Spacing.panel) {
            VStack(alignment: .leading, spacing: Spacing.compact) {
                HStack(spacing: Spacing.control) {
                    Glyph(name: "desktopcomputer")
                    VStack(alignment: .leading, spacing: Spacing.tight) {
                        Text(details.value?.os ?? guest.name).font(.groupHeading).lineLimit(1)
                            .help(details.value?.os ?? guest.name).textSelection(.enabled)
                        Text(guest.allocation).foregroundStyle(Palette.muted)
                    }
                }
                Button(action: openAgent) {
                    HStack(spacing: Spacing.small) {
                        Text(tr("Guest Agent")).foregroundStyle(Palette.accent)
                        StateLabel(guest.agentDisplayStatus)
                        Image(systemName: "chevron.right").foregroundStyle(Palette.muted)
                    }.font(.detailLabel)
                }.buttonStyle(.plain)
                if let error = details.error {
                    Text(error).font(.detailText).foregroundStyle(Palette.amber).lineLimit(2)
                } else if details.value != nil && details.value?.os == nil {
                    Text(tr("OS detection requires QEMU Guest Agent inside the VM."))
                        .font(.detailText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Grid(alignment: .leading, horizontalSpacing: Spacing.row, verticalSpacing: Spacing.small) {
                info("IP", details.value?.addresses.joined(separator: " · ").nonEmptyValue ?? "—")
                info(tr("QEMU uptime"), details.value?.uptime.map { Format.uptime($0) } ?? "—")
                info(tr("Autostart"), guest.auto ? tr("Enabled") : tr("Disabled"))
            }.font(.panelText).frame(maxWidth: .infinity, alignment: .leading)
            if guest.active && guest.display != nil {
                if preview && !model.access.locked {
                    VStack(spacing: 4) {
                        Group {
                            if let image = screen.value, screen.error == nil {
                                Image(decorative: image, scale: 1).resizable().scaledToFit()
                            } else if let message = screen.error {
                                Text(message).font(.detailText).foregroundStyle(Palette.amber)
                                    .lineLimit(4).padding(5)
                            } else { ProgressView().controlSize(.small) }
                        }.frame(width: 156, height: 88).background(Color.black, in: RoundedRectangle(cornerRadius: 6))
                        Button(tr("Hide preview")) { preview = false; screen.reset() }
                            .buttonStyle(.plain).foregroundStyle(Palette.accent).font(.detailLabel)
                    }
                    .task {
                        await screen.poll(every: 20) {
                            guard model.session === connection, !model.access.locked else { throw CancellationError() }
                            let data = try await VMRequest(.screen, guest).send(connection, as: Data.self)
                            return try GuestPreview.decode(data)
                        }
                    }
                } else {
                    Button { preview = true } label: {
                        Label(tr("Show preview"), systemImage: "display")
                    }.buttonStyle(ActionStyle()).disabled(model.access.locked)
                }
            }
        }
        .padding(Spacing.row).panel()
        .task(id: model.refreshID) {
            guard guest.active else { return }
            await details.poll(every: 30) {
                guard model.session === connection, !model.access.locked else { throw CancellationError() }
                return try await VMRequest(.guestInfo, guest).send(connection, as: GuestDetails.self)
            }
        }
        .onDisappear { preview = false; screen.reset() }
    }

    private func info(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(Palette.muted)
            Text(value).lineLimit(2).textSelection(.enabled).help(value)
        }
    }
}

enum GuestPreview {
    static func decode(_ data: Data) throws -> CGImage {
        guard data.count <= 6 * 1024 * 1024, data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...8192).contains(width), (1...8192).contains(height), width * height <= 16_777_216,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 400
              ] as CFDictionary) else { throw Failure(tr("Invalid VM preview.")) }
        return image
    }
}

private extension String {
    var nonEmptyValue: String? { isEmpty ? nil : self }
}
