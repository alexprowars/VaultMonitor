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
    enum Conflict: Sendable {
        case occupied, multiple, tooLong, unsupported

        var message: String {
            switch self {
            case .occupied: tr("A different file is already enabled under this name.")
            case .multiple: tr("Several links point to this configuration. Review them in sites-enabled.")
            case .tooLong: tr("The generated link name exceeds 255 bytes. Shorten the path.")
            case .unsupported: tr("This link has an unsupported name. Review it in sites-enabled.")
            }
        }
    }

    enum State: Sendable {
        case disabled, enabled(String), conflict(Conflict)
    }

    let id: String
    let state: State
    static let folder = "/etc/nginx/sites-available/"
    static let enabledFolder = "/etc/nginx/sites-enabled/"
    static let test = "/usr/sbin/nginx -t"
    static let reload = test + " && systemctl --no-ask-password reload nginx"

    var enabled: Bool {
        if case .enabled = state { return true }
        return false
    }

    var issue: String? {
        if case .conflict(let reason) = state { return reason.message }
        return nil
    }

    var path: String { Self.folder + id }
    var link: String {
        if case .enabled(let existing) = state { return existing }
        return Self.linkName(for: id)
    }
    var linkPath: String { Self.enabledFolder + link }

    static func linkName(for id: String) -> String {
        id.replacingOccurrences(of: "/", with: "-")
    }

    // Only Nginx site paths may contain separators. Certificate names and
    // server_name values continue to use the stricter single-name validators.
    static func validPath(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count + folder.utf8.count < 4096 &&
        value.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
            $0.wholeMatch(of: /[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,254}/) != nil
        }
    }

    func checkedPath(in store: FileStore) throws -> String {
        guard Self.validPath(id), try store.canonicalFolder(FilePath.parent(path)) == FilePath.parent(path) else {
            throw Failure(tr("Check the directory path. Choose an existing directory without symbolic links."))
        }
        return path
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

    private func validatePaths() throws {
        if let issue { throw Failure(issue) }
        guard Self.validPath(id), Self.validPath(link) else { throw Failure(tr("Invalid path.")) }
    }

    func deletionRequest(revision: String? = nil) throws -> WebRequest {
        try validatePaths()
        return WebRequest(action: revision == nil ? "prepareDelete" : "delete", path: path,
                          revision: revision, enabled: enabled, link: enabled ? linkPath : nil)
    }

    func deletion(_ preview: SiteDeletionPreview) throws -> RemoteChange {
        let paths = enabled ? path + "\n" + linkPath : path
        let domains = preview.domains.prefix(3).joined(separator: ", ") + (preview.domains.count > 3 ? "…" : "")
        let scope = tr("The entire configuration file will be backed up in Change History before deletion. Site files, databases, certificates and PHP-FPM pools will be kept.")
        let check = enabled ? tr("After nginx -t, Nginx will reload all pending changes.")
                            : tr("VaultMonitor will run nginx -t without reloading Nginx.")
        let detail = [domains, paths, scope, check].filter { !$0.isEmpty }.joined(separator: "\n\n")
        return try deletionRequest(revision: preview.revision).change(
            title: tr("Delete Nginx site “\(id)”?"), detail: detail,
            success: enabled ? tr("Site deleted and Nginx reloaded.") : tr("Site configuration deleted."))
    }

    func change() throws -> RemoteChange {
        try validatePaths()

        // Recheck the parent directories and all links immediately before the
        // change. An alias added since the last refresh must not be duplicated.
        let prepare = """
        site=\(RemoteTool.quoted(path))
        link=\(RemoteTool.quoted(linkPath))
        stale() { echo VAULTMONITOR_NGINX_CHANGED >&2; exit 1; }
        [ -f "$site" ] && [ "$(readlink -f -- "$site")" = "$site" ] || stale
        parent=$(dirname -- "$link")
        [ -d "$parent" ] && [ "$(readlink -f -- "$parent")" = "$parent" ] || stale
        matches=$(find /etc/nginx/sites-enabled -mindepth 1 -name '.*' -prune -o -type l -exec sh -c '
          site=$1; shift
          for item do
            if [ "$item" -ef "$site" ]; then printf x; fi
          done
        ' sh "$site" {} +) || exit 1
        [ "$matches" = "\(enabled ? "x" : "")" ] || stale
        """
        let unlink = #"[ -L "$link" ] && [ "$(readlink -f -- "$link")" = "$site" ] && unlink -- "$link""#
        let update = enabled ? """
        original=$(readlink -- "$link") || stale
        \(unlink) || stale
        """ : """
        [ ! -e "$link" ] && [ ! -L "$link" ] || stale
        ln -sT -- "$site" "$link" || exit 1
        """
        let restore = enabled ? #"ln -sT -- "$original" "$link""# : unlink
        let script = """
        \(prepare)
        \(update)
        if ! \(Self.test); then
          \(restore) || { echo VAULTMONITOR_NGINX_ROLLBACK >&2; exit 1; }
          exit 1
        fi
        """
        let detail = linkPath + "\n→ " + path + "\n\n" + tr("The site link will be changed and tested. Reload Nginx separately.")
        return RemoteChange(title: enabled ? tr("Disable \(id)?") : tr("Enable \(id)?"),
                            detail: detail, command: script, destructive: enabled,
                            success: tr("Configuration valid. Reload Nginx to apply changes."))
    }
}
