"""VaultMonitor Agent lifecycle. Only the app's fixed paths and service are managed."""
import fcntl
import gzip
import hashlib
import io
import json
import os
from pathlib import Path
import platform
import re
import shutil
import socket
import stat
import subprocess
import sys
import tempfile
import time

NAME = "vaultmonitor-agent"
SERVICE = NAME + ".service"
BINARY = Path("/usr/local/bin") / NAME
UNIT = Path("/etc/systemd/system") / SERVICE
CONFIG = Path("/etc/vaultmonitor/agent.json")
RUNTIME = Path("/run") / NAME
STATE = Path("/var/lib") / NAME
PRIVATE = STATE.parent / "private" / NAME
LOCK = Path("/run/vaultmonitor-agent.lock")
DEFAULT = dict(format="vaultmonitor-agent-v1", sampleSeconds=5, flushSeconds=300, retentionDays=30)
ARCH = {"x86_64": "amd64", "amd64": "amd64", "aarch64": "arm64", "arm64": "arm64"}.get(platform.machine(), "")
LIMIT = 16 * 1024 * 1024
ENV = dict(PATH="/usr/sbin:/usr/bin:/sbin:/bin", LC_ALL="C", SYSTEMD_COLORS="0", SYSTEMD_PAGER="")
HEADER = re.compile(r"# VaultMonitor Agent ([0-9]+\.[0-9]+\.[0-9]+) ([a-f0-9]{64})\n")
ACTIONS = ("install", "update", "start", "stop", "restart", "configure", "uninstall")


def require(ok, code="INVALID"):
    if not ok:
        raise ValueError("VM_AGENT_" + code)


def unit_file(version, digest):
    return f"""# VaultMonitor Agent {version} {digest}
[Unit]
Description=VaultMonitor Agent
After=local-fs.target
StartLimitIntervalSec=60
StartLimitBurst=3

[Service]
Type=exec
ExecStart=/usr/local/bin/vaultmonitor-agent
DynamicUser=yes
User=vaultmonitor-agent
StateDirectory=vaultmonitor-agent
StateDirectoryMode=0700
RuntimeDirectory=vaultmonitor-agent
RuntimeDirectoryMode=0755
UMask=0077
Restart=on-failure
RestartSec=5
TimeoutStopSec=30
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateDevices=yes
PrivateTmp=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectControlGroups=yes
RestrictAddressFamilies=AF_UNIX
CapabilityBoundingSet=
Nice=10

[Install]
WantedBy=multi-user.target
""".encode()


def control(*args, check=True):
    result = subprocess.run(["/usr/bin/systemctl", "--no-ask-password", *args], env=ENV, timeout=45,
                            stdin=subprocess.DEVNULL, capture_output=True, text=True)
    require(not check or result.returncode == 0, "SYSTEMD")
    return result.stdout


def properties():
    keys = "LoadState,ActiveState,MainPID,UnitFileState,FragmentPath,DropInPaths"
    text = control("show", "--property=" + keys, SERVICE, check=False)
    props = dict(line.split("=", 1) for line in text.splitlines() if "=" in line)
    require("LoadState" in props, "SYSTEMD")
    return props


def owned(path, limit=LIMIT):
    if not os.path.lexists(path):
        return None
    s = path.lstat()
    require(stat.S_ISREG(s.st_mode) and not s.st_mode & 0o022 and s.st_uid == 0 and
            s.st_nlink == 1 and s.st_size <= limit, "CONFLICT")
    return path.read_bytes()


def settings(data):
    require(isinstance(data, dict) and data.get("format") == DEFAULT["format"], "CONFIG")
    for key, lo, hi in (("sampleSeconds", 1, 60), ("flushSeconds", 1, 3600), ("retentionDays", 1, 365)):
        require(type(data.get(key)) is int and lo <= data[key] <= hi, "CONFIG")
    require(data["sampleSeconds"] <= data["flushSeconds"], "CONFIG")
    uid = data.get("readerUID", 0)
    require(type(uid) is int and 0 <= uid < 2**32-1, "CONFIG")
    return data


def heartbeat(props, version):
    if props.get("ActiveState") != "active":
        return None
    try:
        # Never follow a service-writable symlink when inspecting as root.
        path = RUNTIME / "status.json"
        if RUNTIME.is_symlink() or not stat.S_ISREG(path.lstat().st_mode):
            return None
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        with os.fdopen(fd, "rb") as f:
            data = json.loads(f.read(2048))
        if (str(data["pid"]) == props["MainPID"] and data["version"] == version
                and all(type(data[k]) is int for k in ("started", "lastSample", "lastFlush", "buffered",
                                                       "databaseBytes", "writeBytes", "dropped"))):
            return data
    except (OSError, KeyError, ValueError, TypeError):
        pass
    return None


def inspect():
    require(ARCH and sys.platform == "linux" and Path("/run/systemd/system").is_dir()
            and Path("/usr/bin/systemctl").is_file(), "UNSUPPORTED")
    props = properties()
    unit = owned(UNIT, 32768)
    config = owned(CONFIG, 16384)
    try:
        cfg = settings(json.loads(config)) if config is not None else DEFAULT
    except ValueError:
        raise ValueError("VM_AGENT_CONFIG") from None
    installed = unit is not None
    version = digest = ""
    if installed:
        match = HEADER.match(unit.decode())
        require(match and unit == unit_file(*match.groups()), "CONFLICT")
        version, digest = match.groups()
        require(props.get("FragmentPath") == str(UNIT) and not props.get("DropInPaths")
                and BINARY.is_file() and not BINARY.is_symlink() and config, "CONFLICT")
    else:
        require(props["LoadState"] == "not-found" and not props.get("DropInPaths")
                and not os.path.lexists(BINARY), "CONFLICT")
    state = props.get("ActiveState", "unknown") if installed else "absent"
    enabled = props.get("UnitFileState") == "enabled"
    now = int(time.time())
    health = heartbeat(props, version)
    token = hashlib.sha256((unit or b"") + (config or b"") + f"{state}/{enabled}/{ARCH}".encode()).hexdigest()
    return dict(arch=ARCH, installed=installed, enabled=enabled, version=version, digest=digest,
                state=state, stamp=token, now=now, health=health, config=cfg, root=os.geteuid() == 0,
                canSudo=bool(shutil.which("sudo", path=ENV["PATH"])),
                healthy=bool(health and -5 <= now-health["lastSample"] <= 3*cfg["sampleSeconds"]+5
                             and not health.get("fault")))


def trusted_dir(path, create=False):
    for directory in [*reversed(path.parents), path]:
        if create and not os.path.lexists(directory):
            directory.mkdir(mode=0o755)
            directory.chmod(0o755)
        st = directory.lstat()
        require(stat.S_ISDIR(st.st_mode) and st.st_uid == 0 and not st.st_mode & 0o022, "CONFLICT")


def replace(path, data, mode):
    if data is None:
        path.unlink(missing_ok=True)
        return
    with tempfile.NamedTemporaryFile(dir=path.parent, prefix=".vaultmonitor-", delete=False) as f:
        try:
            f.write(data)
            f.flush()
            os.fchmod(f.fileno(), mode)
            os.fsync(f.fileno())
            os.replace(f.name, path)
        finally:
            Path(f.name).unlink(missing_ok=True)


def validate_image(request, payload):
    version, digest = request["version"], request["sha256"]
    require(re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version) and request["arch"] == ARCH, "IMAGE")
    require(0 < len(payload) == request["size"] <= LIMIT, "IMAGE")
    with gzip.GzipFile(fileobj=io.BytesIO(payload)) as f:
        raw = f.read(LIMIT+1)
    require(64 <= len(raw) <= LIMIT and hashlib.sha256(raw).hexdigest() == digest and
            raw[:6] == b"\x7fELF\x02\x01" and int.from_bytes(raw[18:20], "little") ==
            {"amd64": 62, "arm64": 183}[ARCH], "IMAGE")
    return raw, unit_file(version, digest)


def check_state_path():
    # systemd's DynamicUser state directory is a link to this private directory.
    if os.path.lexists(STATE):
        require(STATE.is_symlink() and STATE.resolve() == PRIVATE, "CONFLICT")
    if os.path.lexists(PRIVATE):
        trusted_dir(PRIVATE.parent)
        require(STATE.is_symlink() and stat.S_ISDIR(PRIVATE.lstat().st_mode), "CONFLICT")


def history_files():
    check_state_path()
    if not PRIVATE.is_dir():
        return []
    allowed = {"metrics.db", "metrics.db-shm", "metrics.db-wal", "metrics.db-journal"}
    files = list(PRIVATE.iterdir())
    require(all(p.name in allowed and stat.S_ISREG(p.lstat().st_mode) for p in files), "CONFLICT")
    return files


def clear_history():
    for path in history_files():
        path.unlink()
    if PRIVATE.is_dir():
        PRIVATE.rmdir()
    if STATE.is_symlink():
        STATE.unlink()


def wait_ready(version, sample_seconds):
    for _ in range(40):
        props = properties()
        health = heartbeat(props, version)
        if health and not health.get("fault") and abs(time.time()-health["lastSample"]) <= sample_seconds+5:
            return
        time.sleep(0.25)
    raise ValueError("VM_AGENT_HEALTH")


def stopped():
    control("stop", SERVICE)
    props = properties()
    require(props.get("MainPID") == "0" and props.get("ActiveState") == "inactive", "SYSTEMD")


def start(version, cfg):
    control("reset-failed", SERVICE, check=False)
    control("start", SERVICE)
    wait_ready(version, cfg["sampleSeconds"])


def save_config(cfg):
    replace(CONFIG, (json.dumps(cfg, sort_keys=True) + "\n").encode(), 0o644)


def deploy(request, files, old, was_running):
    action = request["action"]
    previous_binary = owned(BINARY)
    previous_unit = owned(UNIT)
    previous_config = owned(CONFIG)
    version = old["version"]
    cfg = dict(old["config"])
    reader_uid = cfg.get("readerUID", int(os.environ.get("SUDO_UID", "0")))
    if action == "configure":
        cfg = settings({key: request["config"][key] for key in DEFAULT})
    else:
        image, unit = files
        new_version = request["version"]
        if action == "update":
            require(tuple(map(int, new_version.split("."))) >= tuple(map(int, version.split("."))), "IMAGE")
        version = new_version
    if was_running:
        stopped()
    try:
        if action == "configure" or previous_config is None or "readerUID" not in cfg:
            cfg["readerUID"] = reader_uid
            save_config(cfg)
        if action != "configure":
            replace(BINARY, image, 0o755)
            replace(UNIT, unit, 0o644)
            control("daemon-reload")
        if action == "install":
            control("enable", SERVICE)
        if was_running or action == "install":
            start(version, cfg)
        return inspect()
    except Exception:
        try:
            if action == "install":
                control("disable", "--now", SERVICE, check=False)
            elif was_running:
                control("stop", SERVICE, check=False)
            if action != "configure":
                replace(UNIT, previous_unit, 0o644)
                replace(BINARY, previous_binary, 0o755)
            replace(CONFIG, previous_config, 0o644)
            if action != "configure":
                control("reset-failed", SERVICE, check=False)
                control("daemon-reload")
            if was_running:
                start(old["version"], old["config"])
        except Exception:
            raise ValueError("VM_AGENT_ROLLBACK") from None
        raise


def change(request, payload):
    action = request["action"]
    require(action in ACTIONS)
    require(os.geteuid() == 0, "PERMISSION")
    old = inspect()
    require(request["stamp"] == old["stamp"] and old["installed"] == (action != "install")
            and old["state"] in ("absent", "active", "inactive", "failed"), "CHANGED")
    files = validate_image(request, payload) if action in ("install", "update") else None
    trusted_dir(UNIT.parent)
    trusted_dir(BINARY.parent, create=action == "install")
    trusted_dir(CONFIG.parent, create=action == "install")
    check_state_path()
    if old["installed"]:
        require(hashlib.sha256(owned(BINARY)).hexdigest() == old["digest"], "CONFLICT")
    else:
        require(not os.path.lexists(RUNTIME), "CONFLICT")
        history_files()
    running = old["state"] == "active"
    if action in ("install", "update", "configure"):
        return deploy(request, files, old, running)
    if action in ("start", "restart"):
        if action == "restart" and running:
            stopped()
        control("enable", SERVICE)
        start(old["version"], old["config"])
    else:
        if action == "uninstall" and request.get("deleteHistory") is True:
            history_files()
        stopped()
        control("disable", SERVICE)
        if action == "uninstall":
            if request.get("deleteHistory") is True:
                clear_history()
            UNIT.unlink()
            BINARY.unlink()
            if request.get("deleteConfig") is True:
                CONFIG.unlink()
                if not any(CONFIG.parent.iterdir()):
                    CONFIG.parent.rmdir()
            control("daemon-reload")
    return inspect()


def elevate(request, payload):
    # The optional password only goes to sudo's validation stdin. Never let
    # a retry read the script or let a NOPASSWD rule feed it to Python.
    password = request.pop("password", "")
    require(Path("/usr/bin/sudo").is_file() and isinstance(password, str)
            and not any(c in password for c in "\r\n\0"), "PERMISSION")
    if password:
        result = subprocess.run(["/usr/bin/sudo", "-S", "-p", "", "-v"], env=ENV, timeout=30,
                                input=password.encode() + b"\n", capture_output=True)
        require(result.returncode == 0, "PERMISSION")
    loader = ("import sys; source=sys.stdin.buffer.read(int(sys.argv[1])); "
              "exec(compile(source,'AgentTool','exec'))")
    body = source + json.dumps(request).encode() + b"\n" + payload
    result = subprocess.run(["/usr/bin/sudo", "-n", "--", "/usr/bin/python3", "-I", "-c",
                             loader, str(len(source))], input=body, env=ENV, timeout=150, capture_output=True)
    if result.returncode:
        reason = result.stderr.decode(errors="replace").strip()
        require(re.fullmatch("VM_AGENT_[A-Z]+", reason), "PERMISSION")
        raise ValueError(reason)
    status = json.loads(result.stdout)
    status.update(root=False, canSudo=True)
    return status


def history(request):
    hours, series = request.get("hours"), request.get("series")
    require(type(hours) is int and hours in (1, 24, 168, 720))
    require(isinstance(series, str) and (series == "host" or re.fullmatch(
        r"[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}", series)))
    status = inspect()
    result = dict(state=status["state"], version=status["version"], series=series, hours=hours,
                  retention=status["config"]["retentionDays"], vmStatus=(status["health"] or {}).get("vmStatus"))
    if not status["installed"]:
        return result
    if tuple(map(int, status["version"].split("."))) < (1, 1, 0):
        return dict(result, state="upgrade")
    query = json.dumps(dict(series=series, hours=hours)).encode() + b"\n"
    if status["state"] == "active":
        if os.geteuid() not in (0, status["config"].get("readerUID", 0)):
            return dict(result, state="denied")
        try:
            with socket.socket(socket.AF_UNIX) as sock:
                sock.settimeout(10)
                require(not RUNTIME.is_symlink() and stat.S_ISSOCK((RUNTIME / "history.sock").lstat().st_mode), "HEALTH")
                sock.connect(str(RUNTIME / "history.sock"))
                sock.sendall(query)
                with sock.makefile("rb") as stream:
                    data = stream.readline(512*1024)
        except OSError:
            raise ValueError("VM_AGENT_HEALTH") from None
    elif status["state"] in ("inactive", "failed"):
        if os.geteuid() != 0:
            return dict(result, state="denied")
        trusted_dir(BINARY.parent)
        require(hashlib.sha256(owned(BINARY)).hexdigest() == status["digest"], "CONFLICT")
        files = history_files()
        if PRIVATE / "metrics.db" not in files:
            return result
        # A stopped, cleanly closed database is safe to open immutable.
        require(not any(p.name.endswith(("-wal", "-journal")) and p.stat().st_size for p in files), "HEALTH")
        response = subprocess.run([str(BINARY), "--read-history"], input=query,
                                  env=ENV, capture_output=True, timeout=10)
        require(response.returncode == 0, "HEALTH")
        data = response.stdout
    else:
        return result
    require(data, "HEALTH")
    return dict(result, history=json.loads(data))


def main():
    line = sys.stdin.buffer.readline(16384)
    require(line.endswith(b"\n"))
    request = json.loads(line)
    if request["action"] == "status":
        return inspect()
    if request["action"] == "history":
        return history(request)
    require(request["action"] in ACTIONS)
    payload = sys.stdin.buffer.read(LIMIT+1) if request["action"] in ("install", "update") else b""
    if os.geteuid() != 0:
        return elevate(request, payload)
    fd = os.open(LOCK, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    with os.fdopen(fd, "rb"):
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise ValueError("VM_AGENT_BUSY") from None
        return change(request, payload)


if __name__ == "__main__":
    try:
        print(json.dumps(main()))
    except subprocess.TimeoutExpired:
        sys.exit("VM_AGENT_TIMEOUT")
    except PermissionError:
        sys.exit("VM_AGENT_PERMISSION")
    except (gzip.BadGzipFile, EOFError):
        sys.exit("VM_AGENT_IMAGE")
    except Exception as error:
        reason = str(error)
        sys.exit(reason if re.fullmatch("VM_AGENT_[A-Z]+", reason) else "VM_AGENT_INVALID")
