import SwiftUI

struct ServerProblem {
    enum Level: Int, CaseIterable {
        case failure, warning, unknown
        var title: String {
            switch self {
            case .failure: tr("Failures")
            case .warning: tr("Warnings")
            case .unknown: tr("Unavailable checks")
            }
        }
        var color: Color {
            switch self {
            case .failure: Palette.red
            case .warning: Palette.amber
            case .unknown: Palette.muted
            }
        }
    }

    let level: Level
    let title, detail: String
    let page: Page
    let prepare: @MainActor (Workspace) -> Void

    init(_ level: Level, _ title: String, _ detail: String, _ page: Page,
         prepare: @escaping @MainActor (Workspace) -> Void = { _ in }) {
        self.level = level
        self.title = title
        self.detail = detail
        self.page = page
        self.prepare = prepare
    }

    static func resources(_ samples: [Reading]) -> [Self] {
        guard let last = samples.last else { return [] }
        var rows: [Self] = []
        if last.diskPercent >= 90 {
            rows.append(Self(last.diskPercent >= 97 ? .failure : .warning, tr("Root filesystem"),
                             Format.percent(last.diskPercent), .storage))
        }
        if let temperature = last.temperature, temperature >= 85 {
            rows.append(Self(.warning, tr("Temperature"), Format.number(temperature) + " °C", .hardware))
        }
        let recent = samples.suffix(3)
        if recent.count == 3 && recent.allSatisfy({ last.date.timeIntervalSince($0.date) < 150 }) {
            if recent.allSatisfy({ ($0.cpu ?? 0) >= 95 }) {
                rows.append(Self(.warning, "CPU", Format.percent(last.cpu ?? 0), .processes))
            }
            if recent.allSatisfy({ $0.memoryPercent >= 95 }) {
                rows.append(Self(.warning, tr("Memory"), Format.percent(last.memoryPercent), .processes))
            }
        }
        return rows
    }

    static func container(_ item: ContainerRow) -> Self? {
        let exited = item.state == "exited" && item.status.firstMatch(of: /^Exited \([1-9]\d*\)/) != nil
        guard exited || item.health == "unhealthy" || ["dead", "restarting"].contains(item.state) else { return nil }
        return Self(exited ? .warning : .failure, item.name, item.statusTitle, .docker) { model in
            model.sections.docker.section = .containers
            model.sections.docker.runningOnly = false
            model.sections.docker.query = item.name
        }
    }

    static func site(_ row: SiteRow) -> Self? {
        guard row.attention || (row.site.enabled && row.info?.tls == true && row.info?.days == nil) else { return nil }
        var reason = [row.status]
        if let days = row.info?.days, days <= 30 {
            reason.append(StatusPresentation.certificate(days: days).text)
        } else if row.info?.tls == true && row.info?.days == nil {
            reason.append("TLS · " + tr("Unknown"))
        }
        if row.info?.pool?.live == false { reason.append("PHP-FPM · " + tr("Stopped")) }
        let level: Level = row.failed || (row.info?.days ?? 1) <= 0 ? .failure : row.info == nil ? .unknown : .warning
        return Self(level, row.name, reason.joined(separator: " · "), .web) { $0.sections.web.open(row.site) }
    }

    static func machines(_ inventory: VMInventory, now: Date = .now) -> [Self] {
        var rows = inventory.machines.filter { $0.state == "crashed" }.map { guest in
            Self(.failure, guest.name, tr("Crashed"), .vm) { $0.sections.vm.navigate(to: .monitoring, guestID: guest.id) }
        }
        for job in inventory.jobs {
            let recent = inventory.backups.contains {
                $0.guestID == job.id && $0.mount == job.mount && $0.date >= now.timeIntervalSince1970 - 36 * 3600
            }
            if !recent {
                rows.append(Self(.warning, job.name, tr("No daily backup found in the last 36 hours."), .vm) {
                    $0.sections.vm.navigate(to: .backups)
                })
            }
        }
        return rows
    }
}

struct ProblemCenter: View {
    let connection: SSHSession
    @Environment(Workspace.self) private var model
    @State private var services = ServicesViewModel(summary: true)
    @State private var docker = DockerViewModel()
    @State private var sites = SitesViewModel()
    @State private var guests = Feed<VMInventory>()
    @State private var agent = Feed<AgentStatus>()
    @State private var filter = ""
    private var software: ServerSoftware? { model.sections.inventory }
    private var hasDocker: Bool { software?.missing(.docker) == false }
    private var python: Bool { software?.missing(.python) == false }
    private var hasSites: Bool { python && software?.missing(.nginx) == false }
    private var hasGuests: Bool { software?.hasVMRuntime == true }
    private var pending: Bool {
        func waiting<T>(_ feed: Feed<T>) -> Bool { feed.error == nil && feed.value == nil }
        return model.sections.checkingSoftware || waiting(model.history) || waiting(services.records) ||
            (python && waiting(agent)) || (hasSites && waiting(sites.dashboard)) ||
            (hasGuests && waiting(guests)) || (hasDocker && waiting(docker.containers))
    }

    private var problems: [ServerProblem] {
        var results = [ServerProblem]()
        func check<T>(_ feed: Feed<T>, _ title: String, _ page: Page) -> T? {
            if let error = feed.error {
                results.append(ServerProblem(.unknown, title, error, page))
                return nil
            }
            return feed.value
        }
        _ = check(model.sections.software, tr("Software"), .packages)
        if let history = check(model.history, tr("Overview"), .dashboard) {
            results += ServerProblem.resources(history)
        }
        if let rows = check(services.records, "systemd", .services) {
            for unit in rows where unit.failed {
                results.append(ServerProblem(.failure, unit.id, tr("Failed"), .services) {
                    $0.sections.services.section = 0
                    $0.sections.services.query = unit.name
                })
            }
        }
        if hasDocker, let rows = check(docker.containers, "Docker", .docker) {
            results += rows.compactMap(ServerProblem.container)
        }
        if hasSites, let data = check(sites.dashboard, "Nginx", .web) {
            results += data.rows.compactMap(ServerProblem.site)
        }
        if hasGuests, let data = check(guests, "libvirt", .vm) {
            results += ServerProblem.machines(data)
        }
        if python, let status = check(agent, "VaultMonitor Agent", .dashboard), status.installed, !status.healthy {
            results.append(ServerProblem(.warning, "VaultMonitor Agent", status.displayStatus.text, .dashboard) {
                $0.settings.query = ""
                $0.settings.section = .monitoring
                $0.showSettings = true
            })
        }
        return results
    }

    var body: some View {
        let all = problems
        let rows = all.filter { filter.isEmpty || [$0.title, $0.detail, $0.page.title].joined(separator: " ").localizedCaseInsensitiveContains(filter) }
        VStack(alignment: .leading, spacing: Spacing.row) {
            HStack {
                ForEach(ServerProblem.Level.allCases, id: \.rawValue) { level in
                    let count = all.filter { $0.level == level }.count
                    Text(level.title + "  " + String(count)).font(.itemLabel).foregroundStyle(count > 0 ? level.color : Palette.muted)
                }
                Spacer()
                if pending { ProgressView().controlSize(.small) }
                IconButton("arrow.clockwise", tr("Refresh")) { model.refreshID = UUID() }.barControl()
            }
            HStack {
                Text([tr("Overview"), "systemd", python ? "Agent" : nil, hasDocker ? "Docker" : nil,
                      hasSites ? (sites.checks ? "Nginx + HTTP" : "Nginx") : nil, hasGuests ? "libvirt" : nil]
                    .compactMap { $0 }.joined(separator: " · ")).font(.detailText).foregroundStyle(Palette.muted)
                Spacer()
                SearchBox(query: $filter, hint: tr("Search")).frame(maxWidth: 200)
            }
            if rows.isEmpty {
                PanelMessage(message: pending ? tr("Checking…") : all.isEmpty ? tr("No problems found in the available checks.") : tr("No results"))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Spacing.control) {
                        ForEach(ServerProblem.Level.allCases, id: \.rawValue) { level in
                            let items = rows.filter { $0.level == level }
                            if !items.isEmpty {
                                Text(level.title).font(.groupHeading).foregroundStyle(level.color)
                                ForEach(Array(items.enumerated()), id: \.offset) { _, problem in
                                    Button {
                                        model.page = problem.page
                                        problem.prepare(model)
                                    } label: {
                                        HStack(spacing: Spacing.control) {
                                            Glyph(name: problem.page.symbol, color: level.color)
                                            VStack(alignment: .leading, spacing: Spacing.tight) {
                                                Text(problem.title).font(.rowTitle)
                                                Text(problem.detail).font(.detailText).foregroundStyle(Palette.muted)
                                                    .lineLimit(3).help(problem.detail)
                                            }
                                            Spacer()
                                            Text(problem.page.title).foregroundStyle(Palette.muted)
                                            Image(systemName: "chevron.right")
                                        }.padding(Spacing.panel).contentShape(Rectangle()).panel()
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: model.refreshID) { await services.load(on: connection, revision: model.refreshID) }
        .task(id: "\(model.refreshID)-\(hasDocker)") {
            if hasDocker { await docker.pollContainers(on: connection, revision: model.refreshID) }
        }
        .task(id: "\(model.refreshID)-\(hasSites)-\(model.sections.web.sites.checks)") {
            sites.checks = model.sections.web.sites.checks
            if hasSites { await sites.load(on: connection, revision: model.refreshID) }
        }
        .task(id: "\(model.refreshID)-\(python)") {
            if python { await agent.poll(every: 60) { try await AgentRequest().send(connection) } }
        }
        .task(id: "\(model.refreshID)-\(hasGuests)") {
            guard hasGuests else { return }
            var req = VMRequest(.inventory)
            req.section = "backups"
            await guests.poll(every: 60) { try await req.send(connection, as: VMInventory.self) }
        }
    }
}
