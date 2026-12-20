"""Manage Debian PHP-FPM pools. Requests and values arrive only on stdin."""
import collections
import fcntl
import grp
import json
import os
from pathlib import Path
import pwd
import re
import stat
import subprocess
import sys
import tempfile

ROOT = Path("/etc/php")
BACKUPS = Path("/var/backups")
VERSION = re.compile(r"[0-9]{1,2}\.[0-9]{1,2}")
NAME = re.compile(r"[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,249}")
ACCOUNT = re.compile(r"[a-zA-Z_][a-zA-Z0-9_.-]{0,62}\$?")
HEADER = re.compile(r"\s*\[([^\]\r\n]+)\]\s*(?:[;#].*)?")
DIRECTIVE = re.compile(r"(\s*([^;#=\s]+)\s*=\s*)(.*)")
NUMBERS = {"pm.max_children", "pm.start_servers", "pm.min_spare_servers",
           "pm.max_spare_servers", "pm.max_requests", "php_admin_value[max_execution_time]"}
TIMES = {"pm.process_idle_timeout", "request_terminate_timeout"}
SIZES = {"php_admin_value[memory_limit]", "php_admin_value[upload_max_filesize]", "php_admin_value[post_max_size]"}
FIELDS = NUMBERS | TIMES | SIZES | {"user", "group", "listen", "listen.owner", "listen.group", "listen.mode",
                                    "listen.allowed_clients", "pm", "chdir", "catch_workers_output"}


def require(condition, code="INVALID"):
    if not condition:
        raise SystemExit("VM_FPM_" + code)


def revision(st):
    return f"{st.st_dev}:{st.st_ino}:{st.st_size}:{st.st_ctime_ns}"


def read_config(path):
    with open(path, "rb", opener=lambda name, flags: os.open(name, flags | os.O_NOFOLLOW | os.O_NONBLOCK)) as src:
        st = os.fstat(src.fileno())
        require(stat.S_ISREG(st.st_mode) and st.st_size <= 2 * 1024 * 1024, "COMPLEX")
        data = src.read(2 * 1024 * 1024 + 1)
        require(len(data) == st.st_size and revision(os.fstat(src.fileno())) == revision(st), "CHANGED")
        return data, st


def sections(data):
    lines = data.decode("utf-8").splitlines(keepends=True)
    headings = [(i, m[1].strip()) for i, line in enumerate(lines) if (m := HEADER.fullmatch(line.rstrip("\r\n")))]
    result = []
    for pos, (start, name) in enumerate(headings):
        if name.lower() == "global":
            continue
        end = headings[pos + 1][0] if pos + 1 < len(headings) else len(lines)
        options = {}
        # Only send the fields displayed by the form. Never return env[] or
        # arbitrary PHP directives, which can contain application secrets.
        for line in lines[start + 1:end]:
            m = DIRECTIVE.fullmatch(line.rstrip("\r\n"))
            if m and m[2].lower() in FIELDS:
                options[m[2].lower()] = m[3].partition(";")[0].strip().strip('"')
        others = len(headings) > 1 or any(l.strip() and not l.lstrip().startswith((";", "#")) for l in lines[:start])
        result.append(dict(name=name, fields=options, shared=others, start=start, end=end))
    return result


def fpm_pools(directory):
    pools = []
    for path in sorted(directory.glob("*.conf")):
        if path.name.startswith(".") or not stat.S_ISREG(path.lstat().st_mode):
            continue
        data, st = read_config(path)
        for section in sections(data):
            name = section["name"]
            editable = bool(st.st_nlink == 1 and NAME.fullmatch(path.stem) and NAME.fullmatch(name))
            pools.append(dict(file=path.name, name=name, line=section["start"]+1, fields=section["fields"], revision=revision(st),
                              editable=editable, shared=section["shared"]))
    counts = collections.Counter(p["name"].casefold() for p in pools)
    for pool in pools:
        if counts[pool["name"].casefold()] != 1:
            pool["editable"] = False
    return pools


def validate(key, value):
    require(key in FIELDS and isinstance(value, str) and len(value.encode()) <= 1024)
    if not value:
        require(key not in ("user", "listen", "pm", "pm.max_children"))
        return
    if key in NUMBERS:
        require(re.fullmatch(r"[0-9]{1,10}", value) and int(value) <= 2147483647)
    elif key in TIMES:
        require(re.fullmatch(r"[0-9]{1,9}[smhd]?", value))
    elif key in SIZES:
        require(re.fullmatch(r"[0-9]{1,9}[kKmMgG]?", value) or (key == "php_admin_value[memory_limit]" and value == "-1"))
    elif key in ("user", "group", "listen.owner", "listen.group"):
        require(ACCOUNT.fullmatch(value))
        try:
            if key in ("user", "listen.owner"):
                entry = pwd.getpwnam(value)
                require(key != "user" or entry.pw_uid != 0, "ACCOUNT")
            else:
                grp.getgrnam(value)
        except KeyError:
            require(False, "ACCOUNT")
    elif key == "pm":
        require(value in ("static", "dynamic", "ondemand"))
    elif key == "listen.mode":
        require(re.fullmatch(r"0?[0-7]{3}", value))
    elif key == "listen.allowed_clients":
        import ipaddress
        for ip in value.split(","):
            require(re.fullmatch(r"[0-9a-fA-F:.]+", ip.strip()))
            ipaddress.ip_address(ip.strip())
    elif key == "catch_workers_output":
        require(value in ("yes", "no"))
    elif key == "listen" and not value.startswith("/"):
        port = value.rsplit(":", 1)[-1]
        require(re.fullmatch(r"(?:(?:[a-zA-Z0-9.-]+|\[[0-9a-fA-F:]+\]):)?[0-9]{1,5}", value)
                and 0 < int(port) <= 65535)
    else:
        require(key in ("chdir", "listen") and re.fullmatch(r"/[a-zA-Z0-9_./$-]*", value) and ".." not in value.split("/"))
        if key == "listen":
            require(len(value.encode()) <= 107 and not value.endswith("/"))


def render(data, section, fields, remove):
    # Keep untouched lines byte-for-byte, including comments and custom settings.
    lines = data.decode("utf-8").splitlines(keepends=True)
    start, end = section["start"], section["end"]
    if remove:
        # Leave leading comments for the following section in place.
        if end < len(lines):
            while end > start + 1 and (not lines[end-1].strip() or lines[end-1].lstrip().startswith((";", "#"))):
                end -= 1
        return "".join(lines[:start] + lines[end:]).encode() if section["shared"] else None
    eol = "\r\n" if lines[start].endswith("\r\n") else "\n"
    pending = dict(fields)
    body = []
    for line in lines[start + 1:end]:
        m = DIRECTIVE.fullmatch(line.rstrip("\r\n"))
        key = m[2].lower() if m else ""
        if key not in fields:
            body.append(line)
            continue
        if key in pending and (value := pending.pop(key)):
            _, marker, comment = m[3].partition(";")
            body.append(m[1] + value + (" ;" + comment if marker else "") + eol)
    inserted = [f"{k} = {v}{eol}" for k, v in pending.items() if v]
    if inserted and not lines[start].endswith("\n"):
        lines[start] += eol
    return "".join(lines[:start + 1] + inserted + body + lines[end:]).encode()


def install(path, data, st, expected):
    def check():
        if expected is None:
            require(not os.path.lexists(path), "CHANGED")
        else:
            require(revision(path.lstat()) == expected, "CHANGED")
    if data is None:
        check()
        path.unlink()
        return None
    with tempfile.NamedTemporaryFile(dir=path.parent, prefix=".vaultmonitor-", delete=False) as tmp:
        staged = Path(tmp.name)
        try:
            tmp.write(data)
            tmp.flush()
            if st:
                os.fchown(tmp.fileno(), st.st_uid, st.st_gid)
                os.fchmod(tmp.fileno(), stat.S_IMODE(st.st_mode) & 0o777)
            os.fsync(tmp.fileno())
            check()
            if expected is None:
                os.link(staged, path)  # exclusive publication, including dangling links
            else:
                os.replace(staged, path)
        finally:
            staged.unlink(missing_ok=True)
        return revision(os.fstat(tmp.fileno()))


def test_fpm(version):
    result = subprocess.run([f"/usr/sbin/php-fpm{version}", "-t"], timeout=15, stdin=subprocess.DEVNULL,
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    require(result.returncode == 0, "TEST")


def change(req, directory, pools):
    version, op, name = req["version"], req["action"], req["name"]
    require(op in ("create", "update", "delete") and NAME.fullmatch(name) and name.lower() != "global")
    fields = req.get("fields", {})
    require(isinstance(fields, dict) and bool(fields) == (op != "delete"))
    for k, v in fields.items():
        validate(k, v)
    matches = [p for p in pools if p["name"].casefold() == name.casefold()]
    data = st = expected = backup = None
    if op == "create":
        path = directory / (name + ".conf")
        require(not matches and not os.path.lexists(path), "EXISTS")
        require(all(fields.get(key) for key in ("user", "listen", "pm", "pm.max_children")))
        updated = ("[" + name + "]\n" + "".join(f"{k} = {v}\n" for k,v in fields.items() if v)).encode()
    else:
        require(len(matches) == 1 and matches[0]["name"] == name and matches[0]["file"] == req["file"], "CHANGED")
        pool = matches[0]
        require(pool["editable"], "COMPLEX")
        path = directory / pool["file"]
        data, st = read_config(path)
        expected = req["revision"]
        require(revision(st) == expected == pool["revision"], "CHANGED")
        section = next(s for s in sections(data) if s["name"] == name)
        updated = render(data, section, fields, op == "delete")
    if "listen" in fields:
        require(not any(p["name"] != name and p["fields"].get("listen") == fields["listen"] for p in pools), "LISTEN")
    if data is not None:
        with tempfile.NamedTemporaryFile(dir=BACKUPS, prefix=f"vaultmonitor-fpm-{version}-", suffix=".bak", delete=False) as out:
            out.write(data)
            out.flush()
            os.fsync(out.fileno())
            backup = out.name
    with configuration_backup(path, "fpm", data, st):
        installed = install(path, updated, st, expected)
        try:
            test_fpm(version)
        except BaseException:
            try:
                install(path, data, st, installed)
            except BaseException:
                require(False, "ROLLBACK")
            raise
    return backup


def main(req):
    version = req["version"]
    require(VERSION.fullmatch(version))
    directory = ROOT / version / "fpm" / "pool.d"
    require(directory.resolve() == directory and directory.is_dir(), "DIRECTORY")
    lock = os.open(directory, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        fcntl.flock(lock, fcntl.LOCK_SH if req["action"] == "list" else fcntl.LOCK_EX)
        pools = fpm_pools(directory)
        if req["action"] == "list":
            return dict(version=version, pools=pools, users=sorted(u.pw_name for u in pwd.getpwall() if u.pw_uid and ACCOUNT.fullmatch(u.pw_name)),
                        groups=sorted(g.gr_name for g in grp.getgrall() if ACCOUNT.fullmatch(g.gr_name)))
        return change(req, directory, pools)
    finally:
        os.close(lock)


if __name__ == "__main__":
    try:
        output = main(json.load(sys.stdin))
        if output:
            print(json.dumps(output, ensure_ascii=False) if isinstance(output, dict) else output)
    except PermissionError:
        require(False, "PERMISSION")
    except (FileExistsError, FileNotFoundError):
        require(False, "CHANGED")
    except (ValueError, KeyError, TypeError, UnicodeError):
        require(False)
    except subprocess.TimeoutExpired:
        require(False, "TEST")
    except OSError as error:
        sys.exit(error.strerror)
