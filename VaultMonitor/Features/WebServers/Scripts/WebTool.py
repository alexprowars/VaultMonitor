"""Nginx site wizard and narrowly scoped per-site changes."""
import shutil

# Ubuntu also distributes Certbot via snap.
os.environ["PATH"] = os.environ.get("PATH", "") + ":/snap/bin"

WWW = (Path("/var/www"), Path("/srv"))
CERTS = Path("/etc/letsencrypt/live")


def reload_web():
    checked(["systemctl", "--no-ask-password", "reload", "nginx"], "RELOAD")


def verify_pool(target):
    version = target["version"]
    config_require(PHP_VERSION.fullmatch(version), "POOL")
    matches = [p for p in php_targets(version) if p["name"] == target["name"] and p["endpoint"] == target["endpoint"]]
    config_require(len(matches) == 1 and matches[0]["live"] is not False, "POOL")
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
    revision = "/".join(site_stamp(info) for _, info in files)
    if req["action"] == "prepareDelete":
        return dict(revision=revision, domains=site_layout(data.decode())["domains"])
    config_require(req.get("revision") == revision, "SITE_CHANGED")

    # Stage the original inodes outside both include directories. This retains
    # ownership, ACLs and even the exact relative link if validation fails.
    with configuration_backup(path, "nginx", data, st), tempfile.TemporaryDirectory(
            dir=NGINX, prefix=".vaultmonitor-") as directory:
        staged = []
        reloading = False
        try:
            for source, info in files:
                config_require(source.parent.resolve() == source.parent and
                               site_stamp(source.lstat()) == site_stamp(info), "SITE_CHANGED")
                saved = Path(directory) / str(len(staged))
                source.rename(saved)
                staged.append((saved, source))
                config_require(os.path.samestat(saved.lstat(), info), "SITE_CHANGED")
            checked(["/usr/sbin/nginx", "-t"], "NGINX")
            if link:
                reloading = True
                reload_web()
        except BaseException:
            try:
                for saved, source in reversed(staged):
                    # Never replace a new file created by another administrator.
                    os.link(saved, source, follow_symlinks=False)
                if reloading:
                    reload_web()
            except BaseException:
                config_require(False, "ROLLBACK")
            raise


def site_template(domain, root, endpoint=None, tls=False, challenge=False):
    challenge_block = """
    location ^~ /.well-known/acme-challenge/ { try_files $uri =404; }""" if challenge else ""
    if tls:
        cert = CERTS / domain
        start = f"""server {{
    listen 80;
    server_name {domain};
    root {root};
    access_log {LOGS}/{domain}.access.log combined;{challenge_block}
    location / {{ return 301 https://{domain}$request_uri; }}
}}

server {{
    listen 443 ssl;
    ssl_certificate {cert}/fullchain.pem;
    ssl_certificate_key {cert}/privkey.pem;"""
    else:
        start = "server {\n    listen 80;"
    php = r"""
    location ~* \.php(?:/|$) { return 404; }"""
    index, fallback = "index.html", "=404"
    if endpoint:
        index, fallback = "index.php index.html", "/index.php?$query_string"
        php = rf"""
    location ~ \.php$ {{
        try_files $uri =404;
        include fastcgi.conf;
        fastcgi_pass {endpoint};
    }}
    location ~* \.php(?:/|$) {{ return 404; }}"""
    if Path("/proc/net/if_inet6").exists():
        start = start.replace("listen 80;", "listen 80;\n    listen [::]:80;").replace(
            "listen 443 ssl;", "listen 443 ssl;\n    listen [::]:443 ssl;")
    return (start + f"""
    server_name {domain};
    root {root};
    index {index};
    access_log {LOGS}/{domain}.access.log combined;
    error_log {LOGS}/{domain}.error.log;{challenge_block if not tls else ""}
    location / {{ try_files $uri $uri/ {fallback}; }}
    location ~ /\\. {{ deny all; }}{php}
}}
""").encode()


def request_certificate(domain, root, email):
    checked_args = ["certbot", "certonly", "--webroot", "-w", str(root), "-d", domain, "--cert-name", domain,
                    "--non-interactive", "--agree-tos", "-m", email, "--deploy-hook", "systemctl reload nginx"]
    result = subprocess.run(checked_args, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL, timeout=300)
    config_require(result.returncode == 0, "CERT")


def create_project(req, path):
    domain = req["domain"]
    config_require(HOST.fullmatch(domain) and len(domain) <= 200 and path.name == domain + ".conf", "SITE")
    root = clean_path(req["root"])
    config_require(any(root != base and root.is_relative_to(base) for base in WWW)
                   and re.fullmatch(r"/[a-zA-Z0-9_./-]+", str(root)) and
                   all(not p.startswith(".") for p in root.parts), "ROOT")
    link = NGINX / "sites-enabled" / "-".join(path.relative_to(NGINX / "sites-available").parts)
    config_require(link.parent.resolve() == link.parent and len(link.name.encode()) <= 255
                   and not os.path.lexists(link) and not os.path.lexists(path), "EXISTS")
    dump = checked(["/usr/sbin/nginx", "-T"], "NGINX", capture=True)
    for _, key, args, _ in directives(dump.stdout.decode("utf8", "replace")):
        if key == "server_name":
            config_require(all(m[0].strip("\"'").lower() != domain.lower() for m in args), "EXISTS")
    config_require(not any((LOGS / (domain + suffix)).is_symlink() for suffix in (".access.log", ".error.log")), "SITE")
    endpoint = verify_pool(req["target"]) if req.get("target") else None
    config_require(req.get("database") or req.get("dbLogin") is None, "DB_USER")
    database = SiteDatabase(req) if req.get("database") else None
    tls = req["tls"]
    if tls:
        config_require(req.get("terms") is True and re.fullmatch(r"[a-zA-Z0-9_+.][a-zA-Z0-9_+.-]*@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,63}", req["email"])
                       and not os.path.lexists(CERTS / domain) and shutil.which("certbot"), "CERT")
    created, installed, linked, reloading = [], None, False, False
    try:
        for folder in [*reversed(root.parents), root]:
            if folder.exists():
                config_require(folder.is_dir() and folder.resolve() == folder, "ROOT")
            else:
                folder.mkdir(mode=0o755)
                created.append(folder)
        installed = publish(path, site_template(domain, root, endpoint, challenge=tls), None, None)
        link.symlink_to(path)
        linked = True
        config_require(nginx_check(path), "SITE")
        reloading = True
        reload_web()
        if tls:
            request_certificate(domain, root, req["email"])
            installed = publish(path, site_template(domain, root, endpoint, True, True), installed, None)
            config_require(nginx_check(path), "SITE")
            reload_web()
        # Provision the application login and database only after the site is live.
        if database:
            database.create()
    except BaseException:
        try:
            if linked:
                config_require(link.is_symlink() and os.readlink(link) == str(path), "CHANGED")
                link.unlink()
            if installed:
                publish(path, None, installed, None)
            if reloading:
                reload_web()
            for folder in reversed(created):
                with contextlib.suppress(OSError):
                    folder.rmdir()
        except BaseException:
            config_require(False, "ROLLBACK_WEB")
        raise


def web_project(req):
    action = req["action"]
    if action == "targets":
        return php_targets()
    path = target(dict(kind="nginx", path=req["path"]))
    if action == "report":
        data, st = current_file(path)
        config_require(data is not None, "CHANGED")
        return site_report(path, data, st)
    config_require(action in ("create", "switch", "log", "prepareDelete", "delete"))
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
