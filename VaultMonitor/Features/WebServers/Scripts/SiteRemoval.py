"""Remove the reviewed Nginx site and only explicitly selected resources."""

def site_links(folder, site):
    # Include custom names and nested links, without descending into directory
    # symlinks. An unreadable directory must abort the check.
    with os.scandir(folder) as entries:
        for entry in entries:
            candidate = Path(entry.path)
            if entry.is_symlink():
                if candidate.resolve() == site:
                    yield candidate
            elif entry.is_dir(follow_symlinks=False):
                yield from site_links(candidate, site)


def project_delete(req, path, data, st):
    enabled = NGINX / "sites-enabled"
    config_require(enabled.resolve() == enabled and enabled.is_dir(), "SITE_CHANGED")
    links = list(site_links(enabled, path))
    config_require(len(links) <= 1 and req.get("enabled") is bool(links), "SITE_CHANGED")
    link = links[0] if links else None
    config_require(req.get("link") == (str(link) if link else None), "SITE_CHANGED")
    files = [(path, st)]
    if link:
        info = link.lstat()
        config_require(stat.S_ISLNK(info.st_mode) and link.resolve() == path, "SITE_CHANGED")
        files.insert(0, (link, info))
    resources = SiteResources(path, data.decode())
    items = resources.inspect()
    revision = "/".join(site_stamp(info) for _, info in files)
    if resources.metadata:
        revision += "/" + site_stamp(resources.metadata[1])
    if req["action"] == "prepareDelete":
        return dict(revision=revision, domains=resources.domains, items=items, unlink=bool(resources.metadata))
    config_require(req.get("revision") == revision, "SITE_CHANGED")
    selected = req.get("cleanup", {})
    config_require(isinstance(selected, dict) and all(
        token and resources.items.get(key, {}).get("revision") == token for key, token in selected.items()
    ), "DELETE_CHANGED")
    if {"database", "dbUser", "certificate", "files"}.intersection(selected):
        config_require(req.get("confirmation") == (resources.domain or str(path.relative_to(NGINX / "sites-available"))),
                       "DELETE_CHANGED")
    if "files" in selected:
        config_require(resources.workers.issubset(selected), "DELETE_WORKERS")
    if "dbUser" in selected:
        config_require(not resources.login["needsDatabase"] or "database" in selected, "DELETE_LOGIN_DB")

    # Finish reversible work first. Restore original files and reload the old
    # configurations on validation or service failure. Never purge data on rollback.
    with contextlib.ExitStack() as backups, contextlib.ExitStack() as temporary:
        backups.enter_context(configuration_backup(path, "nginx", data, st))
        undo = contextlib.ExitStack()
        reloading = False
        try:
            undo.callback(lambda: reload_web() if reloading else None)
            for source, info in files:
                stage_file(source, info, NGINX, temporary, undo)
            checked(["/usr/sbin/nginx", "-t"], "NGINX")
            if selected:
                validate_remaining(resources, selected)
            if link:
                reloading = True
                reload_web()
            if "pool" in selected:
                [(pool, info)] = resources.files["pool"]
                pool_data, _ = current_file(pool)
                backups.enter_context(configuration_backup(pool, "fpm", pool_data, info))
                unit = "php" + resources.php + "-fpm"
                reload_pool = False
                undo.callback(lambda: systemctl("reload", unit) if reload_pool else None)
                stage_file(pool, info, pool.parent, temporary, undo)
                checked(["/usr/sbin/php-fpm" + resources.php, "-t"], "FPM")
                reload_pool = True
                systemctl("reload", unit)
            if "auth" in selected:
                [(auth, info)] = resources.files["auth"]
                stage_file(auth, info, auth.parent, temporary, undo)
            for kind in sorted(resources.workers.intersection(selected)):
                if kind == "supervisor":
                    remove_supervisor(resources, temporary, undo)
                else:
                    remove_units(resources.files[kind], temporary, undo)
            if resources.metadata:
                record, info = resources.metadata
                stage_file(record, info, record.parent, temporary, undo)
            if "files" in selected:
                check_folder(resources)
        except BaseException:
            try:
                undo.close()
            except BaseException:
                config_require(False, "ROLLBACK")
            raise
        undo.pop_all()

    # Nothing below this point is reversible. Report a partial failure instead
    # of saying the Nginx site is still present or retrying a destructive step.
    failures = []
    for key, purge in (("database", drop_site_database),
                       ("dbUser", lambda r: drop_site_login(r, "database" in selected)),
                       ("certificate", lambda r: delete_certificate(r.certificate)),
                       ("files", purge_site_folder)):
        if key in selected:
            if key == "dbUser" and "database" in failures:
                failures.append(key)
                continue
            try:
                purge(resources)
            except (SystemExit, OSError, RuntimeError, ValueError, KeyError, TypeError, AttributeError, IndexError,
                    subprocess.TimeoutExpired):
                failures.append(key)
    if failures:
        return dict(incomplete=failures)


def stage_file(source, info, base, temporary, undo):
    config_require(source.parent.resolve() == source.parent and site_stamp(source.lstat()) == site_stamp(info),
                   "SITE_CHANGED")
    directory = temporary.enter_context(tempfile.TemporaryDirectory(dir=base, prefix=".vaultmonitor-"))
    saved = Path(directory) / "original"
    source.rename(saved)
    # Restore even a relative symlink byte-for-byte, without overwriting a concurrent edit.
    undo.callback(os.link, saved, source, follow_symlinks=False)
    config_require(os.path.samestat(saved.lstat(), info), "SITE_CHANGED")


def validate_remaining(resources, selected):
    if "certificate" in selected:
        check_references(resources.certificate["name"])
    if not ({"files", "pool", "auth"} | resources.workers).intersection(selected):
        return
    dump = checked(["/usr/sbin/nginx", "-T"], "NGINX", capture=True)
    # Includes in the live Nginx tree can be outside sites-available.
    text = dump.stdout.decode("utf8", "replace")
    if "pool" in selected:
        config_require(resources.layout["pool"].removeprefix("unix:") not in text, "DELETE_CHANGED")
    if "auth" in selected:
        config_require(resources.items["auth"]["target"] not in text, "DELETE_CHANGED")
    if resources.workers.intersection(selected) and resources.layout["proxyPort"]:
        port = resources.layout["proxyPort"]
        config_require(not re.search(rf"(?:127\.0\.0\.1|localhost|\[::1\]):{port}\b", text), "DELETE_CHANGED")
    if "files" in selected:
        active = References([(NGINX / "nginx.conf", text)])
        config_require(not active.folder_conflict(resources.root), "DELETE_CHANGED")
        # Also check literal paths in snippets outside a server block.
        for path in re.findall(r'(?m)^\s*(?:root|alias)\s+["\']?(/[^;\s"\']+)', text):
            config_require(not overlaps(resources.root, Path(path).resolve()), "DELETE_CHANGED")


def remove_units(files, temporary, undo):
    # A scheduler timer and its oneshot service must be removed together.
    units = [path for path, _ in reversed(files)]
    for unit in units:
        output = checked(["systemctl", "--no-ask-password", "show", "--all", unit.name,
                          "--property=FragmentPath,DropInPaths,ActiveState,UnitFileState"], "SERVICE", capture=True)
        state = dict(line.split("=", 1) for line in output.stdout.decode().splitlines() if "=" in line)
        config_require(state.get("FragmentPath") == str(unit) and state.get("DropInPaths") == ""
                       and state.get("UnitFileState") in ("enabled", "disabled", "static")
                       and state.get("ActiveState") in ("active", "inactive", "failed"), "DELETE_CHANGED")
        if state["ActiveState"] == "active":
            config_require(len(units) == 1 or unit.suffix == ".timer", "DELETE_CHANGED")
            undo.callback(systemctl, "start", unit.name)
            systemctl("stop", unit.name)
        if state["UnitFileState"] == "enabled":
            undo.callback(systemctl, "enable", unit.name)
            systemctl("disable", unit.name)
    undo.callback(systemctl, "daemon-reload")
    for path, info in files:
        stage_file(path, info, UNIT_DIR, temporary, undo)
    systemctl("daemon-reload")


def remove_supervisor(resources, temporary, undo):
    group = resources.group
    rows = [r for r in supervisor_processes() if r["id"].startswith(group + ":")]
    config_require({r["id"] for r in rows} == resources.programs and
                   all(r["state"] in ("RUNNING", "STOPPED", "EXITED", "FATAL") for r in rows), "DELETE_CHANGED")
    changes = supervisorctl("reread").splitlines()
    config_require(not any(line.startswith(group + ":") for line in changes), "DELETE_CHANGED")
    running = {r["id"] for r in rows if r["state"] == "RUNNING"}

    def restore_group():
        supervisorctl("reread")
        active = {r["id"] for r in supervisor_processes() if r["id"].startswith(group + ":")}
        if not active:
            supervisorctl("add", group)
        current = [r for r in supervisor_processes() if r["id"] in resources.programs]
        for row in current:
            live = row["state"] in ("RUNNING", "STARTING")
            if live != (row["id"] in running):
                supervisorctl("stop" if live else "start", row["id"], timeout=120)

    undo.callback(restore_group)
    for name in sorted(running):
        supervisorctl("stop", name, timeout=120)
    supervisorctl("remove", group)
    config_require(not any(r["id"].startswith(group + ":") for r in supervisor_processes()), "SUPERVISOR")
    [(file, info)] = resources.files["supervisor"]
    stage_file(file, info, SUPERVISOR_DIR, temporary, undo)
    supervisorctl("reread")


def drop_site_database(resources):
    row = resources.database
    config_require(not shared_database(resources.metadata[0], row)
                   and database_identity(row) == resources.db_identity, "DELETE_CHANGED")
    args = database_command(row)
    quote = "`" if row["engine"] == "mysql" else '"'
    sql = "DROP DATABASE " + quote + row["name"] + quote + ";\n"
    db_run(args, "DB", sql.encode())


def check_folder(resources):
    root = resources.root
    config_require(not folder_restriction(root) and site_stamp(root.lstat()) == site_stamp(resources.root_stat)
                   and not resources.other_worker(root), "DELETE_CHANGED")


def purge_site_folder(resources):
    check_folder(resources)
    root = resources.root
    flags = os.O_DIRECTORY | os.O_NOFOLLOW | os.O_RDONLY
    # Pin every parent and isolate exactly the reviewed inode before recursion.
    with contextlib.ExitStack() as handles:
        def opened(name, parent=None):
            fd = os.open(name, flags, dir_fd=parent)
            handles.callback(os.close, fd)
            return fd
        parent = opened("/")
        for name in root.parent.parts[1:]:
            parent = opened(name, parent)
        temporary = ".vaultmonitor-" + uuid.uuid4().hex
        os.mkdir(temporary, 0o700, dir_fd=parent)
        stage = opened(temporary, parent)
        config_require(os.fstat(stage).st_uid == os.geteuid() and not os.fstat(stage).st_mode & 0o077, "DELETE_CHANGED")
        original = opened(root.name, parent)
        config_require(site_stamp(os.fstat(original)) == site_stamp(resources.root_stat), "DELETE_CHANGED")
        os.rename(root.name, "project", src_dir_fd=parent, dst_dir_fd=stage)
        try:
            current = os.stat("project", dir_fd=stage, follow_symlinks=False)
            config_require(os.path.samestat(os.fstat(original), current) and not contains_mount(root.parent / temporary),
                           "DELETE_CHANGED")
            if sys.version_info >= (3, 11):
                shutil.rmtree("project", dir_fd=stage)
            else:
                shutil.rmtree(f"/proc/self/fd/{stage}/project")
        except BaseException:
            try:
                os.stat(root.name, dir_fd=parent, follow_symlinks=False)
            except FileNotFoundError:
                os.rename("project", root.name, src_dir_fd=stage, dst_dir_fd=parent)
            raise
        finally:
            with contextlib.suppress(OSError):
                os.rmdir(temporary, dir_fd=parent)
