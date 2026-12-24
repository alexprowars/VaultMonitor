"""Configuration commands: all paths and file contents arrive via JSON on stdin."""
import fcntl
import subprocess
import sys

NGINX = Path("/etc/nginx")
PHP = Path("/etc/php")
SAMBA = Path("/etc/samba/smb.conf")


def clean_path(value):
    path = Path(value)
    config_require(path.is_absolute() and str(path) == value and ".." not in path.parts
                   and not re.search(r"[\x00-\x1f]", value) and path.resolve() == path)
    return path


def target(row):
    path, kind = clean_path(row["path"]), row["kind"]
    if kind == "nginx":
        relative = path.relative_to(NGINX / "sites-available")
        config_require(relative.parts and all(re.fullmatch(r"[a-zA-Z0-9_][a-zA-Z0-9_.-]*", p) for p in relative.parts))
    elif kind in ("cli", "fpm"):
        version, sapi, *tail = path.relative_to(PHP).parts
        config_require(re.fullmatch(r"[0-9]{1,2}\.[0-9]{1,2}", version) and sapi == kind)
        config_require(tail == ["php.ini"] or (kind == "fpm" and
                       (tail == ["php-fpm.conf"] or (len(tail) == 2 and tail[0] == "pool.d"
                        and re.fullmatch(r"[a-zA-Z0-9_][a-zA-Z0-9_.-]*\.conf", tail[1])))))
    elif kind == "samba":
        config_require(path == SAMBA)
    elif kind in ("mysql", "mariadb"):
        config_require(path in mysql_paths(kind), "MYSQL_PATH")
    elif kind == "compose":
        project = row["project"]
        config_require(re.fullmatch(r"[a-z0-9][a-z0-9_-]{0,127}", project["name"]))
        folder = clean_path(project["directory"])
        config_require(0 < len(project["files"]) <= 30)
        files = [clean_path(item) for item in project["files"]]
        config_require(path in files or path == folder / ".env")
    else:
        config_require(False)
    return path


def current_file(path):
    if not os.path.lexists(path):
        return None, None
    with open(path, "rb", opener=lambda name, flags: os.open(name, flags | os.O_NOFOLLOW | os.O_NONBLOCK)) as src:
        st = os.fstat(src.fileno())
        config_require(stat.S_ISREG(st.st_mode) and st.st_nlink == 1 and st.st_size <= CONFIG_LIMIT)
        data = src.read(CONFIG_LIMIT + 1)
        config_require(len(data) == st.st_size and b"\0" not in data, "CHANGED")
        return data, st


def publish(path, data, old, attributes):
    def recheck():
        if old is None:
            config_require(not os.path.lexists(path), "CHANGED")
        else:
            now = path.lstat()
            config_require(os.path.samestat(old, now) and old.st_ctime_ns == now.st_ctime_ns, "CHANGED")
    if data is None:
        recheck()
        path.unlink()
        return None
    with tempfile.NamedTemporaryFile(dir=path.parent, prefix=".vaultmonitor-", delete=False) as out:
        draft = Path(out.name)
        try:
            out.write(data)
            out.flush()
            if attributes:
                os.fchown(out.fileno(), attributes["uid"], attributes["gid"])
                os.fchmod(out.fileno(), attributes["mode"] & 0o777)
                if old and hasattr(os, "listxattr"):
                    for key in os.listxattr(path, follow_symlinks=False):
                        if key.startswith("user.") or key == "system.posix_acl_access":
                            os.setxattr(out.fileno(), key, os.getxattr(path, key, follow_symlinks=False))
            os.fsync(out.fileno())
            recheck()
            if old:
                os.replace(draft, path)
            else:
                os.link(draft, path)
                draft.unlink()
            return os.fstat(out.fileno())
        finally:
            draft.unlink(missing_ok=True)


def checked(args, reason, cwd=None, capture=False):
    result = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE if capture else subprocess.DEVNULL,
                            stderr=subprocess.PIPE, timeout=30, cwd=cwd)
    # Never print config dumps, interpolated variables or credentials to stderr.
    if result.returncode and reason == "COMPOSE":
        line = re.search(rb"\bline\s+([0-9]{1,7})\b", result.stderr)
        if line:
            config_require(False, "YAML_" + line[1].decode())
    config_require(result.returncode == 0, reason)
    return result


def nginx_check(path):
    result = checked(["/usr/sbin/nginx", "-T"], "NGINX", capture=True)
    for name in re.findall(rb"^# configuration file (.+):$", result.stdout, re.M):
        if Path(os.fsdecode(name)).resolve() == path:
            return True
    # Disabled sites are absent from nginx -T. Include just this site in a
    # private copy of the main config; never enable it even temporarily.
    source = (NGINX / "nginx.conf").read_bytes()
    marker = re.search(rb"(?m)^[ \t]*include\s+(?:/etc/nginx/)?sites-enabled/\*[^;]*;", source)
    if not marker:
        marker = re.search(rb"(?m)^[ \t]*http\s*\{", source)
    config_require(marker, "NGINX")
    with tempfile.NamedTemporaryFile(dir=NGINX, prefix=".vaultmonitor-") as tmp:
        tmp.write(source[:marker.end()] + b"\ninclude " + os.fsencode(path) + b";\n" + source[marker.end():])
        tmp.flush()
        checked(["/usr/sbin/nginx", "-t", "-c", tmp.name], "NGINX")
    return False
