"""Use the system Supervisor configuration, never the SSH working directory."""
import subprocess

SUPERVISOR_CONFIG = Path("/etc/supervisor/supervisord.conf")
SUPERVISOR_DIR = SUPERVISOR_CONFIG.parent / "conf.d"


def supervisorctl(*args, check=True, timeout=5):
    try:
        result = subprocess.run(["supervisorctl", "-c", str(SUPERVISOR_CONFIG), *args],
                                stdin=subprocess.DEVNULL, capture_output=True, timeout=timeout)
    except (OSError, subprocess.TimeoutExpired):
        config_require(False, "SUPERVISOR")
    output = result.stdout.decode("utf8", "replace")
    if check and result.returncode:
        if args[0] == "tail":
            config_require(False, "SUPERVISOR_LOG")
        if args[0] in ("start", "stop", "restart"):
            config_require(False, "SUPERVISOR_ACTION")
        config_require(False, "SUPERVISOR")
    if args[0] == "status":
        # A stopped member gives 'status' a nonzero exit even for a successful list.
        config_require(not result.returncode or (result.returncode == 3 and output), "SUPERVISOR")
    return output if args[0] == "tail" else output.strip()


def supervisor_running():
    if not SUPERVISOR_CONFIG.is_file() or not SUPERVISOR_DIR.is_dir() or SUPERVISOR_DIR.resolve() != SUPERVISOR_DIR:
        return False
    try:
        return supervisorctl("pid").isdigit()
    except SystemExit:
        return False


def supervisor_processes(name=None):
    output = supervisorctl("status", *([name] if name else []), check=False)
    rows = []
    for line in output.splitlines():
        fields = line.split(None, 2)
        config_require(len(fields) >= 2 and fields[1] in ("RUNNING", "STARTING", "STOPPING", "STOPPED",
                       "FATAL", "BACKOFF", "EXITED", "UNKNOWN"), "SUPERVISOR")
        detail = fields[2] if len(fields) == 3 else ""
        match = re.fullmatch(r"pid (\d+), uptime (.+)", detail)
        rows.append(dict(id=fields[0], state=fields[1], pid=int(match[1]) if match else None,
                         detail=match[2] if match else detail))
    return rows
