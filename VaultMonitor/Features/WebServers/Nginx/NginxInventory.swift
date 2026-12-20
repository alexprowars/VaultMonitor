import Foundation

struct NginxInventory: Sendable {
    let folders: [String]
    let sites: [NginxSite]

    // GNU find on Debian does not descend into directory symlinks. NUL separates
    // names so that line breaks and tabs in unrelated files cannot add records.
    static let command = #"""
    cd /etc/nginx/sites-available || exit 1
    export LC_ALL=C
    find . -mindepth 1 -name '.*' -prune -o \( -type f -o -type d \) -printf '%y%P\0' || exit 1
    cd /etc/nginx/sites-enabled || exit 1
    find . -mindepth 1 -name '.*' -prune -o -type l -exec sh -c '
      for item do
        printf "l%s\0" "${item#./}"
        readlink -fz -- "$item" 2>/dev/null || printf "\0"
      done
    ' sh {} + -o -printf 'x%P\0'
    """#

    init(_ raw: String) {
        var files = Set<String>()
        var directories = Set<String>()
        var occupied = Set<String>()
        var links = [String:[String]]()
        var records = raw.split(separator: "\0", omittingEmptySubsequences: false).makeIterator()
        while let record = records.next() {
            let name = String(record.dropFirst())
            switch record.first {
            case "f" where NginxSite.validPath(name): files.insert(name)
            case "d" where NginxSite.validPath(name): directories.insert(name)
            case "x": occupied.insert(name)
            case "l":
                occupied.insert(name)
                guard let target = records.next(), target.hasPrefix(NginxSite.folder) else { continue }
                let id = String(target.dropFirst(NginxSite.folder.count))
                links[id, default: []].append(name)
            default: continue
            }
        }

        folders = directories.sorted()
        sites = files.sorted().map { id in
            let matches = links[id] ?? []
            let state: NginxSite.State
            if matches.count > 1 {
                state = .conflict(.multiple)
            } else if let link = matches.first {
                state = NginxSite.validPath(link) ? .enabled(link) : .conflict(.unsupported)
            } else {
                let name = NginxSite.linkName(for: id)
                if name.utf8.count > 255 { state = .conflict(.tooLong) }
                else if occupied.contains(name) { state = .conflict(.occupied) }
                else { state = .disabled }
            }
            return NginxSite(id: id, state: state)
        }
    }
}
