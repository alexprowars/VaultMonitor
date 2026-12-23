import Foundation
import Observation

@MainActor @Observable
final class SambaSettingsViewModel {
    static let presets = [".AppleDB", ".AppleDouble", ".AppleDesktop", "._*", ".DS_Store", "Thumbs.db", ".@__thumb"]
    static let encryptionModes = ["default", "off", "if_required", "desired", "required"]

    let info: SambaInventory
    var section = 0
    var validUsers: String
    var unrestricted: Bool
    var minimum: String
    var maximum: String
    var encryption: String
    var attributes: Bool
    var apple: Bool
    var appleDouble: Bool
    var deleteVeto: Bool
    var patterns: [String]
    var input = ""
    var issue: String?

    init(info: SambaInventory) {
        self.info = info
        let allowed = info.setting("valid users")
        validUsers = allowed
        unrestricted = allowed.isEmpty
        minimum = SMBDialect.canonical(info.minimum ?? "SMB2_02")
        maximum = SMBDialect.canonical(info.maximum ?? "SMB3")
        let current = info.setting("server smb encrypt")
        encryption = current.isEmpty ? "default" : current
        attributes = info.setting("ea support") != "no"
        apple = info.setting("fruit:aapl") != "no"
        appleDouble = info.setting("fruit:veto_appledouble") != "no"
        deleteVeto = info.setting("delete veto files") == "yes"
        patterns = Self.parse(info.setting("veto files"))
    }

    var editable: Bool { info.settingsEditable == true }
    var inheritedShares: [String] {
        info.shares.filter { $0.editable && $0.localValue("valid users") == nil }.map(\.name)
    }

    func addPrincipal(_ name: String) {
        var users = unrestricted ? [] : SambaShare.tokens(validUsers)
        if !users.contains(name) { users.append(name) }
        validUsers = users.joined(separator: " ")
        unrestricted = false
    }
    var usesAppleDouble: Bool {
        let mode = info.setting("fruit:resource")
        return mode.isEmpty || mode == "file"
    }
    var appleDoubleConflict: Bool {
        usesAppleDouble && !appleDouble && patterns.contains("._*")
    }
    var missingFruit: Int { info.shares.filter { $0.enabled && $0.directory && !$0.fruit }.count }
    var remainingPresets: [String] { Self.presets.filter { !patterns.contains($0) } }

    private static func parse(_ raw: String) -> [String] {
        raw.split(separator: "/").map(String.init)
    }

    nonisolated static func valid(_ pattern: String) -> Bool {
        !pattern.isEmpty && pattern.utf8.count <= 255 && ![".", ".."].contains(pattern) &&
        pattern == pattern.trimmingCharacters(in: .whitespacesAndNewlines) &&
        pattern.rangeOfCharacter(from: .controlCharacters.union(CharacterSet(charactersIn: "/%\\\"#;"))) == nil
    }

    func addPatterns() {
        let values = Self.parse(input.trimmingCharacters(in: .whitespaces))
        guard !values.isEmpty, values.allSatisfy(Self.valid) else {
            issue = tr("Enter a file name or wildcard pattern without control characters or configuration directives.")
            return
        }
        for item in values where !patterns.contains(item) { patterns.append(item) }
        input = ""
        issue = nil
    }

    private var original: [String:String] {
        var result = info.serverOptions ?? [:]
        result["server min protocol"] = SMBDialect.canonical(info.minimum ?? "SMB2_02")
        result["server max protocol"] = SMBDialect.canonical(info.maximum ?? "SMB3")
        return result
    }

    var changes: [String:String] {
        let before = original
        var fields = ["server min protocol": minimum, "server max protocol": maximum,
                      "server smb encrypt": encryption, "ea support": attributes ? "yes" : "no",
                      "fruit:aapl": apple ? "yes" : "no", "fruit:veto_appledouble": appleDouble ? "yes" : "no",
                      "delete veto files": deleteVeto ? "yes" : "no"]
        let allowed = unrestricted ? [] : SambaShare.tokens(validUsers)
        if allowed != SambaShare.tokens(info.setting("valid users")) {
            fields["valid users"] = allowed.joined(separator: " ")
        }
        if patterns != Self.parse(info.setting("veto files")) {
            fields["veto files"] = patterns.isEmpty ? "" : "/" + patterns.joined(separator: "/") + "/"
        }
        return fields.filter { before[$0.key] != $0.value }
    }

    var warning: String? { validation?.message }

    var validation: FormIssue<Int>? {
        if !editable { return FormIssue(0, tr("The global section is missing, included or complex. Server settings are read-only.")) }
        if !unrestricted && SambaShare.tokens(validUsers).isEmpty {
            return FormIssue(3, tr("Add a user or group, or explicitly allow all users."))
        }
        if let list = changes["valid users"], let issue = info.validUsersIssue(list) { return FormIssue(3, issue) }
        if !SMBDialect.valid(minimum, maximum) { return FormIssue(0, tr("Choose a valid SMB 2 or SMB 3 range.")) }
        if encryption == "required" && !maximum.hasPrefix("SMB3") { return FormIssue(0, tr("Required encryption needs SMB 3 or later.")) }
        if let value = changes["veto files"], value.utf8.count > 4096 || !patterns.allSatisfy(Self.valid) {
            return FormIssue(2, tr("Check the patterns. The complete veto list must fit in 4096 bytes."))
        }
        if !input.isEmpty { return FormIssue(2, tr("Add the pending pattern or clear the field before saving.")) }
        return nil
    }

    func change() throws -> RemoteChange {
        if let warning { throw Failure(warning) }
        let fields = changes
        guard !fields.isEmpty else { throw Failure(tr("No changes to save.")) }
        let before = original
        var lines = fields.keys.sorted().map { key in
            let old = before[key] ?? "", next = fields[key] ?? ""
            let empty = key == "valid users" ? tr("Allow all users") : "—"
            return key + "\n" + (old.isEmpty ? empty : old) + " → " + (next.isEmpty ? empty : next)
        }
        if fields["valid users"] != nil {
            lines.append(tr("This changes access for shares that inherit valid users. New SMB logins may be denied."))
            if !inheritedShares.isEmpty { lines.append(inheritedShares.joined(separator: ", ")) }
        }
        if deleteVeto && (fields["delete veto files"] != nil || fields["veto files"] != nil) {
            lines.append(tr("Deleting a parent folder can also remove files inside vetoed directories."))
        }
        if appleDoubleConflict { lines.append(tr("The ._* pattern still blocks AppleDouble files.")) }
        lines.append(tr("Reconnect SMB clients to use the new settings."))
        return try SambaRequest(action: "settings", revision: info.revision, fields: fields)
            .change(tr("Apply Samba server settings?"), lines.joined(separator: "\n\n"), destructive: true)
    }
}
