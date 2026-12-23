import Foundation

struct Certificate: Identifiable, Sendable, Equatable {
    enum Input: Sendable { case domains, email, terms }
    typealias Issue = FormIssue<Input>

    let id, domains, path, key, keyType: String
    let expires: Date?
    let serial: String

    static func daysRemaining(until expiry: Date?, now: Date = .now) -> Int? {
        guard let expiry else { return nil }
        return Int(exactly: floor(expiry.timeIntervalSince(now) / 86_400))
    }

    var displayStatus: StatusPresentation {
        .certificate(days: Self.daysRemaining(until: expires))
    }

    private static let certbot = "PATH=\"$PATH:/snap/bin\" LC_ALL=C certbot"
    static let command = certbot + " certificates --non-interactive"
    static func parse(_ output: String) -> [Self] {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(secondsFromGMT: 0)
        parser.dateFormat = "yyyy-MM-dd HH:mm:ssXXXXX"
        return output.components(separatedBy: "Certificate Name: ").dropFirst().compactMap { block in
            let lines = block.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let name = lines.first, !name.isEmpty else { return nil }
            func field(_ key: String) -> String {
                guard let line = lines.first(where: { $0.hasPrefix(key + ": ") }) else { return "" }
                return String(line.dropFirst(key.count + 2))
            }
            let raw = field("Expiry Date").components(separatedBy: " (")[0]
            let domains = field("Domains")
            return Self(id: name, domains: domains.isEmpty ? field("Identifiers") : domains, path: field("Certificate Path"),
                        key: field("Private Key Path"), keyType: field("Key Type"), expires: parser.date(from: raw),
                        serial: field("Serial Number"))
        }
    }
    func renew(test: Bool) throws -> RemoteChange {
        try SiteName.validate(id)
        let args = Self.certbot + " renew --non-interactive --cert-name \(id)" + (test ? " --dry-run" : "")
        return RemoteChange(title: test ? tr("Test renewal?") : tr("Renew certificate?"),
                            detail: id + "\n" + (test ? tr("Certbot will use the staging environment.") : tr("Certbot renews only certificates that are due.")),
                            command: args,
                            success: tr("Certbot finished."), showOutput: true, timeout: 600)
    }

    func delete() throws -> RemoteChange {
        try SiteName.validate(id)
        let directory = "/etc/letsencrypt/live/\(id)/"
        guard !serial.isEmpty, !domains.isEmpty, path == directory + "fullchain.pem", key == directory + "privkey.pem" else {
            throw Failure(tr("Could not verify the certificate or service configurations. Check SSH permissions, Certbot and Nginx."))
        }
        struct Request: Encodable {
            let name, domains, path, key, serial: String
        }
        let request = Request(name: id, domains: domains, path: path, key: key, serial: serial)
        let detail = tr("Certbot will permanently delete the certificate, private key and renewal settings. Check that no other service uses them. This does not revoke the certificate.")
        return try RemoteChange(title: tr("Delete certificate “\(id)”?"), detail: domains + "\n" + path + "\n\n" + detail,
                                command: RemoteTool.python(.certificate), destructive: true,
                                input: JSONEncoder().encode(request), success: tr("Certificate deleted."), timeout: 210)
    }

    static func issue(_ hosts: String, email: String, accepted: Bool) throws -> RemoteChange {
        let names = hosts.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init)
        guard (1...100).contains(names.count) else { throw Issue(.domains, tr("Enter between 1 and 100 domains.")) }
        try Issue.check(.domains) { try names.forEach(SiteName.domain) }
        guard email.wholeMatch(of: /[A-Za-z0-9_+.-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,63}/) != nil,
              !email.hasPrefix("-"), email.count < 255 else {
            throw Issue(.email, tr("Enter a valid email address."))
        }
        guard accepted else { throw Issue(.terms, tr("Accept the Let’s Encrypt terms to continue.")) }
        let args = names.map { "-d " + $0 }.joined(separator: " ")
        return RemoteChange(title: tr("Request a certificate?"), detail: "Let’s Encrypt · Nginx\n" + names.joined(separator: ", ") + "\n" + email,
            command: certbot + " certonly --nginx --non-interactive --agree-tos -m \(email) \(args)",
            success: tr("Certbot finished."), showOutput: true, timeout: 600)
    }
}

extension StatusPresentation {
    static func certificate(days: Int?) -> Self {
        guard let days else { return .init(tr("Unknown"), .unknown) }
        if days < 0 { return .init(tr("Expired"), .failure) }
        return .init(tr("\(days) days"), days <= 30 ? .warning : .healthy)
    }
}
