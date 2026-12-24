"""One private, atomically published archive per selection. Never follow project links."""
import hashlib
import io
import tarfile


def backup_location_allowed(root):
    # An existing Nginx root need not follow the project wizard's layout.
    # Exclude whole homes, system trees and the archive store itself.
    if (root.anchor != "/" or ".." in root.parts or re.search(r"[\x00-\x1f$]", str(root))
            or root in WWW or root == Path.home()
            or (root.is_relative_to(HOMES) and len(root.relative_to(HOMES).parts) <= 1)
            or str(root) in ("/", "/var", "/usr", "/usr/local", "/usr/share", "/opt", "/mnt", "/media",
                             "/tmp", "/var/tmp", "/var/lib", "/var/log", "/var/cache", "/var/backups")
            or any(part in (".ssh", ".gnupg", ".aws") for part in root.parts)
            or any(root.is_relative_to(path) for path in ("/etc", "/proc", "/sys", "/dev", "/run", "/boot", "/root"))):
        return False
    return not any(overlaps(root, store) for store in
                   (VERSION_HOME, VERSION_HOME.parent / "sites", VERSION_HOME.parent / "site-backups"))


def backup_folder(layout, service_roots):
    # Derive the path again on the server for both preview and execution.
    # A generated service is a fallback only for sites without a document root.
    if layout["root"]:
        root = Path(layout["root"])
    elif len(service_roots) == 1:
        root = next(iter(service_roots))
        if not web_directory(root):
            return None, "protected"
    else:
        return None, "noRoot"
    if not backup_location_allowed(root):
        return None, "protected"
    try:
        release = release_inventory(layout, allow_base=backup_location_allowed)
        if release:
            root = Path(release["link"]).parent / "releases" / release["active"]
        if root.resolve() != root:
            return None, "linkedRoot"
        if not stat.S_ISDIR(root.stat().st_mode):
            return None, "missingRoot"
        if (layout["root"] and root.name == "public" and backup_location_allowed(root.parent)
                and ((root.parent / "artisan").is_file() or (root.parent / "bin/console").is_file())):
            root = root.parent
        if not os.access(root, os.R_OK | os.X_OK):
            return None, "access"
    except (FileNotFoundError, NotADirectoryError):
        return None, "missingRoot"
    except RuntimeError:
        return None, "linkedRoot"
    except OSError:
        return None, "access"
    return root, None


def backup_sources(path, data, st):
    layout = site_layout(data.decode(), discover=True)
    domains = layout["domains"]
    configs = {path}
    roots = set()
    if layout["pool"]:
        matches = [p for p in php_targets(with_path=True) if p["endpoint"] == layout["pool"]]
        if len(matches) == 1 and matches[0]["path"].resolve() == matches[0]["path"]:
            configs.add(matches[0]["path"])
    if domains:
        group = "vaultmonitor-" + domains[0]
        for kind in ("node", "queue", "scheduler", "supervisor"):
            unit = (SUPERVISOR_DIR / (group + ".conf") if kind == "supervisor"
                    else UNIT_DIR / (group + "-" + kind + ".service"))
            if not unit.is_file() or unit.resolve() != unit:
                continue
            try:
                contents, _ = current_file(unit)
                folder, services = generated_services(domains[0], kind, contents.decode(), layout)
                if unit in services.files and services.files[unit].encode() == contents:
                    roots.add(folder)
                    configs.update(p for p in services.files if p.is_file() and p.resolve() == p)
            except (SystemExit, OSError, UnicodeError, KeyError, TypeError):
                continue
    root, root_issue = backup_folder(layout, roots)
    if root:
        for name in (".env", "wp-config.php"):
            f = root / name
            if f.is_file() and f.resolve() == f:
                configs.add(f)
    try:
        db = linked_database(path, domains)
    except (OSError, SystemExit, TypeError, KeyError, ValueError):
        db = None
    if not db and root and (root / "artisan").is_file():
        f = root / "database/database.sqlite"
        if f.is_file() and f.resolve() == f:
            db = dict(engine="sqlite", name=str(f), revision=str(f.stat().st_ino))
    files = sorted(configs)
    # Bind confirmation to the exact root, link and configuration inventory shown.
    spec = dict(site=site_stamp(st), root=str(root) if root else None,
                inode=[root.stat().st_dev, root.stat().st_ino] if root else None,
                configs=[(str(f), site_stamp(f.lstat())) for f in files], database=db)
    stamp = hashlib.sha256(json.dumps(spec, sort_keys=True).encode()).hexdigest()
    return root, db, files, stamp, root_issue


def backup_sql(db, stream):
    name = db["name"]
    if db["engine"] == "sqlite":
        import sqlite3
        try:
            with contextlib.closing(sqlite3.connect(Path(name).as_uri()+"?mode=ro", uri=True)) as source, \
                 contextlib.closing(sqlite3.connect(stream.name)) as destination:
                source.backup(destination)
        except sqlite3.Error:
            config_require(False, "BACKUP_DB")
        return "database.sqlite"
    validate_link(db)
    if db["engine"] == "postgres":
        args = ["pg_dump", "-w", "--format=custom", "--dbname", name]
        ext = ".dump"
    else:
        args = [shutil.which("mariadb-dump") or "mysqldump", "--single-transaction", "--quick",
                "--hex-blob", "--no-tablespaces", "--routines", "--events", "--triggers", name]
        ext = ".sql"
    result = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=stream, stderr=subprocess.DEVNULL, timeout=3000)
    config_require(result.returncode == 0, "BACKUP_DB")
    return name + ext


def archive_tree(archive, root, excluded):
    # fwalk holds each directory open. The final component is independently
    # checked after opening it to prevent following a replaced symlink.
    skipped = 0
    device = root.stat().st_dev
    config_require(not contains_mount(root, include_root=False), "BACKUP_MOUNT")
    omitted = {(s.st_dev, s.st_ino) for f in excluded if os.path.lexists(f) for s in [f.lstat()]}

    def fail(error):
        raise error

    for folder, dirs, names, fd in os.fwalk(root, follow_symlinks=False, onerror=fail):
        rel = Path(folder).relative_to(root)
        for name in sorted(dirs + names):
            local = rel / name
            if root / local in excluded:
                continue
            st = os.stat(name, dir_fd=fd, follow_symlinks=False)
            config_require(st.st_dev == device, "BACKUP_MOUNT")
            if (st.st_dev, st.st_ino) in omitted:
                skipped += 1
                continue
            info = tarfile.TarInfo("files/" + local.as_posix())
            info.mode, info.mtime = st.st_mode & 0o777, int(st.st_mtime)
            info.uid, info.gid = st.st_uid, st.st_gid
            if stat.S_ISDIR(st.st_mode):
                info.type = tarfile.DIRTYPE
                archive.addfile(info)
            elif stat.S_ISREG(st.st_mode):
                with os.fdopen(os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=fd), "rb") as src:
                    current = os.fstat(src.fileno())
                    config_require(os.path.samestat(current, st) and stat.S_ISREG(current.st_mode), "CHANGED")
                    info.size = current.st_size
                    archive.addfile(info, src)
                    config_require(site_stamp(os.fstat(src.fileno())) == site_stamp(current), "CHANGED")
            elif stat.S_ISLNK(st.st_mode):
                dest = os.readlink(name, dir_fd=fd)
                if os.path.isabs(dest) or not Path(os.path.normpath(Path(folder) / dest)).is_relative_to(root):
                    skipped += 1
                    continue
                info.type, info.linkname = tarfile.SYMTYPE, dest
                archive.addfile(info)
            else:
                skipped += 1
    return skipped


def site_archive(req, path, data, st):
    config_require(site_stamp(st) == req["revision"], "SITE_CHANGED")
    root, db, configs, stamp, root_issue = backup_sources(path, data, st)
    folder = VERSION_HOME.parent / "site-backups" / site_record(path, site_layout(data.decode())["domains"]).stem
    creating = req["action"] == "backup"
    if creating:
        parts = req.get("parts")
        config_require(isinstance(parts, list) and 1 <= len(parts) <= 3
                       and all(item in ("files", "database", "config") for item in parts)
                       and len(set(parts)) == len(parts))
        config_require(stamp == req.get("backupStamp") and ("files" not in parts or root)
                       and ("database" not in parts or db), "SITE_CHANGED")
    for d in (folder.parent, folder):
        config_require(d.resolve() == d, "PRIVATE")
        if creating:
            d.mkdir(mode=0o700, parents=True, exist_ok=True)
        if os.path.lexists(d):
            s = d.lstat()
            config_require(stat.S_ISDIR(s.st_mode) and s.st_uid == os.geteuid() and not s.st_mode & 0o077, "PRIVATE")
    if not creating:
        archives = []
        for f in folder.glob("*.tar.gz"):
            s = f.lstat()
            if stat.S_ISREG(s.st_mode) and s.st_uid == os.geteuid() and not s.st_mode & 0o077:
                archives.append(dict(name=f.name, modified=int(s.st_mtime), size=s.st_size, stamp=site_stamp(s)))
        return dict(root=str(root) if root else None, rootIssue=root_issue, configs=list(map(str, configs)), stamp=stamp,
                    database=(db["engine"]+" · "+db["name"]) if db else None,
                    archives=dict(path=str(folder), files=sorted(archives, key=lambda a: -a["modified"])[:100]))
    name = time.strftime("site-%Y%m%d-%H%M%SZ-", time.gmtime()) + uuid.uuid4().hex[:8] + ".tar.gz"
    manifest = dict(version=1, site=str(path), components=parts, created=int(time.time()), skipped=0)
    with tempfile.NamedTemporaryFile(dir=folder) as temp:
        with tarfile.open(fileobj=temp, mode="w:gz", compresslevel=5) as archive:
            if "database" in parts:
                with tempfile.NamedTemporaryFile(dir=folder) as sql:
                    try:
                        filename = backup_sql(db, sql)
                    except (OSError, subprocess.SubprocessError, ImportError):
                        config_require(False, "BACKUP_DB")
                    sql.flush()
                    config_require(os.fstat(sql.fileno()).st_size > 0, "BACKUP_DB")
                    archive.add(sql.name, "database/" + filename, recursive=False)
                    manifest["database"] = db["engine"]
            if "config" in parts:
                for f in configs:
                    content, _ = current_file(clean_path(str(f)))
                    config_require(content is not None, "CHANGED")
                    info = tarfile.TarInfo("config/" + str(f).lstrip("/"))
                    info.size, info.mode = len(content), 0o600
                    archive.addfile(info, io.BytesIO(content))
            if "files" in parts:
                manifest["root"] = str(root)
                excluded = set(configs)
                if (root / "artisan").is_file():
                    db_file = root / "database/database.sqlite"
                    excluded.update(Path(str(db_file) + suffix) for suffix in ("", "-wal", "-shm", "-journal"))
                manifest["skipped"] = archive_tree(archive, root, excluded)
            payload = json.dumps(manifest, indent=2).encode()
            info = tarfile.TarInfo("manifest.json")
            info.size, info.mode = len(payload), 0o600
            archive.addfile(info, io.BytesIO(payload))
        temp.flush()
        os.fsync(temp.fileno())
        latest, attrs = current_file(path)
        config_require(latest == data and backup_sources(path, latest, attrs)[3] == stamp, "SITE_CHANGED")
        os.link(temp.name, folder / name)
    return dict(name=name, skipped=manifest["skipped"])
