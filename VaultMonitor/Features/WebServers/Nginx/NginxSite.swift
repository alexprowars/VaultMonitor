import Foundation

enum SiteName {
    static func validate(_ name: String) throws {
        guard name.wholeMatch(of: /[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,199}/) != nil else {
            throw Failure(tr("Invalid site or certificate name."))
        }
    }

    static func domain(_ text: String) throws {
        let labels = text.components(separatedBy: ".")
        guard text.count <= 253, labels.count > 1, labels.allSatisfy({
            $0.wholeMatch(of: /[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?/) != nil
        }) else { throw Failure(tr("Enter a domain such as example.org.")) }
    }
}

struct NginxSite: Identifiable, Sendable {
    let id: String
    let enabled: Bool
    let conflict: Bool
    var path: String { Self.folder + id }
    static let folder = "/etc/nginx/sites-available/"
    static let command = #"""
    cd /etc/nginx/sites-available || exit 1
    test -r . && test -x . && test -x ../sites-enabled || exit 1
    for f in *; do
      test -f "$f" && ! test -L "$f" || continue
      case "$f" in *[!A-Za-z0-9._-]*) continue ;; esac
      link="../sites-enabled/$f"
      state=off
      if test -L "$link" && test "$(readlink -f "$link")" = "$PWD/$f"; then state=on
      elif test -L "$link" || test -e "$link"; then state=conflict; fi
      printf '%s\t%s\n' "$f" "$state"
    done
    """#
    static let test = "/usr/sbin/nginx -t"
    static let reload = test + " && systemctl --no-ask-password reload nginx"

    static func parse(_ raw: String) -> [Self] {
        raw.split(separator: "\n").compactMap {
            let f = $0.components(separatedBy: "\t")
            guard f.count == 2, ["off","on","conflict"].contains(f[1]), (try? SiteName.validate(f[0])) != nil else { return nil }
            return Self(id: f[0], enabled: f[1] == "on", conflict: f[1] == "conflict")
        }
    }

    static func template(_ domain: String) throws -> Data {
        try SiteName.domain(domain)
        try SiteName.validate(domain)
        return Data("""
        server {
            listen 80;
            listen [::]:80;
            server_name \(domain);
            root /var/www/\(domain);
            index index.html;
            location / {
                try_files $uri $uri/ =404;
            }
        }

        """.utf8)
    }

    func change() throws -> RemoteChange {
        try SiteName.validate(id)
        guard !conflict else { throw Failure(tr("A different file is already enabled under this name.")) }
        let link = "/etc/nginx/sites-enabled/" + id
        let remove = "[ -L \(link) ] && [ \"$(readlink -f \(link))\" = \(path) ] && unlink \(link)"
        let create = "ln -sT -- \(path) \(link)"
        let script = """
        [ -f \(path) ] && [ ! -L \(path) ] || exit 1
        \(enabled ? remove : create) || exit 1
        if ! /usr/sbin/nginx -t; then
          \(enabled ? create : remove) || { echo VAULTMONITOR_NGINX_ROLLBACK >&2; exit 1; }
          exit 1
        fi
        """
        return RemoteChange(title: enabled ? tr("Disable \(id)?") : tr("Enable \(id)?"),
                            detail: tr("The site link will be changed and tested. Reload Nginx separately."),
                            command: script, destructive: enabled, success: tr("Configuration valid. Reload Nginx to apply changes."))
    }
}
