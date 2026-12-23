import SwiftUI

/// Leave unrelated tabs usable. A failed inventory read falls back to the
/// feature's normal diagnostics instead of suggesting a reinstall.
struct RequiresSoftware<Content: View>: View {
    @Environment(Workspace.self) private var model
    private let components: [ServerComponent]
    @State private var useClient = false
    private let content: () -> Content

    init(_ components: ServerComponent..., @ViewBuilder content: @escaping () -> Content) {
        self.components = components
        self.content = content
    }

    var body: some View {
        if !useClient, let inventory = model.sections.inventory,
           let plan = components.lazy.compactMap({ inventory.plan(for: $0) }).first {
            SoftwareOffer(plan: plan, useExisting: inventory.hasClient(for: plan.component) ? { useClient = true } : nil)
                .id(plan.component)
        } else if model.sections.checkingSoftware {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            content()
        }
    }
}

struct SoftwareOffer: View {
    let plan: InstallationPlan
    var useExisting: (() -> Void)? = nil
    @Environment(Workspace.self) private var model

    private var symbol: String {
        switch plan.component {
        case .fail2ban, .ufw: "shield.lefthalf.filled"
        case .kvm: "desktopcomputer"
        case .docker, .compose: "cube"
        case .mysql, .postgres, .redis: "cylinder"
        case .samba, .sambaTools: "folder.badge.person.crop"
        case .certbot, .nginxPlugin: "lock.shield"
        case .php, .nginx, .fastCGI: "globe"
        case .cron: "calendar.badge.clock"
        case .network, .iperf: "network"
        default: "shippingbox"
        }
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            details
            ScrollView { details.frame(maxWidth: .infinity) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
    }

    private var details: some View {
        VStack(spacing: Spacing.panel) {
            Glyph(name: symbol, size: 50)
            Text(plan.component == .kvm ? tr("Prepare the server for virtual machines") :
                    tr("\(plan.component.rawValue) is not installed")).font(.sectionTitle)
            Text([model.session?.server.name, plan.system].compactMap { $0 }.joined(separator: " · "))
                .foregroundStyle(Palette.muted)
            Text(plan.component == .kvm ?
                 tr("The CPU supports virtualization. Install the missing KVM and libvirt components from APT. Access to the system libvirt socket is required after installation.") :
                 tr("Install the required packages from the server’s APT repositories."))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Text(plan.packages.joined(separator: "  ")).font(.codeText).textSelection(.enabled)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .padding(Spacing.control).panel(Palette.field, radius: 8)
            HStack(spacing: Spacing.control) {
                Button(tr("Refresh")) { model.refreshID = UUID() }.buttonStyle(ActionStyle())
                    .disabled(model.sections.software.loading)
                InstallSoftwareButton(plan: plan, label: plan.component == .kvm ? tr("Install KVM") : nil)
            }
            if let useExisting {
                Button(plan.component == .iperf ? tr("Existing server") : tr("Use existing client"), action: useExisting)
                    .buttonStyle(.link)
            }
        }.frame(maxWidth: 450).padding(Spacing.sheet)
    }
}

struct InstallSoftwareButton: View {
    let plan: InstallationPlan
    var label: String? = nil
    var subject: String? = nil
    var beforeInstall: (() -> Void)? = nil
    var presenter: UUID? = nil
    @Environment(Workspace.self) private var model
    @State private var confirming = false
    @State private var sessionID: UUID?
    @Environment(\.commandPlacement) private var placement

    private func confirm() {
        sessionID = model.session?.id
        confirming = true
    }

    var body: some View {
        Group {
            if placement == .row {
                IconButton("arrow.down.circle", plan.title, subject: subject, action: confirm)
            } else {
                Button(action: confirm) {
                    Label(label ?? tr("Install"), systemImage: "arrow.down.circle")
                }.buttonStyle(ActionStyle(primary: true))
            }
        }
            .disabled(model.changing || model.packageJob != nil || model.sections.software.loading)
            .alert(plan.title + "?", isPresented: $confirming) {
                Button(tr("Cancel"), role: .cancel) {}
                Button(tr("Install")) {
                    guard let sessionID, sessionID == model.session?.id, !model.access.locked,
                          !model.changing, model.packageJob == nil, !model.sections.software.loading,
                          model.sections.inventory?.plan(for: plan.component)?.packages == plan.packages else { return }
                    do {
                        var job = try plan.job()
                        job.presenter = presenter
                        beforeInstall?()
                        model.packageJob = job
                    }
                    catch { model.error = error.localizedDescription }
                }
            } message: {
                if let server = model.session?.server {
                    Text(server.name + " · " + server.address + "\n" + plan.packages.joined(separator: " ") + "\n\n" +
                         tr("APT will update its index and install these packages. Services may start automatically. Enter the sudo password in the terminal if prompted."))
                }
            }
    }
}
