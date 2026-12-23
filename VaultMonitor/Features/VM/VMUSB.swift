import Foundation

struct VMUSBDevice: Decodable, Identifiable, Sendable {
    let id, token, name, port, code, family, speed: String
    let owner, ownerName, reason: String
    let live, saved, managed, input, hasSerial: Bool

    var symbol: String {
        switch family {
        case "storage": "externaldrive"
        case "input": "keyboard"
        case "network": "network"
        case "audio": "headphones"
        case "video": "video"
        default: "cable.connector"
        }
    }

    var description: String {
        [port.isEmpty ? "" : "USB " + port, code, speed.isEmpty ? "" : speed + " " + tr("Mbit/s")]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    func status(for guest: VMGuest) -> String {
        if owner != guest.id && !owner.isEmpty { return tr("In use by") + " " + ownerName }
        switch reason {
        case "missing": return tr("Not present")
        case "replug": return tr("Reconnect device")
        case "storage": return tr("Disk in use on host")
        case "network": return tr("Active network adapter")
        case "external": return tr("Managed externally")
        case "conflict": return tr("Conflicting assignments")
        case "": break
        default: return tr("Unavailable")
        }
        if live && saved { return tr("Connected · Auto") }
        if live { return tr("Connected") }
        if saved { return tr("At VM start") }
        return tr("Available")
    }

    func actions(for guest: VMGuest) -> [VMUSBRequest.Operation] {
        guard managed, guest.persistent, guest.running || guest.off, owner.isEmpty || owner == guest.id else { return [] }
        var actions: [VMUSBRequest.Operation] = []
        let available = guest.usbReady == true && reason.isEmpty
        if guest.running {
            if live { actions.append(.detachUSB) }
            else if available { actions.append(.attachUSB) }
        }
        if saved { actions.append(.forgetUSB) }
        else if available { actions.append(.rememberUSB) }
        return actions
    }
}

struct VMUSBRequest: Encodable, Sendable {
    enum Operation: String, Encodable, Sendable {
        case attachUSB, detachUSB, rememberUSB, forgetUSB, enableUSB

        var symbol: String {
            switch self {
            case .attachUSB, .enableUSB: "cable.connector"
            case .detachUSB: "eject"
            case .rememberUSB: "power.circle"
            case .forgetUSB: "power.circle.fill"
            }
        }

        var title: String {
            switch self {
            case .attachUSB: tr("Connect USB")
            case .detachUSB: tr("Disconnect USB")
            case .rememberUSB: tr("Connect at startup")
            case .forgetUSB: tr("Remove auto-connect")
            case .enableUSB: tr("Enable USB 3.0")
            }
        }
    }

    let op: Operation
    let id, stamp, ref, token: String

    init(_ op: Operation, guest: VMGuest, device: VMUSBDevice? = nil) {
        self.op = op
        id = guest.id
        stamp = guest.stamp
        ref = device?.id ?? ""
        token = device?.token ?? ""
    }

    func change(for guest: VMGuest, device: VMUSBDevice? = nil) throws -> RemoteChange {
        guard id == guest.id, stamp == guest.stamp else {
            throw Failure(tr("The VM or one of its resources changed. Refresh and retry."))
        }
        var detail = [guest.name]
        if op == .enableUSB {
            guard guest.off, guest.persistent, guest.usbReady == false else { throw Failure(tr("Invalid operation.")) }
            detail.append(tr("Add a virtual xHCI controller to this VM. The guest needs USB 3.0 drivers."))
        } else {
            guard let device, device.id == ref, device.token == token, device.actions(for: guest).contains(op) else {
                throw Failure(tr("The USB device or its assignment changed. Refresh and retry."))
            }
            detail += [device.name, device.description]
            switch op {
            case .attachUSB:
                detail.append(tr("The VM will take control of this device until disconnection or shutdown."))
            case .detachUSB:
                detail.append(tr("Finish transfers and safely eject any storage inside the VM first."))
                if device.saved { detail.append(tr("Auto-connect will stay enabled.")) }
            case .rememberUSB:
                detail.append(tr("Reserve this device for the selected VM and connect it when VaultMonitor starts the VM."))
                if !device.hasSerial {
                    detail.append(tr("No serial number. An identical device on this port could be connected instead."))
                }
            case .forgetUSB:
                detail.append(device.live ? tr("The current USB connection will stay active.") :
                                tr("This VM will no longer reserve the device."))
            case .enableUSB: break
            }
            if op == .attachUSB || op == .rememberUSB {
                detail.append(tr("The host loses access to all functions of the device while it is connected to the VM."))
                if device.input { detail.append(tr("Make sure the host has another keyboard or pointing device.")) }
                if device.family == "storage" {
                    detail.append(tr("The guest can overwrite the entire drive. Unmount all host volumes before connecting."))
                }
            }
        }
        return try RemoteChange(title: op.title + "?", detail: detail.joined(separator: "\n"), command: RemoteTool.python(.vm),
                                destructive: op == .detachUSB || ((op == .attachUSB || op == .rememberUSB) &&
                                    (device?.family == "storage" || device?.input == true)),
                                input: JSONEncoder().encode(self))
    }

    static func startMessage(_ output: String) -> String? {
        guard let result = try? JSONDecoder().decode([String: Int].self, from: Data(output.utf8)),
              let skipped = result["usbSkipped"], skipped > 0 else { return nil }
        return tr("The VM started. Some USB devices could not be connected. Check the USB tab.")
    }
}
