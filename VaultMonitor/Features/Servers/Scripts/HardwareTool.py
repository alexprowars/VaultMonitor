"""Read the selected Linux hardware category without installing anything."""
import csv
import io
import json
import os
from pathlib import Path
import platform
import re
import subprocess
import sys
import time

SYS = Path("/sys")
PROC = Path("/proc")


def read(path):
    try:
        return path.read_text(errors="replace").strip()
    except OSError:
        return ""


def number(path):
    value = read(path)
    return int(value) if re.fullmatch(r"-?\d+", value) else None


def output(*args):
    try:
        return subprocess.check_output(args, timeout=5, stderr=subprocess.DEVNULL,
                                       env={"LC_ALL": "C", "PATH": "/usr/sbin:/usr/bin:/bin"}).decode(errors="replace")
    except (OSError, subprocess.SubprocessError):
        return ""


def join(*fields):
    return " · ".join(str(x) for x in fields if x is not None and x != "")


def row(title, value, detail="", depth=0):
    return dict(title=title, value=value, detail=detail, depth=depth)


def cpu():
    info = read(PROC / "cpuinfo")
    model = re.search(r"(?m)^(?:model name|Hardware|Processor)\s*:\s*(.+)", info)
    yield row("CPU", model[1] if model else platform.processor(), platform.machine())
    base = SYS / "devices/system/cpu"
    cores = set()
    for path in base.glob("cpu[0-9]*/topology"):
        core = read(path / "core_id")
        if core:
            cores.add((read(path / "physical_package_id"), core))
    if cores:
        yield row("cores", str(len(cores)))
    yield row("threads", str(os.cpu_count() or "—"))
    for cache in sorted(base.glob("cpu0/cache/index*")):
        yield row("L" + read(cache / "level") + " " + read(cache / "type"), read(cache / "size"),
                  "CPU " + read(cache / "shared_cpu_list"))
    policies = sorted(base.glob("cpufreq/policy*"), key=lambda p: int(p.name[6:]))
    if not policies:
        for i, mhz in enumerate(re.findall(r"(?m)^cpu MHz\s*:\s*([\d.]+)", info)):
            yield row("CPU " + str(i), mhz + " MHz")
    for p in policies:
        def mhz(key):
            freq = number(p / key)
            return "%g MHz" % (freq / 1000) if freq is not None else ""
        low, high = mhz("scaling_min_freq"), mhz("scaling_max_freq")
        yield row("CPU " + (read(p / "affected_cpus") or p.name),
                  join(mhz("scaling_cur_freq"), read(p / "scaling_governor")),
                  join(low + " – " + high if low and high else "", read(p / "scaling_driver"),
                       read(p / "scaling_available_governors")))


def memory():
    total = re.search(r"MemTotal:\s+(\d+)", read(PROC / "meminfo"))
    if total:
        yield row("RAM", "%.2f GiB" % (int(total[1]) / 1048576))
    for record in output("dmidecode", "-t", "16,17").split("\nHandle "):
        fields = dict(p.strip().split(": ", 1) for p in record.splitlines() if p.startswith("\t") and ": " in p.strip())
        if "Error Correction Type" in fields:
            yield row("ECC", fields["Error Correction Type"], fields.get("Location", ""))
        if "Size" in fields:
            def values(*keys):
                return join(*(fields[k] for k in keys if fields.get(k) not in (None, "Unknown", "Not Specified")))
            yield row(values("Locator", "Bank Locator") or "DIMM",
                      join(values("Size", "Type"), values("Configured Memory Speed") or values("Speed")),
                      values("Manufacturer", "Part Number", "Total Width", "Data Width"))
    for mc in sorted(SYS.glob("devices/system/edac/mc/mc[0-9]*")):
        yield row(mc.name, read(mc / "mc_name"), join("CE " + read(mc / "ce_count"), "UE " + read(mc / "ue_count")))


def board():
    base = SYS / "class/dmi/id"
    for label, keys in [("board", ("board_vendor", "board_name", "board_version")),
                        ("system", ("sys_vendor", "product_name", "product_version")),
                        ("BIOS", ("bios_vendor", "bios_version", "bios_date"))]:
        value = join(*(read(base / k) for k in keys))
        if value:
            yield row(label, value)


def measurements(chip, power=False):
    for path in sorted(chip.glob("*_*")):
        m = re.fullmatch(r"(temp|fan|in|power)(\d+)_(input|average)", path.name)
        if not m or power != (m[1] == "power"):
            continue
        key = m[1] + m[2]
        if m[3] == "average" and (not power or number(chip / (key + "_input")) is not None):
            continue
        n = number(path)
        if n is None:
            continue
        scale, unit = {"temp": (1000, "°C"), "fan": (1, "RPM"), "in": (1000, "V"), "power": (1000000, "W")}[m[1]]
        yield row(read(chip / (key + "_label")) or key, "%g %s" % (n / scale, unit),
                  join(read(chip / "name"), chip.name, (chip / "device").resolve().name))


def sensors(power=False):
    for chip in sorted(SYS.glob("class/hwmon/hwmon*")):
        yield from measurements(chip, power)
    if not power:
        for zone in sorted(SYS.glob("class/thermal/thermal_zone*")):
            temperature = number(zone / "temp")
            if temperature is not None:
                yield row(read(zone / "type") or zone.name, "%g °C" % (temperature / 1000), zone.name)
        return
    domains = [(d, number(d / "energy_uj")) for d in SYS.glob("class/powercap/*:*") if d.name.count(":") == 1]
    start = time.monotonic()
    if any(n is not None for _, n in domains):
        time.sleep(0.25)
    for d, first in domains:
        last = number(d / "energy_uj")
        if first is not None and last is not None:
            delta = last - first
            if delta < 0:
                delta += number(d / "max_energy_range_uj") or 0
            if delta >= 0:
                yield row(read(d / "name") or d.name, "%.2f W" % (delta / 1e6 / (time.monotonic() - start)), d.name)


def pci_labels():
    result = {}
    for block in output("lspci", "-D", "-vmm").split("\n\n"):
        fields = dict(x.split(":\t", 1) for x in block.splitlines() if ":\t" in x)
        if fields.get("Slot"):
            result[fields["Slot"]] = join(fields.get("Vendor"), fields.get("Device"))
    return result


def devices(bus):
    labels = pci_labels() if bus == "pci" else {}
    nodes = {}
    for p in (SYS / "bus" / bus / "devices").glob("*"):
        if bus == "pci":
            code = read(p / "vendor") + ":" + read(p / "device")
            title = labels.get(p.name) or code
        else:
            if not read(p / "idVendor"):
                continue
            code = read(p / "idVendor") + ":" + read(p / "idProduct")
            title = join(read(p / "manufacturer"), read(p / "product")) or code
        driver = (p / "driver").resolve().name if (p / "driver").is_symlink() else ""
        nodes[p.resolve()] = row(p.name, title, join(code if title != code else "", driver))
    for path in sorted(nodes):
        yield dict(nodes[path], depth=sum(parent in nodes for parent in path.parents))


def gpu():
    labels = pci_labels()
    seen = set()
    def query(target, keys):
        data = output("nvidia-smi", "--query-" + target + "=" + keys, "--format=csv,noheader")
        return csv.reader(io.StringIO(data), skipinitialspace=True)

    for values in query("gpu", "pci.bus_id,name,temperature.gpu,power.draw,memory.used,memory.total,utilization.gpu"):
        if len(values) != 7:
            continue
        addr, name, temp, watts, used, total, load = values
        addr = addr[-12:].lower()
        seen.add(addr)
        yield row(addr, name, join(temp + " °C" if temp.isdigit() else temp, watts, "VRAM " + used + " / " + total, load))
    if seen:
        for values in query("compute-apps", "gpu_bus_id,pid,process_name,used_memory"):
            if len(values) == 4:
                yield row("PID " + values[1], values[2], join(values[0][-12:].lower(), values[3]), 1)
    drm = set()
    for card in sorted(SYS.glob("class/drm/card*")):
        if not re.fullmatch(r"card\d+", card.name):
            continue
        d = (card / "device").resolve()
        if d.name in seen:
            continue
        drm.add(d.name)
        used, total = number(d / "mem_info_vram_used"), number(d / "mem_info_vram_total")
        vram = "VRAM %.1f / %.1f MiB" % (used / 2**20, total / 2**20) if None not in (used, total) else ""
        driver = (d / "driver").resolve().name if (d / "driver").is_symlink() else ""
        load = number(d / "gpu_busy_percent")
        yield row(card.name, labels.get(d.name) or d.name, join(driver, vram, str(load)+"%" if load is not None else ""))
        for chip in d.glob("hwmon/hwmon*"):
            for metric in list(measurements(chip)) + list(measurements(chip, True)):
                yield dict(metric, depth=1)
    if drm:
        # Only inspect descriptors for DRM clients. Never read arbitrary device files.
        deadline = time.monotonic() + 2
        for pid in PROC.glob("[0-9]*"):
            found = set()
            for fd in (pid / "fd").glob("*"):
                if time.monotonic() > deadline:
                    return
                try:
                    if not os.readlink(fd).startswith("/dev/dri/"):
                        continue
                except OSError:
                    continue
                info = read(pid / "fdinfo" / fd.name)
                slot = re.search(r"(?m)^drm-pdev:\s*(\S+)", info)
                if slot and slot[1] in drm and slot[1] not in found:
                    found.add(slot[1])
                    yield row("PID " + pid.name, read(pid / "comm"), slot[1], 1)


def inventory(section):
    handlers = {"cpu": cpu, "memory": memory, "board": board, "gpu": gpu, "sensors": sensors,
                "power": lambda: sensors(True), "pci": lambda: devices("pci"), "usb": lambda: devices("usb")}
    return list(handlers[section]())


if __name__ == "__main__":
    request = json.load(sys.stdin.buffer)
    if request.get("action") != "inventory":
        raise SystemExit("Invalid hardware request")
    print(json.dumps(inventory(request["section"])))
