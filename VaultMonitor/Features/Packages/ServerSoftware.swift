import Foundation

/// A read-only probe, shared by every section of one SSH session. The presence
/// of a package or executable is independent of service state and SSH privileges.
struct ServerSoftware: Sendable {
    enum Distribution: String, Sendable {
        case debian, ubuntu
        var name: String { self == .ubuntu ? "Ubuntu" : "Debian" }
    }

    let distribution: Distribution
    let version: String
    let packages: Set<String>
    let tools: Set<String>

    static let command = #"""
    # VM_SOFTWARE_V1
    export LC_ALL=C
    PATH="$PATH:/usr/sbin:/sbin:/snap/bin"
    export PATH
    command -v apt-get >/dev/null 2>&1 || exit 1
    release=/etc/os-release
    [ -r "$release" ] || release=/usr/lib/os-release
    grep -E '^(ID|VERSION_ID)=' "$release" || exit 1
    db=$(dpkg-query -W -f='${db:Status-Status} ${Package} ${Version}\n') || exit 1
    [ -n "$db" ] || exit 1
    printf '%s\n' "$db" | awk '$1 == "installed" && $2 ~ /^(fail2ban|ufw|samba|samba-common-bin|samba-vfs-modules|acl|cron|certbot|python3-certbot-nginx|nginx.*|php.*-fpm|composer|supervisor|libfcgi-bin|postgresql(-[0-9]+)?|mysql-server.*|mariadb-server.*|redis-server|docker[.-].*|iperf3|smartmontools|dmidecode|iproute2|python3|qemu-system-x86|qemu-system-modules-spice|qemu-utils|libvirt-daemon-system|libvirt-clients|python3-libvirt|virt-install|virtinst|ovmf|swtpm|swtpm-tools|virtiofsd|cloud-image-utils)$/ {
        if ($2 != "docker-compose" || $3 ~ /^([0-9]+:)?[2-9]\./) print "pkg=" $2
    }' || exit 1
    for tool in fail2ban-client ufw smbd testparm getfacl crontab certbot nginx cgi-fcgi mysqld mariadbd \
        redis-server mysql mariadb psql redis-cli docker iperf3 smartctl dmidecode ip ss python3 composer supervisorctl qemu-system-x86_64 qemu-img virsh virt-install swtpm swtpm_setup cloud-localds; do
        command -v "$tool" >/dev/null 2>&1 && printf 'tool=%s\n' "$tool"
    done
    for bin in /usr/sbin/php-fpm*; do [ ! -x "$bin" ] || echo tool=php-fpm; done
    for bin in /usr/lib/postgresql/*/bin/postgres; do [ ! -x "$bin" ] || echo tool=postgres; done
    if command -v docker >/dev/null 2>&1 && timeout 4 docker compose version --short >/dev/null 2>&1; then echo tool=compose; fi
    if [ -x /snap/bin/certbot ]; then echo tool=certbot-snap; fi
    if [ "$(uname -m)" = x86_64 ]; then
        echo tool=x86-64
        if grep -Eq '(^|[[:space:]])(vmx|svm)([[:space:]]|$)' /proc/cpuinfo; then echo tool=virtualization; fi
    fi
    if [ -c /dev/kvm ]; then echo tool=kvm; fi
    if [ -S /run/libvirt/libvirt-sock ] || [ -S /run/libvirt/virtqemud-sock ]; then echo tool=libvirt-socket; fi
    echo VM_SOFTWARE_END
    """#

    init(_ raw: String) throws {
        var fields = [String:String](), tools = Set<String>(), packages = Set<String>()
        let lines = raw.split(whereSeparator: \.isNewline)
        for line in lines {
            let pair = line.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            let value = pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            switch pair[0] {
            case "pkg": packages.insert(value)
            case "tool": tools.insert(value)
            case "ID", "VERSION_ID": fields[String(pair[0])] = value
            default: break
            }
        }
        guard lines.last == "VM_SOFTWARE_END", let os = Distribution(rawValue: fields["ID"] ?? "") else {
            throw Failure(tr("Could not verify the server’s APT packages."))
        }
        distribution = os
        version = fields["VERSION_ID"] ?? ""
        self.tools = tools
        self.packages = packages
    }

    var system: String { version.isEmpty ? distribution.name : distribution.name + " " + version }

    private var missingSambaTools: [String] {
        var toolsToInstall = [String]()
        if !packages.contains("samba-common-bin") && !tools.contains("testparm") { toolsToInstall.append("samba-common-bin") }
        if packages.contains("samba") && !packages.contains("samba-vfs-modules") { toolsToInstall.append("samba-vfs-modules") }
        if !packages.contains("acl") && !tools.contains("getfacl") { toolsToInstall.append("acl") }
        return toolsToInstall
    }

    // Clients can use an external database or a Docker-published socket.
    func hasClient(for feature: ServerComponent) -> Bool {
        switch feature {
        case .mysql: !tools.isDisjoint(with: ["mysql", "mariadb"])
        case .postgres: tools.contains("psql")
        case .redis: tools.contains("redis-cli")
        default: false
        }
    }

    var supportsKVM: Bool {
        tools.contains("x86-64") && !tools.isDisjoint(with: ["kvm", "virtualization"])
    }

    private var vmDependencies: [String] {
        let major = Int(version.split(separator: ".").first ?? "") ?? 0
        let modern = distribution == .debian ? major >= 13 : major >= 26
        var requirements = [
            ("python3", "python3"), ("qemu-system-x86", "qemu-system-x86_64"),
            ("qemu-utils", "qemu-img"), ("libvirt-daemon-system", "libvirt-socket"),
            ("libvirt-clients", "virsh"), ("python3-libvirt", "python3-libvirt"),
            (modern ? "virt-install" : "virtinst", "virt-install"), ("ovmf", "ovmf"),
            ("swtpm", "swtpm"), ("swtpm-tools", "swtpm_setup"), ("cloud-image-utils", "cloud-localds")
        ]
        if (distribution == .debian && major >= 13) || (distribution == .ubuntu && major >= 24) {
            requirements.append(("qemu-system-modules-spice", "qemu-system-modules-spice"))
        }
        return requirements.compactMap { package, tool in
            packages.contains(package) || tools.contains(tool) ? nil : package
        }
    }

    var hasVMRuntime: Bool {
        (tools.contains("libvirt-socket") || packages.contains("libvirt-daemon-system")) &&
        packages.contains("python3-libvirt") && !missing(.python)
    }

    func missing(_ feature: ServerComponent) -> Bool {
        switch feature {
        case .kvm: !vmDependencies.isEmpty
        case .virtiofs: !packages.contains("virtiofsd")
        case .fail2ban: !tools.contains("fail2ban-client") && !packages.contains("fail2ban")
        case .ufw: !tools.contains("ufw") && !packages.contains("ufw")
        case .samba: !tools.contains("smbd") && !packages.contains("samba")
        case .sambaTools: !missing(.samba) && !missingSambaTools.isEmpty
        case .cron: !tools.contains("crontab") && !packages.contains("cron")
        case .docker: !tools.contains("docker") && packages.isDisjoint(with: ["docker.io", "docker-ce", "docker-ce-cli", "docker-cli"])
        case .compose: !tools.contains("compose") && packages.isDisjoint(with: ["docker-compose-plugin", "docker-compose-v2", "docker-compose"])
        case .nginx: !tools.contains("nginx") && packages.isDisjoint(with: ["nginx", "nginx-core", "nginx-light", "nginx-full", "nginx-extras"])
        case .php: !tools.contains("php-fpm") && !packages.contains { $0.hasPrefix("php") && $0.hasSuffix("-fpm") }
        case .composer: !tools.contains("composer") && !packages.contains("composer")
        case .supervisor: !tools.contains("supervisorctl") && !packages.contains("supervisor")
        case .fastCGI: !tools.contains("cgi-fcgi") && !packages.contains("libfcgi-bin")
        case .certbot: !tools.contains("certbot") && !packages.contains("certbot")
        case .nginxPlugin: packages.contains("certbot") && !packages.contains("python3-certbot-nginx") && !tools.contains("certbot-snap")
        case .mysql: tools.isDisjoint(with: ["mysqld", "mariadbd"]) && !packages.contains { $0.hasPrefix("mysql-server") || $0.hasPrefix("mariadb-server") }
        case .postgres: !tools.contains("postgres") && !packages.contains { $0 == "postgresql" || $0.hasPrefix("postgresql-") }
        case .redis: !tools.contains("redis-server") && !packages.contains("redis-server")
        case .iperf: !tools.contains("iperf3") && !packages.contains("iperf3")
        case .smart: !tools.contains("smartctl") && !packages.contains("smartmontools")
        case .dmi: !tools.contains("dmidecode") && !packages.contains("dmidecode")
        case .network: !packages.contains("iproute2") && (!tools.contains("ip") || !tools.contains("ss"))
        case .python: !tools.contains("python3") && !packages.contains("python3")
        }
    }

    func plan(for feature: ServerComponent) -> InstallationPlan? {
        guard missing(feature) else { return nil }
        let names: [String]
        switch feature {
        case .kvm:
            guard supportsKVM else { return nil }
            names = vmDependencies
        case .virtiofs:
            let major = Int(version.split(separator: ".").first ?? "") ?? 0
            guard major >= (distribution == .debian ? 13 : 24) else { return nil }
            names = ["virtiofsd"]
        case .fail2ban: names = ["fail2ban"]
        case .ufw: names = ["ufw"]
        case .samba: names = ["samba", "samba-common-bin", "samba-vfs-modules", "acl"]
        case .sambaTools: names = missingSambaTools
        case .cron: names = ["cron"]
        case .docker: names = ["docker.io"]
        case .compose:
            // Debian 12's docker-compose is v1. The app requires the CLI plugin.
            if packages.contains("docker-ce-cli") || packages.contains("docker-ce") ||
                (distribution == .debian && (Int(version) ?? 13) < 13) {
                names = ["docker-compose-plugin"]
            } else {
                names = [distribution == .ubuntu ? "docker-compose-v2" : "docker-compose"]
            }
        case .nginx: names = ["nginx"]
        case .php: names = ["php-fpm"]
        case .composer: names = ["composer"]
        case .supervisor: names = ["supervisor"]
        case .fastCGI: names = ["libfcgi-bin"]
        case .certbot: names = ["certbot"]
        case .nginxPlugin: names = ["python3-certbot-nginx"]
        case .mysql: names = [distribution == .ubuntu ? "mysql-server" : "mariadb-server"]
        case .postgres: names = ["postgresql", "postgresql-client"]
        case .redis: names = ["redis-server", "redis-tools"]
        case .iperf: names = ["iperf3"]
        case .smart: names = ["smartmontools"]
        case .dmi: names = ["dmidecode"]
        case .network: names = ["iproute2"]
        case .python: names = ["python3"]
        }
        return InstallationPlan(component: feature, packages: names, system: system)
    }
}

enum ServerComponent: String, Sendable {
    case kvm = "KVM / libvirt"
    case virtiofs = "VirtioFS"
    case fail2ban = "Fail2Ban", ufw = "UFW", samba = "Samba", sambaTools = "Samba · VFS / ACL", cron = "Cron"
    case docker = "Docker", compose = "Docker Compose", nginx = "Nginx", php = "PHP-FPM"
    case composer = "Composer", supervisor = "Supervisor"
    case fastCGI = "FastCGI (cgi-fcgi)", certbot = "Certbot", nginxPlugin = "Certbot · Nginx"
    case mysql = "MySQL / MariaDB", postgres = "PostgreSQL", redis = "Redis"
    case iperf = "iperf3", smart = "smartmontools", dmi = "dmidecode", network = "iproute2", python = "Python 3"
}

struct InstallationPlan: Identifiable, Sendable {
    let component: ServerComponent
    let packages: [String]
    let system: String
    var id: ServerComponent { component }
    var title: String { component == .sambaTools ? tr("Install Samba tools") : tr("Install \(component.rawValue)") }

    @MainActor func job() throws -> PackageJob {
        let command = try Debian.PackageAction.installComponents(packages).command()
        return PackageJob(title: title, command: command)
    }
}
