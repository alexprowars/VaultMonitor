import Foundation

struct PartitionRequest: Encodable {
    let device, uuid, filesystem, path: String
    let unmount, readOnly: Bool
    var method = "temporary"
    static func allowed(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        return path.hasPrefix("/") && !path.hasSuffix("/") && !path.contains("//") && !parts.isEmpty &&
            !parts.contains(".") && !parts.contains("..") && path.rangeOfCharacter(from: .controlCharacters) == nil &&
            !["boot","sys","opt","usr","proc","root","bin","etc","dev","sbin","lib","lib64"].contains(String(parts[0])) &&
            !["/var","/home","/srv","/run","/tmp","/media","/mnt","/var/lib","/var/log","/var/tmp","/var/cache","/run/user"].contains(path)
    }
    func change() throws -> RemoteChange {
        guard !uuid.isEmpty, Self.allowed(path), device.wholeMatch(of: /[a-zA-Z0-9][a-zA-Z0-9_.-]{0,80}/) != nil else {
            throw Failure(tr("Choose an empty mount point outside system directories."))
        }
        let description = method == "temporary" ? "" : "\nsystemd · ." + method + "\n" + tr("Unit files will be created and started. Enable autostart separately.")
        let note = unmount ? tr("Open files can prevent unmounting. No forced unmount will be attempted.") :
            (readOnly ? tr("Read only") : tr("Read and write")) + " · nosuid, nodev"
        return try RemoteChange(title: unmount ? tr("Unmount partition?") : tr("Mount partition?"),
            detail: "/dev/" + device + " · " + filesystem + "\n" + path + "\n" + note + description,
            command: RemoteTool.python(.partition), destructive: unmount || !readOnly, input: JSONEncoder().encode(self))
    }
}
