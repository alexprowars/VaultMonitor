import Foundation

struct PublishedPort: Identifiable, Hashable {
    let host: Int
    let container: Int
    let local: Bool
    var id: String { "\(host)-\(container)-\(local)" }
    var title: String { "\(host) → \(container)/tcp" }
    var prefersHTTPS: Bool { container == 443 || host == 443 }

    func preferredAddress(_ server: Server) -> URL? {
        address(server, secure: prefersHTTPS)
    }

    static func parse(_ raw: String) -> [Self] {
        var result: [Self] = []
        for binding in raw.components(separatedBy: ",") {
            let spec = binding.trimmingCharacters(in: .whitespaces)
            guard let m = spec.wholeMatch(of: /(.+):([0-9]+)(?:-([0-9]+))?->([0-9]+)(?:-([0-9]+))?\/tcp/),
                  let first = UInt16(m.2), let target = UInt16(m.4), first > 0, target > 0 else { continue }
            let last = m.3.flatMap { UInt16($0) } ?? first
            let end = m.5.flatMap { UInt16($0) } ?? target
            guard last >= first, end >= target, last - first == end - target else { continue }
            let local = m.1.hasPrefix("127.") || ["::1","[::1]"].contains(String(m.1))
            for n in 0...min(255, Int(last-first)) {
                let item = Self(host:Int(first)+n, container:Int(target)+n, local: local)
                if !result.contains(item) { result.append(item) }
            }
        }
        return result
    }

    func address(_ server: Server, secure: Bool) -> URL? {
        guard (!local || ["127.0.0.1","localhost","::1"].contains(server.host)), (try? server.validate()) != nil else { return nil }
        let name = server.host.contains(":") ? "[\(server.host)]" : server.host
        return URL(string: "\(secure ? "https" : "http")://\(name):\(host)/", encodingInvalidCharacters: false)
    }
}
