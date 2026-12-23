import Foundation

private typealias Object = [String: Any]

private func number(_ item: Any?) -> Double? {
    guard let value = (item as? NSNumber)?.doubleValue ?? (item as? String).flatMap(Double.init),
          value.isFinite, value >= 0 else { return nil }
    return value
}

struct DiskRecord: Identifiable, Sendable, Equatable {
    let id, name, device, type, filesystem, model: String
    let size: Double?
    let depth: Int
    let mounts: [String]
    var uuid: String = ""

    static let command = "LC_ALL=C lsblk --json --bytes -o NAME,KNAME,TYPE,SIZE,FSTYPE,MOUNTPOINTS,MODEL,UUID"

    static func parse(_ output: String) throws -> [Self] {
        let data = try JSONSerialization.jsonObject(with: Data(output.utf8)) as? Object
        guard let roots = data?["blockdevices"] as? [Object] else { throw Failure(tr("Could not read the lsblk output.")) }
        var result: [Self] = []
        func visit(_ nodes: [Object], parent: String, depth: Int) {
            for node in nodes {
                guard let name = node["name"] as? String, let device = node["kname"] as? String else { continue }
                let path = parent + "/" + device
                let mounts = (node["mountpoints"] as? [Any] ?? []).compactMap { $0 as? String }
                result.append(Self(id: path, name: name, device: device, type: node["type"] as? String ?? "",
                                   filesystem: node["fstype"] as? String ?? "", model: node["model"] as? String ?? "",
                                   size: number(node["size"]), depth: depth, mounts: mounts, uuid: node["uuid"] as? String ?? ""))
                if let children = node["children"] as? [Object] { visit(children, parent: path, depth: depth + 1) }
            }
        }
        visit(roots, parent: "", depth: 0)
        return result
    }

    func smartCommand() throws -> String {
        guard type == "disk", device.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9_.-]{0,80}/) != nil else {
            throw Failure(tr("Select a physical disk."))
        }
        // smartctl reports health warnings through its exit status even with a valid JSON report.
        return #"""
        export LC_ALL=C
        tool=$(command -v smartctl || printf '%s' /usr/sbin/smartctl)
        [ -x "$tool" ] || { echo 'VAULTMONITOR_SMARTCTL' >&2; exit 1; }
        report=$("$tool" -j -a /dev/\#(device))
        [ -n "$report" ] || { echo 'VAULTMONITOR_SMART' >&2; exit 1; }
        printf '%s\n' "$report"
        """#
    }
}

struct MountRecord: Identifiable, Sendable {
    let id, target, source, filesystem: String
    let size, used, available: Double?

    static let command = "LC_ALL=C findmnt --json --list --bytes -o TARGET,SOURCE,FSTYPE,SIZE,USED,AVAIL"
    static func parse(_ output: String) throws -> [Self] {
        let data = try JSONSerialization.jsonObject(with: Data(output.utf8)) as? Object
        guard let mounts = data?["filesystems"] as? [Object] else { throw Failure(tr("Could not read the findmnt output.")) }
        var occurrences: [String: Int] = [:]
        return mounts.compactMap { node -> Self? in
            guard let target = node["target"] as? String, let source = node["source"] as? String else { return nil }
            let filesystem = node["fstype"] as? String ?? ""
            let key = [target, source, filesystem].joined(separator: "\0")
            occurrences[key, default: 0] += 1
            return Self(id: key + "\0" + String(occurrences[key, default: 0]), target: target, source: source, filesystem: filesystem,
                        size: number(node["size"]), used: number(node["used"]), available: number(node["avail"]))
        }
    }
}

struct SMARTReport: Sendable {
    let passed: Bool?
    let fields: [(String, String)]
    let messages: String

    init(_ output: String) throws {
        guard let data = try JSONSerialization.jsonObject(with: Data(output.utf8)) as? Object else {
            throw Failure(tr("Could not retrieve SMART data for this device."))
        }
        passed = (data["smart_status"] as? Object)?["passed"] as? Bool
        let info = data["smartctl"] as? Object
        messages = (info?["messages"] as? [Object] ?? []).compactMap { $0["string"] as? String }.joined(separator: "\n")
        var rows: [(String, String)] = []
        func append(_ key: String, _ value: Any?, suffix: String = "") {
            if let text = value as? String { rows.append((key, text + suffix)) }
            else if let value = number(value) { rows.append((key, value.formatted(.number.locale(Localization.shared.selection.locale)) + suffix)) }
        }
        append(tr("Model"), data["model_name"])
        append(tr("Firmware"), data["firmware_version"])
        append(tr("Temperature"), (data["temperature"] as? Object)?["current"], suffix: " °C")
        append(tr("Power-on time"), (data["power_on_time"] as? Object)?["hours"], suffix: tr(" h"))
        append(tr("Power cycles"), data["power_cycle_count"])
        if let nvme = data["nvme_smart_health_information_log"] as? Object {
            append(tr("Wear"), nvme["percentage_used"], suffix: " %")
            append(tr("Spare capacity"), nvme["available_spare"], suffix: " %")
            append(tr("Media errors"), nvme["media_errors"])
            append(tr("Unsafe shutdowns"), nvme["unsafe_shutdowns"])
        }
        if let attributes = (data["ata_smart_attributes"] as? Object)?["table"] as? [Object] {
            for attribute in attributes {
                guard let key = attribute["name"] as? String, let raw = attribute["raw"] as? Object else { continue }
                append(key, raw["string"] ?? raw["value"])
            }
        }
        if passed == nil && rows.isEmpty {
            throw Failure(messages.isEmpty ? tr("SMART is unavailable. Check device support and SSH user permissions.") : messages)
        }
        fields = rows
    }
}
