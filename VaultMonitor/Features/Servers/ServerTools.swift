import Foundation

enum ServerUtility: String, Identifiable, CaseIterable {
    case hardware, reboot, poweroff
    var id: String { rawValue }
    var title: String {
        switch self {
        case .hardware: tr("Hardware")
        case .reboot: tr("Reboot server")
        case .poweroff: tr("Shut down server")
        }
    }
    var icon: String {
        switch self {
        case .hardware: "cpu"
        case .reboot: "arrow.triangle.2.circlepath"
        case .poweroff: "power"
        }
    }
    var powerCommand: String? {
        switch self {
        case .hardware: nil
        case .reboot, .poweroff: "systemctl --no-ask-password --no-block " + rawValue
        }
    }
}

struct HardwareInfo: Decodable, Sendable {
    let board, bios, cpu, architecture, memory: String
    let cpus: Int
    let modules: [String]
    static let command = #"""
    python3 -I - <<'VM_HARDWARE'
    import os, pathlib, re, platform, subprocess, json
    def read(path):
        try: return pathlib.Path(path).read_text(errors="replace").strip()
        except OSError: return ""
    def dmi(*keys):
        return " · ".join(filter(None,[read("/sys/class/dmi/id/"+k) for k in keys]))
    cpu = re.search(r"(?m)^(?:model name|Hardware|Processor)\s*:\s*(.+)",read("/proc/cpuinfo"))
    ram = re.search(r"MemTotal:\s+(\d+)",read("/proc/meminfo"))
    modules = []
    try:
        text = subprocess.check_output(["/usr/sbin/dmidecode","-t","17"],env={"LC_ALL":"C"},stderr=subprocess.DEVNULL,timeout=8).decode(errors="replace")
        for record in text.split("\nMemory Device\n")[1:]:
            fields = dict(p.strip().split(": ",1) for p in record.splitlines() if p.startswith("\t") and ": " in p.strip())
            if fields.get("Size","") in ("","No Module Installed"): continue
            modules.append(" · ".join(fields[k] for k in ["Locator","Size","Type","Configured Memory Speed","Manufacturer","Part Number"] if fields.get(k) and fields[k] != "Unknown"))
    except (OSError,subprocess.SubprocessError): pass
    print(json.dumps(dict(board=dmi("board_vendor","board_name","board_version") or dmi("product_name"),
        bios=dmi("bios_vendor","bios_version","bios_date"),cpu=cpu[1] if cpu else "",architecture=platform.machine(),
        cpus=os.cpu_count() or 0, memory=str(int(ram[1])*1024) if ram else "",modules=modules)))
    VM_HARDWARE
    """#
}
