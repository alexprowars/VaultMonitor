"""Inspect Supervisor and operate on a single, previously observed process."""
import sys


def supervisor_request(req):
    action = req["action"]
    if action == "list":
        return supervisor_processes()
    name = req["id"]
    # Never accept 'all', a group wildcard, an option or a second process name.
    config_require(name != "all" and re.fullmatch(r"[a-zA-Z0-9_][a-zA-Z0-9_@.-]*(?::[a-zA-Z0-9_][a-zA-Z0-9_@.-]*)?", name),
                   "SUPERVISOR_TARGET")
    rows = [row for row in supervisor_processes() if row["id"] == name]
    config_require(len(rows) == 1, "SUPERVISOR_CHANGED")
    row = rows[0]
    if action == "logs":
        channel = req["channel"]
        config_require(channel in ("stdout", "stderr"), "SUPERVISOR_TARGET")
        return supervisorctl("tail", "-16384", name, channel)
    config_require(row["state"] == req["state"] and row["pid"] == req.get("pid"), "SUPERVISOR_CHANGED")
    stopped = row["state"] in ("STOPPED", "EXITED", "FATAL")
    running = row["state"] == "RUNNING" and row["pid"]
    config_require((action == "start" and stopped) or (action in ("stop", "restart") and running), "SUPERVISOR_TARGET")
    supervisorctl(action, name, timeout=120)
    current = supervisor_processes(name)
    config_require(len(current) == 1 and current[0]["id"] == name and
                   current[0]["state"] == ("STOPPED" if action == "stop" else "RUNNING"), "SUPERVISOR_ACTION")


if __name__ == "__main__":
    try:
        answer = supervisor_request(json.load(sys.stdin))
        if answer is not None:
            print(json.dumps(answer))
    except (ValueError, KeyError, TypeError):
        config_require(False, "SUPERVISOR_TARGET")
