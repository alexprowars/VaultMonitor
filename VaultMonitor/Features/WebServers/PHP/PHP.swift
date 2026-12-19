import Foundation

struct PHPInstallation: Identifiable, Sendable {
    struct Module: Identifiable, Sendable {
        let id: String
        let enabled: Bool
    }
    let id: String
    let hasCLI, preferred, fpm, running, automatic: Bool
    var modules: [Module] = []
    var pools: [String] = []
    var unit: String { "php\(id)-fpm.service" }

    static let command = #"""
    export LC_ALL=C
    current=$(readlink -f /usr/bin/php 2>/dev/null)
    for dir in /etc/php/[0-9]*; do
      test -d "$dir" || continue
      v=$(basename "$dir")
      cli=0; pref=0; fpm=0; active=0; boot=0
      [ -x "/usr/bin/php$v" ] && cli=1
      [ "$current" = "/usr/bin/php$v" ] && pref=1
      if [ -x "/usr/sbin/php-fpm$v" ]; then
        fpm=1
        systemctl is-active --quiet "php$v-fpm.service" && active=1
        systemctl is-enabled --quiet "php$v-fpm.service" && boot=1
      fi
      [ "$cli$fpm" != "00" ] || continue
      printf 'version %s %s %s %s %s %s\n' "$v" "$cli" "$pref" "$fpm" "$active" "$boot"
      for pool in "$dir"/fpm/pool.d/*.conf; do
        [ -f "$pool" ] && printf 'pool %s\n' "$(basename "$pool")"
      done
      for file in "$dir"/mods-available/*.ini; do
        [ -f "$file" ] || continue
        mod=$(basename "$file" .ini)
        enabled=0
        for link in "$dir"/fpm/conf.d/*-"$mod".ini; do
          [ -f "$link" ] && enabled=1
        done
        printf 'module %s %s\n' "$mod" "$enabled"
      done
    done
    true
    """#

    static func parse(_ output: String) -> [Self] {
        var result: [Self] = []
        for line in output.split(separator: "\n") {
            let f = line.split(separator: " ").map(String.init)
            if f.first == "version", f.count == 7, valid(f[1]), !result.contains(where: { $0.id == f[1] }) {
                result.append(Self(id: f[1], hasCLI: f[2] == "1", preferred: f[3] == "1",
                                   fpm: f[4] == "1", running: f[5] == "1", automatic: f[6] == "1"))
            } else if f.first == "pool", f.count == 2, !result.isEmpty,
                      f[1].wholeMatch(of: /[a-zA-Z0-9_][a-zA-Z0-9_.-]*\.conf/) != nil {
                result[result.count - 1].pools.append(f[1])
            } else if f.first == "module", f.count == 3, validModule(f[1]), !result.isEmpty {
                result[result.count - 1].modules.append(Module(id: f[1], enabled: f[2] == "1"))
            }
        }
        return result.sorted { $0.id.compare($1.id, options: .numeric) == .orderedDescending }
    }
    static func valid(_ version: String) -> Bool { version.wholeMatch(of: /[0-9]{1,2}\.[0-9]{1,2}/) != nil }
    static func validModule(_ module: String) -> Bool { module.wholeMatch(of: /[a-zA-Z0-9_][a-zA-Z0-9_-]{0,80}/) != nil }

    enum Action: String {
        case start, stop, restart, reload, enable, disable, test, useCLI
        var title: String {
            switch self {
            case .start: tr("Start")
            case .stop: tr("Stop")
            case .restart: tr("Restart")
            case .reload: tr("Reload")
            case .enable: tr("Enable at boot")
            case .disable: tr("Disable at boot")
            case .test: tr("Test configuration")
            case .useCLI: tr("Set as default CLI")
            }
        }
    }

    var test: String { "/usr/sbin/php-fpm\(id) -t" }

    func change(_ action: Action) throws -> RemoteChange {
        guard Self.valid(id), action == .useCLI ? hasCLI : fpm else { throw Failure(tr("Invalid PHP version.")) }
        let title = action.title + " · PHP \(id)?"
        if action == .useCLI {
            return RemoteChange(title: title, detail: tr("Changes the system PHP command. FPM pools keep their versions."),
                                command: "update-alternatives --set php /usr/bin/php\(id)")
        }
        if action == .test { return RemoteChange(title: title, detail: unit, command: test, success: tr("PHP-FPM configuration is valid.")) }
        let prefix = [Action.start,.restart,.reload].contains(action) ? test + " && " : ""
        return RemoteChange(title: title, detail: unit, command: prefix + "systemctl --no-ask-password \(action.rawValue) \(unit)",
                            destructive: [.stop,.restart,.disable].contains(action))
    }

    func toggle(_ module: Module) throws -> RemoteChange {
        guard Self.valid(id), fpm, Self.validModule(module.id), modules.contains(where: { $0.id == module.id && $0.enabled == module.enabled }) else {
            throw Failure(tr("Invalid PHP extension."))
        }
        let enable = "/usr/sbin/phpenmod -v \(id) -s fpm \(module.id)"
        let disable = "/usr/sbin/phpdismod -v \(id) -s fpm \(module.id)"
        let command = """
        enabled=0
        for link in /etc/php/\(id)/fpm/conf.d/*-\(module.id).ini; do [ -f "$link" ] && enabled=1; done
        [ "$enabled" = "\(module.enabled ? "1" : "0")" ] || { echo VAULTMONITOR_PHP >&2; exit 1; }
        \(module.enabled ? disable : enable) || exit 1
        if ! \(test) || { systemctl is-active --quiet \(unit) && ! systemctl --no-ask-password reload \(unit); }; then
          \(module.enabled ? enable : disable)
          exit 1
        fi
        """
        return RemoteChange(title: module.enabled ? tr("Disable \(module.id)?") : tr("Enable \(module.id)?"),
                            detail: unit + "\n" + tr("Tests the configuration and reloads the running PHP-FPM service."),
                            command: command, destructive: module.enabled)
    }
}
