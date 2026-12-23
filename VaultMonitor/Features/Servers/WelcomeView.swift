import SwiftUI
import SwiftData

struct WelcomeView: View {
    @Environment(Workspace.self) private var model
    @Query(sort: \SavedServer.name) private var servers: [SavedServer]
    @Query private var keys: [SSHKey]

    @Bindable var vm: ServersViewModel

    var body: some View {
        VStack(spacing: 0) {
            if servers.isEmpty {
                firstServer
            } else {
                serverPicker
            }
        }
        .frame(maxWidth: servers.isEmpty ? 450 : 590, maxHeight: 590)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var firstServer: some View {
        VStack(spacing: 0) {
            ServerBadge(connected: false, size: 72)
            Text(tr("Add Your First Server"))
                .font(.system(size: 24, weight: .bold)).tracking(-0.45).padding(.top, 21)
            Text(tr("Enter an alias or address as you would in Terminal. SSH on this Mac will choose the key."))
                .font(.system(size: 14)).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
                .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 405).padding(.top, 9)
            CreateButton(tr("Add Server")) { model.editor = Server() }.padding(.top, Spacing.sheet)
        }
    }

    private var serverPicker: some View {
        let matches = servers.filter { $0.value.matches(vm.welcomeQuery) }
        let height = LayoutMetrics.tableHeaderHeight + CGFloat(min(servers.count, 8)) * LayoutMetrics.detailRowHeight
        return VStack(alignment: .leading, spacing: Spacing.panel) {
            HStack(spacing: Spacing.panel) {
                Glyph(name: "server.rack", size: 48)
                VStack(alignment: .leading, spacing: Spacing.tight) {
                    Text(tr("Connect to a Server")).font(.system(size: 22, weight: .bold)).tracking(-0.4)
                    Text(tr("Choose a saved profile to connect over SSH.")).foregroundStyle(Palette.muted)
                }
                Spacer()
                Button(tr("All Servers")) { model.page = .servers }.buttonStyle(ActionStyle())
            }
            if servers.count > 4 || !vm.welcomeQuery.isEmpty {
                SearchBox(query: $vm.welcomeQuery, hint: tr("Search by name or address"))
            }
            ServerList(profiles: matches, keys: keys).frame(maxHeight: height)
        }
    }
}

struct ServerBadge: View {
    let connected: Bool
    var size: CGFloat = 62

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26)
                .fill(LinearGradient(colors: [Palette.track.opacity(0.84), Palette.track.opacity(0.52)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            VStack(spacing: size * 0.055) {
                ForEach(0..<2, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: size * 0.035).fill(Palette.symbol)
                        .frame(width: size * 0.46, height: size * 0.15)
                        .overlay(alignment: .trailing) {
                            HStack(spacing: size * 0.035) {
                                ForEach(0..<2, id: \.self) { _ in
                                    Circle().fill(Palette.canvas).frame(width: size * 0.035)
                                }
                            }.padding(.trailing, size * 0.05)
                        }
                }
            }
        }.frame(width: size, height: size)
            .overlay(alignment: .bottomTrailing) {
                if connected {
                    Circle().fill(Palette.green).frame(width: size * 0.21)
                        .overlay(Circle().strokeBorder(Palette.canvas, lineWidth: 1.5)).padding(size * 0.07)
                } else {
                    Image(systemName: "plus.circle.fill").symbolRenderingMode(.palette)
                        .foregroundStyle(Palette.onAccent, Palette.accent).font(.system(size: size * 0.32))
                        .background(Circle().fill(.white)).padding(1)
                }
            }.accessibilityHidden(true)
    }
}
