"""Run only inside the throwaway guest created by agent.sh."""
import json
import os
from pathlib import Path
import platform
import secrets
import sqlite3
import subprocess
import sys
import time

if "vaultmonitor.test=1" not in Path("/proc/cmdline").read_text().split() or os.getuid() != 0:
    sys.exit("Requires Integration/agent.sh")

source = Path("VaultMonitor/Features/Agent/Scripts/AgentTool.py").read_bytes()
loader = "import sys; source=sys.stdin.buffer.read(int(sys.argv[1])); exec(compile(source,'AgentTool','exec'))"
payload = Path(".build/agent/payload")
manifest = json.loads((payload / "AgentManifest.json").read_bytes())
arch = {"aarch64": "arm64", "x86_64": "amd64"}[platform.machine()]
image = (payload / f"vaultmonitor-agent-{arch}.gz").read_bytes()
unit = Path("/etc/systemd/system/vaultmonitor-agent.service")
binary = Path("/usr/local/bin/vaultmonitor-agent")
config = Path("/etc/vaultmonitor/agent.json")
store = Path("/var/lib/vaultmonitor-agent/metrics.db")
other = Path("/var/lib/vaultmonitor/vm-jobs/probe")
other.parent.mkdir(parents=True)
other.write_text("unchanged")


def request(action, old=None, expect=None, user=False, **fields):
    req = dict(action=action)
    body = b""
    if old:
        req["stamp"] = old["stamp"]
    if action in ("install", "update"):
        req.update(manifest["images"][arch], version=manifest["version"], arch=arch)
        body = image
    req.update(fields)
    args = ["/usr/bin/python3", "-I", "-c", loader, str(len(source))]
    if user:
        args = ["/usr/bin/sudo", "-u", "vmtest", "--", *args]
    p = subprocess.run(args, input=source + json.dumps(req).encode() + b"\n" + body, capture_output=True)
    if expect:
        assert p.returncode and p.stderr.strip().decode() == "VM_AGENT_" + expect, (action, p.stdout, p.stderr)
    else:
        assert p.returncode == 0, (action, p.stdout, p.stderr)
        result = json.loads(p.stdout)
        print(action, result["state"], result.get("healthy"))
        return result


def rows():
    assert store.exists()
    c = sqlite3.connect("file:" + str(store) + "?mode=ro", uri=True)
    try:
        return c.execute("SELECT COUNT(*) FROM host_samples WHERE mem_total>0 AND cpu_ticks>0").fetchone()[0]
    finally:
        c.close()


def run():
    subprocess.run(["useradd", "-M", "vmtest"], check=True)
    password = secrets.token_urlsafe(24)
    subprocess.run(["chpasswd"], input=("vmtest:" + password + "\n").encode(), check=True)
    empty = request("status")
    assert request("history", hours=1, series="host")["state"] == "absent"
    assert not empty["installed"] and empty["arch"] == arch
    request("install", empty, "IMAGE", sha256="0"*64)
    assert not binary.exists() and not config.exists()
    binary.symlink_to("/usr/bin/true")
    request("install", empty, "CONFLICT")
    binary.unlink()
    running = request("install", empty)
    assert running["healthy"] and running["enabled"] and running["health"]["buffered"] > 0
    assert running["config"]["flushSeconds"] == 300 and rows() == 0
    data = request("history", hours=1, series="host")["history"]
    assert data["points"][-1]["values"][1] > 0 and rows() == 0
    assert request("history", hours=1, series="host", user=True)["state"] == "denied"
    assert request("history", hours=24, series="00000000-0000-0000-0000-000000000001")["history"]["points"] == []
    request("history", expect="INVALID", hours=99, series="host")
    assert request("status", user=True)["healthy"]
    assert Path("/proc/%d" % running["health"]["pid"]).stat().st_uid != 0
    request("stop", empty, "CHANGED")
    stopped = request("stop", running)
    assert not stopped["enabled"] and stopped["state"] == "inactive" and rows() > 0
    assert request("history", hours=720, series="host")["history"]["points"]
    count = rows()
    stopped = request("update", stopped)
    assert stopped["state"] == "inactive" and not stopped["enabled"]
    updated = request("configure", stopped, config=dict(stopped["config"], sampleSeconds=1, flushSeconds=3))
    assert updated["config"]["flushSeconds"] == 3
    running = request("start", updated)
    time.sleep(4)
    poll = request("status")
    assert poll["health"]["lastFlush"] and rows() > count
    running = request("restart", running)
    assert running["health"]["pid"] != poll["health"]["pid"]
    request("update", running, "IMAGE", version="0.0.1")
    # A different version in the unit fails the startup check. The installer
    # must recover the previous executable, unit, configuration and autostart.
    request("update", running, "HEALTH", version="9.9.9")
    restored = request("status")
    assert restored["healthy"] and restored["stamp"] == running["stamp"]
    result = request("update", restored)
    assert result["healthy"] and result["enabled"]
    # Check both password prompts and passwordless sudo inside this guest.
    rule = Path("/etc/sudoers.d/agent-tests")
    rule.write_text("vmtest ALL=(root) /usr/bin/python3\n")
    rule.chmod(0o440)
    request("stop", result, "PERMISSION", user=True)
    result = request("restart", result, user=True, password=password)
    assert result["healthy"] and not result["root"]
    rule.write_text("vmtest ALL=(root) NOPASSWD: /usr/bin/python3\n")
    stopped = request("stop", result, user=True)
    assert not stopped["root"] and not stopped["enabled"]
    empty = request("uninstall", stopped)
    assert not empty["installed"] and not binary.exists() and not unit.exists()
    assert config.exists() and rows() > 0
    running = request("install", empty)
    assert running["config"] == updated["config"] and rows() > 0
    extra = store.parent / "unrelated"
    extra.write_text("unchanged")
    request("uninstall", running, "CONFLICT", deleteHistory=True)
    assert extra.read_text() == "unchanged" and request("status")["healthy"]
    extra.unlink()
    empty = request("uninstall", running, deleteConfig=True, deleteHistory=True)
    assert not empty["installed"] and not config.exists() and not os.path.lexists(store.parent)
    assert not Path("/var/lib/private/vaultmonitor-agent").exists() and other.read_text() == "unchanged"
    running = request("install", empty, user=True)
    assert request("history", hours=168, series="host", user=True)["history"]["points"]
    request("uninstall", running, deleteConfig=True, deleteHistory=True)
    print("AGENT CHECKS PASSED")


try:
    run()
except Exception:
    subprocess.run(["sudo", "-u", "vmtest", "--", "systemctl", "show", "vaultmonitor-agent", "-p", "LoadState"])
    subprocess.run(["journalctl", "--no-pager", "-u", "dbus", "-n", "5"])
    subprocess.run(["systemctl", "status", "vaultmonitor-agent", "--no-pager"])
    subprocess.run(["journalctl", "--no-pager", "-u", "vaultmonitor-agent", "-n", "15"])
    raise
