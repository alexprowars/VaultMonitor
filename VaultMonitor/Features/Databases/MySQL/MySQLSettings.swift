import Foundation
import Observation

struct MySQLSettings: Decodable, Sendable {
    enum Engine: String, Decodable, Sendable {
        case mysql, mariadb
        var title: String { self == .mysql ? "MySQL" : "MariaDB" }
    }

    let kind: Engine
    let version, path, revision: String
    let values: [String: String]
    let collations: [String: [String]]
    let explicitMode: Bool

    func restart() throws -> RemoteChange {
        let unit = kind.rawValue + ".service"
        return try RemoteChange(title: tr("Restart") + " · " + unit + "?",
                                detail: tr("This disconnects database clients and applies all pending server settings."),
                                command: Debian.ServiceAction.restart.command(for: unit), destructive: true)
    }
}

enum MySQLMode: CaseIterable {
    case empty, inherit, custom

    var title: String {
        switch self {
        case .empty: tr("Empty list")
        case .inherit: tr("Omit from this file")
        case .custom: tr("Select modes…")
        }
    }
}

@MainActor @Observable
final class MySQLSettingsDraft {
    let source: MySQLSettings
    var charset: String {
        didSet {
            guard oldValue != charset else { return }
            collation = charset == source.values["character_set_server"]
                ? source.values["collation_server"] ?? "" : source.collations[charset]?.first ?? ""
        }
    }
    var collation: String
    var mode: MySQLMode
    var modes: Set<String>
    let availableModes: [String]
    var perTable: Bool
    var slowLog: Bool
    var bufferGiB: String
    var tempMiB: String
    var connections: String
    var seconds: String

    private static let mib: Decimal = 1_048_576
    private static let gib: Decimal = 1_073_741_824
    private static let posix = Locale(identifier: "en_US_POSIX")

    init(_ source: MySQLSettings) throws {
        let values = source.values
        guard let charset = values["character_set_server"], let collation = values["collation_server"],
              source.collations[charset]?.contains(collation) == true,
              let sql = values["sql_mode"], let connections = values["max_connections"],
              let perTable = values["innodb_file_per_table"], let slowLog = values["slow_query_log"],
              let pool = Decimal(string: values["innodb_buffer_pool_size"] ?? "", locale: Self.posix),
              let temp = Decimal(string: values["tmp_table_size"] ?? "", locale: Self.posix),
              let seconds = Decimal(string: values["long_query_time"] ?? "", locale: Self.posix)
        else { throw Failure(tr("Cannot read the server settings.")) }
        self.source = source
        self.charset = charset
        self.collation = collation
        let existing = Set(sql.uppercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        mode = source.explicitMode ? (existing.isEmpty ? .empty : .custom) : .inherit
        modes = existing
        let common = ["STRICT_TRANS_TABLES", "ONLY_FULL_GROUP_BY", "NO_ENGINE_SUBSTITUTION", "NO_BACKSLASH_ESCAPES"]
        availableModes = common + existing.subtracting(common).sorted()
        self.perTable = perTable == "ON"
        self.slowLog = slowLog == "ON"
        self.connections = connections
        bufferGiB = (pool / Self.gib).description
        tempMiB = (temp / Self.mib).description
        self.seconds = seconds.description
    }

    private func size(_ input: String, unit: Decimal, minimum: Decimal) throws -> String {
        let normalized = input.replacingOccurrences(of: ",", with: ".")
        if normalized.wholeMatch(of: /[0-9]{1,14}(\.[0-9]{1,30})?/) != nil,
           let number = Decimal(string: normalized, locale: Self.posix) {
            let bytes = number * unit
            if bytes >= minimum, bytes <= Decimal(Int64.max), bytes.isWhole {
                return bytes.description
            }
        }
        throw Failure(tr("Use a buffer of at least 5 MiB and a temporary table limit of at least 1 KiB. Enter whole bytes."))
    }

    // A JSON null deletes the directive. An empty string explicitly disables all modes.
    func changes() throws -> [String: String?] {
        let initial = source.values
        var result: [String: String?] = [:]
        guard source.collations[charset]?.contains(collation) == true else {
            throw Failure(tr("Choose a collation for this character set."))
        }
        let changedCharset = charset != initial["character_set_server"]
        if changedCharset { result["character_set_server"] = charset }
        if changedCharset || collation != initial["collation_server"] { result["collation_server"] = collation }
        switch mode {
        case .inherit:
            if source.explicitMode { result.updateValue(nil, forKey: "sql_mode") }
        case .empty:
            if !source.explicitMode || initial["sql_mode"] != "" { result["sql_mode"] = "" }
        case .custom:
            guard !modes.isEmpty, modes.isSubset(of: availableModes) else { throw Failure(tr("Select at least one SQL mode.")) }
            let original = Set((initial["sql_mode"] ?? "").uppercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
            if !source.explicitMode || modes != original {
                result["sql_mode"] = availableModes.filter(modes.contains).joined(separator: ",")
            }
        }
        func update(_ key: String, _ value: String) {
            if initial[key] != value { result[key] = value }
        }
        update("innodb_file_per_table", perTable ? "ON" : "OFF")
        update("slow_query_log", slowLog ? "ON" : "OFF")
        update("innodb_buffer_pool_size", try size(bufferGiB, unit: Self.gib, minimum: 5 * Self.mib))
        update("tmp_table_size", try size(tempMiB, unit: Self.mib, minimum: 1024))
        let minimum = source.kind == .mariadb ? 10 : 1
        guard let count = Int(connections), (minimum...100_000).contains(count) else {
            throw Failure(tr("Use between \(String(minimum)) and 100000 connections."))
        }
        update("max_connections", String(count))
        if slowLog {
            let input = seconds.replacingOccurrences(of: ",", with: ".")
            guard input.wholeMatch(of: /[0-9]{1,8}(\.[0-9]{1,6})?/) != nil,
                  let time = Decimal(string: input, locale: Self.posix), time <= 31_536_000 else {
                throw Failure(tr("Enter a threshold from 0 to 31536000 seconds with up to six decimal places."))
            }
            if time != Decimal(string: initial["long_query_time"] ?? "", locale: Self.posix) {
                result["long_query_time"] = time.description
            }
        }
        return result
    }

    func save() throws -> RemoteChange {
        struct Request: Encodable {
            let action = "mysqlSave"
            let revision: String
            let changes: [String: String?]
        }
        let edits = try changes()
        guard !edits.isEmpty else { throw Failure(tr("No changes")) }
        let request = Request(revision: source.revision, changes: edits)
        let lines = edits.sorted { $0.key < $1.key }.map { key, value in
            key + " = " + (value.map { $0.isEmpty ? "\"\"" : $0 } ?? tr("Omit from this file"))
        }
        let detail = ([source.path] + lines + [tr("Restart the database service separately to apply the saved configuration.")])
            .joined(separator: "\n")
        return try RemoteChange(title: tr("Save server settings?"), detail: detail, command: RemoteTool.python(.config),
                                input: JSONEncoder().encode(request), timeout: 100)
    }
}

private extension Decimal {
    var isWhole: Bool { self == Decimal(NSDecimalNumber(decimal: self).int64Value) }
}
