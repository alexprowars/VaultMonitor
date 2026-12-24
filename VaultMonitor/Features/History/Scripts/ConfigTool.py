def compose_check(project, path, replacement=None):
    folder = project["directory"]
    args = ["docker", "compose", "--project-directory", folder, "-p", project["name"]]
    if path.name == ".env" and replacement:
        args += ["--env-file", replacement]
    for item in project["files"]:
        args += ["-f", replacement if replacement and item == str(path) else item]
    checked(args + ["config", "--quiet"], "COMPOSE", cwd=folder)


def validate(row, path):
    kind = row["kind"]
    if kind == "nginx":
        nginx_check(path)
    elif kind == "compose":
        compose_check(row["project"], path)
    elif kind == "samba":
        checked(["testparm", "-s", str(path)], "SAMBA")
    elif kind in ("mysql", "mariadb"):
        mysql_validate(kind, row.get("changes", {}))
    else:
        version = path.relative_to(PHP).parts[0]
        if path.name == "php.ini":
            binary = "/usr/bin/php" + version if kind == "cli" else "/usr/sbin/php-fpm" + version
            result = checked([binary, "-c", str(path), "-v"], "INI", capture=True)
            config_require(not re.search(rb"syntax error|parse error|invalid configuration|PHP:  ", result.stderr + result.stdout, re.I), "INI")
        if kind == "fpm":
            checked(["/usr/sbin/php-fpm" + version, "-t"], "FPM")


def change(req, row, path, data):
    config_require(len(data) <= CONFIG_LIMIT and b"\0" not in data)
    if row["kind"] in ("mysql", "mariadb"):
        config_require(req["action"] in ("mysqlSave", "restore"))
    new_project = req.get("createProject", False)
    if new_project:
        config_require(row["kind"] == "compose" and path.name == "compose.yaml"
                       and row["project"]["files"] == [str(path)] and row["project"]["directory"] == str(path.parent)
                       and req.get("previous") is None)
    with contextlib.ExitStack() as stack:
        created = False
        if new_project and not path.parent.exists():
            path.parent.mkdir(mode=0o750)
            created = True
        try:
            lock = os.open(path.parent, os.O_DIRECTORY | os.O_NOFOLLOW | os.O_RDONLY)
            stack.callback(os.close, lock)
            fcntl.flock(lock, fcntl.LOCK_EX)
            config_require(target(row) == path)
            old, st = current_file(path)
            previous = req.get("previous")
            config_require(old == (previous.encode() if previous is not None else None), "CHANGED")
            if row["kind"] == "compose":
                with tempfile.NamedTemporaryFile(dir=path.parent, prefix=".vm-check-", suffix=".yaml") as tmp:
                    tmp.write(data)
                    tmp.flush()
                    compose_check(row["project"], path, tmp.name)
                if req["action"] == "check":
                    return
            config_require(req["action"] in ("save", "restore", "mysqlSave"))
            config_require(old is not None or new_project or path.name == ".env" or req["action"] in ("restore", "mysqlSave"))
            if st:
                attrs = dict(uid=st.st_uid, gid=st.st_gid, mode=st.st_mode)
            elif req["action"] == "mysqlSave":
                # The daemon needs to read a newly created, server-only drop-in.
                attrs = dict(uid=os.geteuid(), gid=os.getegid(), mode=0o644)
            else:
                attrs = row if req["action"] == "restore" else None
            with configuration_backup(path, row["kind"], old, st, row.get("project")):
                installed = publish(path, data, st, attrs)
                try:
                    validate(row, path)
                    if new_project:
                        private_record(private_versions(True) / (uuid.uuid4().hex + ".project"), row["project"])
                except BaseException:
                    try:
                        publish(path, old, installed, attrs)
                    except BaseException:
                        config_require(False, "ROLLBACK")
                    raise
            created = False
        finally:
            if created:
                with contextlib.suppress(OSError):
                    path.parent.rmdir()


def configuration_request(req):
    op = req["action"]
    if op in ("mysqlSettings", "mysqlSave"):
        return mysql_settings(req)
    if op in ("list", "projects"):
        home = private_versions()
        if not home:
            return []
        rows = []
        for record in home.glob("*.version" if op == "list" else "*.project"):
            meta, _ = read_record(record)
            if op == "list":
                rows.append({k: meta[k] for k in ("id", "path", "kind", "time", "size")})
            elif all(Path(p).is_file() for p in meta["files"]):
                rows.append(meta)
        return sorted(rows, key=lambda row: row.get("time", 0), reverse=True)
    if op in ("preview", "restore"):
        config_require(re.fullmatch("[a-f0-9]{32}", req["id"]) and private_versions())
        row, data = read_record(VERSION_HOME / (req["id"] + ".version"), True)
        path = target(row)
        config_require(row["id"] == req["id"] and req["path"] == str(path))
        if op == "preview":
            old, _ = current_file(path)
            return dict(text=data.decode(), previous=old.decode() if old is not None else None,
                        kind=row["kind"], project=row.get("project"))
        config_require(data == req["text"].encode(), "CHANGED")
    else:
        config_require(op in ("save", "check"))
        row, data = req, req["text"].encode()
        path = target(row)
    change(req, row, path, data)


if __name__ == "__main__":
    try:
        answer = configuration_request(json.load(sys.stdin))
        if answer is not None:
            print(json.dumps(answer))
    except subprocess.TimeoutExpired:
        config_require(False, "TIMEOUT")
    except PermissionError:
        config_require(False, "PERMISSION")
    except FileNotFoundError:
        config_require(False, "MISSING")
    except (TypeError, KeyError, ValueError, UnicodeError, OSError):
        config_require(False)
