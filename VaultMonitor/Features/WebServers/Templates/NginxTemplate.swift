import Foundation
import Darwin

struct TemplateParameter: Codable, Equatable, Sendable, Identifiable {
    enum Kind: String, Codable, CaseIterable {
        case string, integer, port, ip, domain, url, path, list

        var title: String {
            switch self {
            case .string: tr("Text")
            case .integer: tr("Integer")
            case .port: tr("Port")
            case .ip: tr("IP address")
            case .domain: tr("Domain")
            case .url: "URL"
            case .path: tr("Path")
            case .list: tr("List")
            }
        }
    }

    var key = ""
    var label = ""
    var type = Kind.string
    var required = true
    var defaultValue = ""
    var hint = ""
    var min, max: Int?
    var choices: [String] = []
    var id: String { key }

    enum CodingKeys: String, CodingKey {
        case key, label, type, required, defaultValue = "default", hint, min, max, choices
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        label = try c.decode(String.self, forKey: .label)
        type = try c.decode(Kind.self, forKey: .type)
        required = try c.decodeIfPresent(Bool.self, forKey: .required) ?? true
        if let n = try? c.decode(Int.self, forKey: .defaultValue) {
            defaultValue = String(n)
        } else {
            defaultValue = try c.decodeIfPresent(String.self, forKey: .defaultValue) ?? ""
        }
        min = try c.decodeIfPresent(Int.self, forKey: .min)
        max = try c.decodeIfPresent(Int.self, forKey: .max)
        choices = try c.decodeIfPresent([String].self, forKey: .choices) ?? []
        hint = try c.decodeIfPresent(String.self, forKey: .hint) ?? ""
    }

    func validateDefinition() throws {
        guard NginxTemplate.validKey(key), !NginxTemplate.systemKeys.contains(key) else {
            throw Failure(tr("Use a unique variable name with letters, digits and underscores. Start with a letter or underscore."))
        }
        guard !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              label.count <= 100, hint.count <= 500,
              (label + hint).rangeOfCharacter(from: .controlCharacters) == nil else {
            throw Failure(tr("Enter a field label and check the hint."))
        }
        if type == .integer, let min, let max, min > max { throw Failure(tr("Check the numeric range.")) }
        if type == .list {
            guard !choices.isEmpty, Set(choices).count == choices.count, choices.allSatisfy(Self.token) else {
                throw Failure(tr("Enter distinct choices, one per line, without spaces or Nginx syntax."))
            }
        }
        if !defaultValue.isEmpty { try validate(defaultValue) }
    }

    // Substitutions are single literal arguments. Whitespace, variables, escapes
    // and directive delimiters belong in the explicitly authored source only.
    private static func token(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 2048 &&
        value.wholeMatch(of: #/[a-zA-Z0-9_.,:/@+%~=\[\]-]+/#) != nil &&
        !value.split(separator: "/").contains("..")
    }

    func validate(_ value: String) throws {
        if value.isEmpty && !required { return }
        guard Self.token(value) else {
            throw Failure(tr("Enter one value without spaces, variables or Nginx syntax."))
        }
        switch type {
        case .integer, .port:
            let low = type == .port ? 1 : min ?? Int.min
            let high = type == .port ? 65535 : max ?? Int.max
            guard value.wholeMatch(of: /-?[0-9]+/) != nil, let n = Int(value), n >= low, n <= high else {
                throw Failure(type == .port ? tr("Use a port from 1 to 65535.") : tr("Check the numeric range."))
            }
        case .ip:
            var address = in6_addr()
            guard inet_pton(AF_INET, value, &address) == 1 || inet_pton(AF_INET6, value, &address) == 1 else {
                throw Failure(tr("Enter a valid IP address."))
            }
        case .domain: try SiteName.domain(value)
        case .url:
            guard value.wholeMatch(of: #/https?://(?:[a-zA-Z0-9._-]+|\[[0-9a-fA-F:]+\])(?::[0-9]{1,5})?(?:/[a-zA-Z0-9_./~%-]*)?/#) != nil,
                  let url = URLComponents(string: value), url.host?.isEmpty == false,
                  (1...65535).contains(url.port ?? 80) else {
                throw Failure(tr("Enter an HTTP or HTTPS address without credentials or a query."))
            }
        case .path:
            guard value.hasPrefix("/"), !value.split(separator: "/").contains(".") else {
                throw Failure(tr("Enter an absolute path without . or .. components."))
            }
        case .list:
            guard choices.contains(value) else { throw Failure(tr("Select a value from the list.")) }
        case .string: break
        }
    }
}

struct NginxTemplate: Equatable, Identifiable, Sendable {
    struct Metadata: Codable, Equatable, Sendable {
        var schemaVersion = 1
        var id = UUID()
        var name = ""
        var description = ""
        var parameters: [TemplateParameter] = []
    }

    struct Selection: Encodable, Sendable {
        let metadata: Metadata
        let source: String
        let values: [String: String]
    }

    static let systemKeys = ["domain", "server_names", "root", "php_endpoint", "php_version",
                             "ssl_certificate", "ssl_certificate_key", "ssl_trusted_certificate", "acme_root", "auth_file"]
    static let maxBytes = 256 * 1024
    var metadata = Metadata()
    var source = ""
    var id: UUID { metadata.id }
    var name: String { metadata.name }
    var parameters: [TemplateParameter] { metadata.parameters }
    var defaults: [String: String] { Dictionary(uniqueKeysWithValues: parameters.map { ($0.key, $0.defaultValue) }) }
    var keys: Set<String> { (try? parse().keys) ?? [] }

    static func validKey(_ key: String) -> Bool {
        key.wholeMatch(of: /[a-zA-Z_][a-zA-Z0-9_]{0,62}/) != nil
    }

    func validate() throws {
        guard metadata.schemaVersion == 1, (1...100).contains(name.count),
              name.trimmingCharacters(in: .whitespacesAndNewlines) == name,
              name.rangeOfCharacter(from: .controlCharacters) == nil, metadata.description.count <= 1000 else {
            throw Failure(tr("Check the template name, description and version."))
        }
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !source.utf8.contains(0),
              source.utf8.count <= Self.maxBytes, parameters.count <= 100,
              try JSONEncoder().encode(metadata).count <= Self.maxBytes else {
            throw Failure(tr("Provide a configuration up to 256 KB with at most 100 parameters."))
        }
        guard source.firstMatch(of: /-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----/) == nil else {
            throw Failure(tr("Remove private keys from the template."))
        }
        var seen = Set<String>()
        for parameter in parameters {
            try parameter.validateDefinition()
            guard seen.insert(parameter.key).inserted else { throw Failure(tr("Duplicate variable \(parameter.key).")) }
        }
        let used = try parse().keys
        if let extra = parameters.first(where: { !used.contains($0.key) }) {
            throw Failure(tr("Unused variable \(extra.key). Insert it into the configuration or remove it."))
        }
        if used.contains("ssl_certificate") != used.contains("ssl_certificate_key") ||
            (used.contains("ssl_trusted_certificate") && !used.contains("ssl_certificate")) {
            throw Failure(tr("Use both ssl_certificate and ssl_certificate_key variables."))
        }
    }

    // Keep literal segments byte-for-byte, including CRLF and native $variables.
    private func parse(replacing values: [String: String]? = nil) throws -> (keys: Set<String>, text: String) {
        let known = Set(Self.systemKeys + parameters.map(\.key))
        var keys = Set<String>(), result = ""
        var rest = source[...]
        while let start = rest.range(of: "{{") {
            let tail = rest[start.upperBound...]
            guard let end = tail.range(of: "}}"), Self.validKey(String(tail[..<end.lowerBound])),
                  known.contains(String(tail[..<end.lowerBound])) else {
                let line = String(source[..<start.lowerBound].filter(\.isNewline).count + 1)
                throw Failure(tr("Unknown or malformed variable on line \(line)."))
            }
            let key = String(tail[..<end.lowerBound])
            keys.insert(key)
            if let values {
                guard let value = values[key] else { throw Failure(tr("Missing value for \(key).")) }
                result += rest[..<start.lowerBound] + value
                guard result.utf8.count <= 2 * 1024 * 1024 else { throw Failure(tr("Configuration too large.")) }
            }
            rest = tail[end.upperBound...]
        }
        if values != nil { result += rest }
        return (keys, result)
    }

    func selection(values: [String: String]) throws -> Selection {
        try validate()
        var checked = [String: String]()
        for field in parameters {
            let value = values[field.key] ?? field.defaultValue
            do { try field.validate(value) }
            catch { throw Failure(field.label + " · " + error.localizedDescription) }
            checked[field.key] = value
        }
        return Selection(metadata: metadata, source: source, values: checked)
    }

    func example(system: [String: String], values: [String: String]) throws -> String {
        let custom = try selection(values: values).values
        return try parse(replacing: system.merging(custom) { original, _ in original }).text
    }
}
