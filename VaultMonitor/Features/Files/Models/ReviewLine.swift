import Foundation

struct ReviewLine: Identifiable, Sendable {
    let id: Int
    let before, after: Int?
    let text: String

    static func compare(_ original: String, _ edited: String) -> [Self] {
        let old = original.components(separatedBy: "\n"), new = edited.components(separatedBy: "\n")
        var prefix = 0, suffix = 0
        while prefix < min(old.count, new.count), old[prefix].utf8.elementsEqual(new[prefix].utf8) { prefix += 1 }
        while suffix < min(old.count, new.count) - prefix,
              old[old.count - suffix - 1].utf8.elementsEqual(new[new.count - suffix - 1].utf8) { suffix += 1 }
        let a = prefix..<(old.count - suffix), b = prefix..<(new.count - suffix)
        var removed = Set<Int>(), inserted = Set<Int>()
        // Bound worst-case diff cost for large rewrites.
        if a.count + b.count < 1500 {
            let change = new[b].difference(from: old[a], by: { $0.utf8.elementsEqual($1.utf8) })
            for item in change {
                switch item {
                case let .remove(i, _, _): removed.insert(i + prefix)
                case let .insert(i, _, _): inserted.insert(i + prefix)
                }
            }
        } else { removed = Set(a); inserted = Set(b) }

        var rows: [Self] = []
        var i = max(0, prefix - 3), j = i
        let end = old.count - max(0, suffix - 3), next = new.count - max(0, suffix - 3)
        while i < end || j < next {
            if removed.contains(i) {
                rows.append(Self(id: rows.count, before: i + 1, after: nil, text: old[i]))
                i += 1
            } else if inserted.contains(j) {
                rows.append(Self(id: rows.count, before: nil, after: j + 1, text: new[j]))
                j += 1
            } else if i < end && j < next {
                rows.append(Self(id: rows.count, before: i + 1, after: j + 1, text: new[j]))
                i += 1
                j += 1
            } else { break }
        }
        return rows
    }
}
