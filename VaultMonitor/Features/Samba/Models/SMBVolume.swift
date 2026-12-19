import Foundation

struct SMBVolume: Identifiable {
    let id, remote: URL

    static func scan() -> [Self] {
        let keys: Set<URLResourceKey> = [.volumeURLForRemountingKey]
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys)) ?? []
        return volumes.compactMap { url in
            guard let remote = try? url.resourceValues(forKeys: keys).volumeURLForRemounting,
                  remote.scheme == "smb" else { return nil }
            return Self(id: url, remote: remote)
        }
    }
}
