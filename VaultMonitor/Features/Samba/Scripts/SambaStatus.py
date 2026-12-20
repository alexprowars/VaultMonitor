"""Read a live smbd snapshot or close one revalidated tree connection."""
import collections
import json
import os
import re
import subprocess
import sys

ENV = dict(PATH="/usr/sbin:/usr/bin:/sbin:/bin", LC_ALL="C.UTF-8")


def command(*args):
    try:
        result = subprocess.run(args, stdin=subprocess.DEVNULL, capture_output=True, timeout=10, env=ENV)
    except FileNotFoundError:
        sys.exit("VM_SMB_MISSING")
    except subprocess.TimeoutExpired:
        sys.exit("VM_SMB_TIMEOUT")
    if result.returncode:
        sys.exit("VM_SMB_PERMISSION" if os.geteuid() else "VM_SMB_STATUS")
    return result.stdout


def address(session):
    channels = session.get("channels") or {}
    first = next(iter(channels.values()), {})
    remote = first.get("remote_address") or session.get("hostname") or ""
    if remote.startswith(("ipv4:", "ipv6:")):
        return remote.split(":", 1)[1].rsplit(":", 1)[0].strip("[]")
    return remote


def security(value):
    if not isinstance(value, dict):
        return dict(degree="", cipher="")
    return dict(degree=value.get("degree") or "", cipher=value.get("cipher") or "")


def server_key(entry):
    server = entry.get("server_id") or {}
    return str(server.get("pid", "")), str(server.get("unique_id", ""))


def smb_connections(snapshot, paths):
    sessions = {str(s.get("session_id", k)): s for k, s in snapshot["sessions"].items()}
    trees = list(snapshot["tcons"].values())
    targets = collections.Counter((server_key(t)[0], t["service"].casefold()) for t in trees)
    connected = {str(t["session_id"]) for t in trees}
    trees.extend(dict(session_id=sid) for sid in sessions if sid not in connected)
    # Open-file records identify a process and a directory, not an SMB tree.
    # Do not assign files to a particular login when that mapping is ambiguous.
    by_server = collections.defaultdict(list)
    rows = []
    for tree in trees:
        sid = str(tree["session_id"])
        session = sessions.get(sid, {})
        share = tree.get("service", "")
        tid = str(tree.get("tcon_id", ""))
        pid, unique = server_key(tree if share else session)
        since = tree.get("connected_at") or session.get("creation_time") or ""
        client = tree.get("machine") or session.get("remote_machine") or ""
        login = session.get("username") or ""
        identifier = json.dumps([pid, unique, sid, tid, since, client, login, share], separators=(",", ":"))
        # smbcontrol <pid> close-share affects every connection to this share
        # on that process. Require one live, unambiguous target and never use '*'.
        allowed = bool(session and since and pid.isdecimal() and int(pid) > 1 and
                       unique.isdecimal() and int(unique) > 0 and sid.isdecimal() and tid.isdecimal() and
                       re.fullmatch(r"[\w .@$-]{1,80}", share) and not share.startswith("-") and
                       share.casefold() not in ("ipc$", "admin$", "print$", "printers") and
                       targets[pid, share.casefold()] == 1)
        row = dict(id=identifier, session=sid, tree=tid, pid=pid, client=client, address=address(session),
                   user=login, group=session.get("groupname") or "", share=share, since=since,
                   dialect=session.get("session_dialect") or "",
                   encryption=security(tree.get("encryption") or session.get("encryption")),
                   signing=security(tree.get("signing") or session.get("signing")),
                   files=[], locks=[], incomplete=False, canDisconnect=allowed)
        rows.append(row)
        if share:
            by_server[pid, unique].append(row)

    def attach(item, path, key, label):
        candidates = by_server.get(server_key(item), [])
        matches = [r for r in candidates if path and paths.get(r["share"]) == path]
        if len(matches) != 1:
            for row in matches or candidates:
                row["incomplete"] = True
            return
        row = matches[0]
        if len(row[key]) >= 100:
            row["incomplete"] = True
        else:
            row[key].append(label)

    for entry in snapshot.get("open_files", {}).values():
        name = entry.get("filename") or "."
        for opened in entry["opens"].values():
            mode = (opened.get("access_mask") or {}).get("text") or ""
            attach(opened, entry.get("service_path"), "files", name + (" · " + mode if mode else ""))
    for entry in snapshot.get("byte_range_locks", {}).values():
        for lock in entry["locks"]:
            label = "{} · {} · {} + {}".format(entry.get("file_name", ""), lock.get("type", ""),
                                                lock.get("start", ""), lock.get("size", ""))
            attach(lock, entry.get("share_path"), "locks", label)
    return sorted(rows, key=lambda row: (row["user"], row["client"], row["share"], row["id"]))


def main(req):
    snapshot = json.loads(command("smbstatus", "-j", "-B"))
    rows = smb_connections(snapshot, req.get("paths", {}))
    if req["action"] == "connections":
        print(json.dumps(rows, ensure_ascii=False))
    elif req["action"] == "disconnect":
        matches = [row for row in rows if row["id"] == req["id"] and row["canDisconnect"]]
        if len(matches) != 1:
            sys.exit("VM_SMB_CHANGED")
        row = matches[0]
        command("smbcontrol", row["pid"], "close-share", row["share"])
    else:
        sys.exit("VM_SMB_INVALID")


if __name__ == "__main__":
    try:
        main(json.load(sys.stdin))
    except (ValueError, KeyError, TypeError, AttributeError):
        sys.exit("VM_SMB_STATUS")
