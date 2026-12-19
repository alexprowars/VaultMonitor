import Foundation

enum ImageUpdate: Equatable, Sendable {
    case current, available, unknown(String)
    var label: String {
        switch self {
        case .current: tr("Up to date")
        case .available: tr("Update available")
        case .unknown: tr("Unknown")
        }
    }

    static func command(_ reference: String) throws -> String {
        _ = try DockerSection.images.change(reference, remove: false)
        guard !reference.hasPrefix("sha256:"), !reference.contains("@") else { throw Failure(tr("No registry tag.")) }
        return """
        docker image inspect --format '{{json .RepoDigests}}' \(reference) || exit 1
        if docker buildx version >/dev/null 2>&1; then
          docker buildx imagetools inspect \(reference)
        else
          docker manifest inspect --verbose \(reference)
        fi
        """
    }

    static func parse(_ text: String) -> Self {
        let lines = text.split(separator: "\n", maxSplits: 1)
        guard lines.count == 2, let local = try? JSONDecoder().decode([String].self, from: Data(lines[0].utf8)) else {
            return .unknown(tr("No registry digest."))
        }
        func digest(_ value: String) -> String? {
            guard let hash = value.split(separator: "@").last, hash.wholeMatch(of: /sha256:[0-9a-f]{64}/) != nil else { return nil }
            return String(hash)
        }
        let installed = Set(local.compactMap(digest))
        guard !installed.isEmpty else { return .unknown(tr("No registry digest.")) }
        var remote = Set<String>()
        if let json = try? JSONSerialization.jsonObject(with: Data(lines[1].utf8)) {
            let rows = json as? [[String: Any]] ?? [json as? [String: Any] ?? [:]]
            for row in rows {
                if let desc = row["Descriptor"] as? [String: Any], let value = desc["digest"] as? String,
                   let hash = digest(value) { remote.insert(hash) }
            }
            // This CLI only returns descriptors for individual platforms, not the index.
            if installed.isDisjoint(with: remote), rows.count > 1 { return .unknown(tr("Use Docker Buildx to check a multi-platform tag.")) }
        } else {
            for line in lines[1].split(separator: "\n") {
                let parts = line.split(whereSeparator: \.isWhitespace)
                if parts.count == 2, parts[0] == "Digest:" || parts[0] == "Name:", let hash = digest(String(parts[1])) {
                    remote.insert(hash)
                }
            }
        }
        guard !remote.isEmpty else { return .unknown(tr("No registry digest.")) }
        return installed.isDisjoint(with: remote) ? .available : .current
    }
}
