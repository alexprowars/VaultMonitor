import AppKit

struct PaletteEntry: Identifiable {
    let title, scope, icon: String
    let keywords: String
    let action: Action
    var id: String { scope + "/" + title + "/" + icon }
    enum Action {
        case page(Page), firewall, ssl, utility(ServerUtility), settings, newTab, connect(Server, Bool)
        case logs(LogSource), service(ServiceRow, Debian.ServiceAction), update(ContainerRow), share(SambaShare)
    }

    init(_ title: String, _ scope: String, _ icon: String, _ keywords: String, _ action: Action) {
        self.title = title; self.scope = scope; self.icon = icon; self.keywords = keywords; self.action = action
    }

    func matches(_ text: String) -> Bool {
        let terms = text.split(whereSeparator: \.isWhitespace)
        let search = title + " " + scope + " " + keywords
        return terms.allSatisfy { search.localizedCaseInsensitiveContains($0) }
    }

    static func resources(_ units: [ServiceRow], _ containers: [ContainerRow], _ shares: [SambaShare]) -> [Self] {
        var items: [Self] = []
        for unit in units {
            items.append(Self(tr("Logs") + " · " + unit.name, "systemd", "doc.text", "logs логи журнал", .logs(.journal(unit.id))))
            for operation in Debian.ServiceAction.allCases where unit.supports(operation) {
                let key = switch operation {
                case .start: "start запустить включить"
                case .restart: "restart перезапустить перезапуск"
                case .stop: "stop остановить выключить"
                }
                items.append(Self(operation.label + " · " + unit.name, "systemd", operation.symbol, key, .service(unit, operation)))
            }
        }
        for item in containers {
            items.append(Self(tr("Update container") + " · " + item.name, "Docker", "arrow.down.circle",
                              "update container обновить контейнер " + item.image, .update(item)))
            items.append(Self(tr("Logs") + " · " + item.name, "Docker", "doc.text", "logs логи журнал контейнер",
                              .logs(.container(id: item.id, name: item.name))))
        }
        for share in shares where share.enabled && share.directory {
            items.append(Self(tr("Open in Finder") + " · " + share.name, Page.samba.title, "folder",
                              "SMB open открыть " + share.path, .share(share)))
        }
        return items
    }

    @MainActor func run(_ model: Workspace) {
        switch action {
        case .page(let page): model.page = page
        case .firewall:
            model.sections.network.section = .firewall
            model.page = .network
        case .ssl:
            model.sections.web.section = .ssl
            model.page = .web
        case .settings: model.showSettings = true
        case .connect(let server, let encrypted): model.request(server, encrypted: encrypted)
        case .newTab: model.newTab()
        case .utility(let item):
            if item == .hardware { model.page = .hardware } else { model.utility = item }
        case .logs(let source): model.openLogs(source)
        case .service(let service, let op):
            model.propose {
                try RemoteChange(title: op.label + " " + service.id + "?", detail: tr("Changing the service state may interrupt related applications."),
                                 command: op.command(for: service.id), destructive: op != .start)
            }
        case .update(let item):
            guard let connection = model.session else { return }
            model.runRead(on: connection) {
                let deployment = try await ContainerDeployment(item, raw: connection.inspect(ContainerDeployment.inspect(item.id)))
                try Task.checkCancellation()
                model.propose { try deployment.change() }
            }
        case .share(let item):
            guard let server = model.session?.server else { return }
            let host = UserDefaults.standard.string(forKey: SMBAddress.hostKey(server)) ?? ""
            guard let url = SMBAddress.url(host: host.isEmpty ? server.host : host, share: item.name),
                  NSWorkspace.shared.open(url) else { model.error = tr("Finder could not open this address."); return }
        }
    }
}
