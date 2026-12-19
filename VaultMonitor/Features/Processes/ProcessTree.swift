import Foundation

extension ProcessRow {
    static func parseTree(_ output: String) -> [Self] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard parts.count == 2, let parent = Int(parts[0]), var row = parse(String(parts[1])).first else { return nil }
            row.parent = parent
            return row
        }
    }

    /// Keep ancestors of search results, and surface children of parents that
    /// exited during the snapshot. Iterative traversal also bounds malformed cycles.
    static func tree(_ rows: [Self], collapsed: Set<Int>, query: String) -> [Self] {
        let map = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first,_ in first })
        let groups = Dictionary(grouping: rows, by: \.parent)
        var visible = Set<Int>()
        if !query.isEmpty {
            for row in rows where "\(row.id) \(row.user) \(row.name)".localizedCaseInsensitiveContains(query) {
                var next: Self? = row
                while let item = next, visible.insert(item.id).inserted { next = map[item.parent] }
            }
        }
        var result = [Self](), visited = Set<Int>()
        let roots = rows.filter { map[$0.parent] == nil || $0.parent == $0.id }
        for root in roots + rows where !visited.contains(root.id) {
            var stack = [(root,0,false)]
            while let (source,depth,hidden) = stack.popLast() {
                guard visited.insert(source.id).inserted else { continue }
                var item = source
                let children = groups[item.id] ?? []
                item.depth = depth
                item.branch = !children.isEmpty
                if !hidden && (query.isEmpty || visible.contains(item.id)) { result.append(item) }
                let hide = hidden || (query.isEmpty && collapsed.contains(item.id))
                for child in children.reversed() { stack.append((child,depth+1,hide)) }
            }
        }
        return result
    }
}
