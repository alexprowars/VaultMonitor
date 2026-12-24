"""Nginx site wizard and narrowly scoped per-site changes."""
import shutil

# Ubuntu also distributes Certbot via snap.
os.environ["PATH"] = os.environ.get("PATH", "") + ":/snap/bin"

WWW = (Path("/var/www"), Path("/srv"))
HOMES = Path("/home")
CERTS = Path("/etc/letsencrypt/live")


def web_directory(path):
    if any(path != base and path.is_relative_to(base) for base in WWW):
        return True
    if not path.is_relative_to(HOMES):
        return False
    parts = path.relative_to(HOMES).parts
    # Never publish a whole home or create one for a mistyped username.
    return (len(parts) >= 2 and parts[1] == "www"
            and re.fullmatch(r"[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,254}", parts[0])
            and all(re.fullmatch(r"[a-zA-Z0-9_-][a-zA-Z0-9_.-]{0,254}", p) for p in parts[2:])
            and (HOMES / parts[0]).is_dir())


def reload_web():
    checked(["systemctl", "--no-ask-password", "reload", "nginx"], "RELOAD")


def verify_pool(target, check=True):
    version = target["version"]
    config_require(PHP_VERSION.fullmatch(version), "POOL")
    matches = [p for p in php_targets(version) if p["name"] == target["name"] and p["endpoint"] == target["endpoint"]]
    config_require(len(matches) == 1 and matches[0]["live"] is not False, "POOL")
    if check:
        checked(["/usr/sbin/php-fpm" + version, "-t"], "POOL")
    return matches[0]["endpoint"]


def project_edit(req, path, data, st):
    config_require(site_stamp(st) == req["revision"], "CHANGED")
    text = data.decode()
    layout = site_layout(text)
    if req["action"] == "switch":
        old = layout["endpoint"]
        config_require(old, "SITE")
        endpoint = verify_pool(req["target"])
        config_require(old[0] != endpoint, "CHANGED")
        edited = text[:old.start()] + endpoint + text[old.end():]
    else:
        pos = layout["addLog"]
        config_require(pos is not None, "SITE")
        domain = layout["domains"][0]
        log = LOGS / (domain + ".access.log")
        config_require(not log.is_symlink() and not same_log_elsewhere(path, log), "SITE")
        edited = text[:pos] + f"\n    access_log {log} combined;" + text[pos:]
    attrs = dict(uid=st.st_uid, gid=st.st_gid, mode=st.st_mode)
    with configuration_backup(path, "nginx", data, st):
        installed = publish(path, edited.encode(), st, attrs)
        reloading = False
        try:
            active = nginx_check(path)
            if req["enabled"]:
                config_require(active, "SITE")
                reloading = True
                reload_web()
        except BaseException:
            try:
                publish(path, data, installed, attrs)
                if reloading:
                    reload_web()
            except BaseException:
                config_require(False, "ROLLBACK")
            raise


def request_certificate(plan):
    args = ["certbot", "certonly", "--webroot", "-w", str(plan.challenge), "--cert-name", plan.domain,
            "--non-interactive", "--agree-tos", "-m", plan.req["email"], "--deploy-hook", "systemctl reload nginx"]
    for name in plan.names:
        args += ["-d", name]
    result = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL, timeout=300)
    config_require(result.returncode == 0, "CERT")


def create_project(req, path):
    plan = SitePlan(req, path)
    if req["action"] == "preview":
        return plan.preview()
    if "options" in req:
        config_require(req.get("previewRevision") == plan.preview()["revision"], "SITE_CHANGED")
    dump = checked(["/usr/sbin/nginx", "-T"], "NGINX", capture=True)
    for _, key, args, _ in directives(dump.stdout.decode("utf8", "replace")):
        if key == "server_name":
            config_require(all(m[0].strip("\"'").lower() not in plan.names for m in args), "EXISTS")
    config_require(not any((LOGS / (plan.domain + suffix)).is_symlink() for suffix in (".access.log", ".error.log")), "SITE")
    config_require(req.get("database") or req.get("dbLogin") is None, "DB_USER")
    database = SiteDatabase(req) if req.get("database") else None
    setup = SiteSetup(plan)
    installed, linked, reloading = None, False, False
    try:
        setup.prepare()
        if plan.kind == "wordpress":
            setup.wordpress(database)
        elif plan.laravel:
            plan.laravel.install(setup, database)
        setup.start_services()
        first = render_site(plan, challenge_only=True) if plan.issue else plan.text
        installed = publish(path, first.encode(), None, None)
        plan.link.symlink_to(path)
        linked = True
        config_require(nginx_check(path), "SITE")
        reloading = True
        reload_web()
        if plan.issue:
            request_certificate(plan)
            installed = publish(path, plan.text.encode(), installed, None)
            config_require(nginx_check(path), "SITE")
            reload_web()
        if database:
            remember = req.get("linkDatabase") is True
            if remember:
                save_link(path, plan.names, dict(engine=database.engine, name=database.name,
                                                user=(database.login or {}).get("name")), None)
            if plan.kind != "wordpress" and not plan.laravel:
                try:
                    database.create()
                except BaseException:
                    if remember:
                        site_record(path, plan.names).unlink()
                    raise
        setup.undo.pop_all()
    except BaseException:
        try:
            with setup.undo:
                if linked:
                    config_require(plan.link.is_symlink() and os.readlink(plan.link) == str(path), "CHANGED")
                    plan.link.unlink()
                if installed:
                    publish(path, None, installed, None)
                if reloading:
                    reload_web()
        except BaseException:
            config_require(False, "ROLLBACK_WEB")
        raise


def web_project(req):
    action = req["action"]
    if action == "catalog":
        return wizard_catalog()
    if action == "certificate":
        validate_domains(req["domains"])
        return check_certificate(req["certificate"], req["domains"], inspect=True)
    if action == "targets":
        return php_targets()
    if action == "sites":
        return site_dashboard(req)
    path = target(dict(kind="nginx", path=req["path"]))
    if action in ("backupPlan", "backup"):
        data, st = current_file(path)
        config_require(data is not None, "SITE_CHANGED")
        return site_archive(req, path, data, st)
    if action == "preview":
        return create_project(req, path)
    if action == "report":
        data, st = current_file(path)
        config_require(data is not None, "CHANGED")
        result = site_report(path, data, st, req.get("events") is True, req.get("probe") is True)
        if req.get("releases") is True:
            try:
                result["releases"] = release_inventory(site_layout(data.decode()))
            except (OSError, RuntimeError):
                result["releases"] = None
        return result
    config_require(action in ("create", "switch", "log", "prepareDelete", "delete", "database", "release"))
    with contextlib.ExitStack() as stack:
        for directory in (NGINX, path.parent):
            lock = os.open(directory, os.O_DIRECTORY | os.O_NOFOLLOW | os.O_RDONLY)
            stack.callback(os.close, lock)
            fcntl.flock(lock, fcntl.LOCK_EX)
        if action == "create":
            return create_project(req, path)
        data, st = current_file(path)
        if action in ("prepareDelete", "delete"):
            config_require(data is not None, "SITE_CHANGED")
            return project_delete(req, path, data, st)
        config_require(data is not None, "CHANGED")
        if action == "database":
            config_require(site_stamp(st) == req["revision"], "CHANGED")
            return save_link(path, site_layout(data.decode())["domains"], req.get("binding"), req.get("linkRevision"))
        if action == "release":
            return switch_release(req, path, data, st)
        return project_edit(req, path, data, st)


if __name__ == "__main__":
    try:
        answer = web_project(json.load(sys.stdin))
        if answer is not None:
            print(json.dumps(answer))
    except PermissionError:
        config_require(False, "PERMISSION")
    except FileNotFoundError:
        config_require(False, "MISSING")
    except subprocess.TimeoutExpired:
        config_require(False, "TIMEOUT")
    except (ValueError, KeyError, TypeError, OSError):
        config_require(False)
