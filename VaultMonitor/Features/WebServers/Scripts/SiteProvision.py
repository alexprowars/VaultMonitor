"""Plan without side effects. Provision only on an explicit create request."""
import grp
import pwd
from typing import NamedTuple


class PoolAccount(NamedTuple):
    user: str
    uid: int
    gid: int


def pool_account(target):
    # Read PHP-FPM's effective settings, including includes and $pool substitutions.
    # The dump may contain env[] secrets. Keep it local and extract only this pool.
    result = checked(["/usr/sbin/php-fpm" + target["version"], "-tt"], "POOL", capture=True)
    fields = {}
    selected = False
    for line in (result.stderr + result.stdout).decode("utf8", "replace").splitlines():
        entry = line.partition("NOTICE:")[2].strip()
        if entry.startswith("[") and entry.endswith("]"):
            selected = entry == "[" + target["name"] + "]"
        elif selected:
            key, sep, value = entry.partition(" = ")
            if sep and key in ("user", "group", "listen"):
                fields[key] = value
    listen = fields.get("listen", "")
    endpoint = target["endpoint"]
    config_require(endpoint.removeprefix("unix:") == listen or
                   (listen.isdigit() and endpoint == "127.0.0.1:" + listen), "POOL")
    try:
        user = fields["user"]
        account = pwd.getpwuid(int(user)) if user.isdigit() else pwd.getpwnam(user)
        group = fields.get("group", "undefined")
        gid = account.pw_gid
        if group != "undefined":
            gid = int(group) if group.isdigit() else grp.getgrnam(group).gr_gid
    except (KeyError, ValueError, OverflowError):
        config_require(False, "POOL_ACCOUNT")
    config_require(account.pw_uid > 0 and account.pw_gid > 0 and gid > 0
                   and re.fullmatch(r"[a-zA-Z_][a-zA-Z0-9_.-]*\$?", account.pw_name), "POOL_ACCOUNT")
    return PoolAccount(account.pw_name, account.pw_uid, gid)


def pool_template(version, name, user, opt):
    config_require(PHP_VERSION.fullmatch(version) and re.fullmatch(r"[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,62}", name)
                   and name.lower() != "global", "POOL")
    path = PHP_ROOT / version / "fpm/pool.d" / (name + ".conf")
    sock = Path(f"/run/php/vm-{version}-{name}.sock")
    config_require(path.parent.is_dir() and path.parent.resolve() == path.parent and not os.path.lexists(path)
                   and not os.path.lexists(sock) and not any(p["name"] == name for p in php_targets(version)), "POOL")
    size = opt.get("uploadMB", 64)
    return path, "unix:" + str(sock), f"""[{name}]
user = {user}
group = {user}
listen = {sock}
listen.owner = www-data
listen.group = www-data
listen.mode = 0660
pm = ondemand
pm.max_children = 5
pm.process_idle_timeout = 10s
pm.max_requests = 500
php_admin_value[upload_max_filesize] = {size}M
php_admin_value[post_max_size] = {size + 8}M
php_admin_value[max_execution_time] = {opt.get("timeout", 60)}
"""


class SitePlan:
    def __init__(self, req, path):
        self.req, self.path, self.opt = req, path, req.get("options", {})
        opt = self.opt
        self.kind, self.names = validate_options(req)
        self.domain = self.names[0]
        self.tls = req["tls"]
        self.issue = self.tls and not opt.get("certificate")
        config_require(path.name == self.domain + ".conf", "SITE")
        self.link = NGINX / "sites-enabled" / "-".join(path.relative_to(NGINX / "sites-available").parts)
        config_require(self.link.parent.resolve() == self.link.parent and len(self.link.name.encode()) <= 255
                       and not os.path.lexists(self.link) and not os.path.lexists(path), "EXISTS")
        self.user = opt.get("systemUser") or "www-data"
        if opt.get("systemUser"):
            config_require(not any(row.pw_name == self.user for row in pwd.getpwall())
                           and not any(row.gr_name == self.user for row in grp.getgrall()), "SITE_USER")
        self.root = self.public = None
        if self.kind not in REMOTE_KINDS and (self.kind != "customTemplate" or req.get("root")):
            self.root = clean_path(req["root"])
            config_require(web_directory(self.root) and re.fullmatch(r"/[a-zA-Z0-9_./-]+", str(self.root))
                           and all(not p.startswith(".") for p in self.root.parts), "ROOT")
            self.public = self.root / "public" if self.kind in ("laravel", "symfony") else self.root
            config_require(self.public.resolve() == self.public, "ROOT")
        self.challenge = self.public if self.kind not in (*REMOTE_KINDS, "node", "customTemplate") else Path("/var/www") / ("vm-acme-" + self.domain)
        self.endpoint = self.pool = self.pool_identity = None
        self.version = opt.get("poolVersion")
        if self.version:
            self.pool, self.endpoint, self.pool_text = pool_template(self.version, opt["poolName"], self.user, opt)
        elif req.get("target"):
            needs_account = self.kind in ("laravel", "wordpress")
            self.endpoint = verify_pool(req["target"], check=not needs_account and req["action"] != "preview")
            self.version = req["target"]["version"]
            if needs_account:
                self.pool_identity = pool_account(req["target"])
                self.user = self.pool_identity.user
        if self.kind == "wordpress":
            config_require(shutil.which("wp") and (not self.root.exists() or
                           (self.root.is_dir() and not any(self.root.iterdir()))), "WP")
            config_require(shutil.which("php"), "WP_PHP")
            checked(["php", "-r", "exit(extension_loaded('mysqli') && class_exists('ZipArchive') ? 0 : 1);"], "WP_PHP")
        if self.kind == "node":
            entry = self.root / opt["entry"]
            config_require(entry.is_file() and entry.resolve() == entry and NODE_BINARY.is_file(), "NODE")
        self.laravel = LaravelInstall(self) if opt.get("installLaravel") else None
        if self.kind in ("laravel", "symfony") and not self.laravel:
            index = self.public / "index.php"
            config_require(index.is_file() and index.resolve() == index,
                           "LARAVEL_INDEX" if self.kind == "laravel" else "FRAMEWORK")
        self.services = SiteServices(self)
        if self.services.files and self.kind == "laravel" and not self.laravel:
            artisan = self.root / "artisan"
            config_require(artisan.is_file() and artisan.resolve() == artisan
                           and (PHP_BIN / ("php" + self.version)).is_file(), "FRAMEWORK")
        if self.issue:
            config_require(req.get("terms") is True and re.fullmatch(r"[a-zA-Z0-9_+.][a-zA-Z0-9_+.-]*@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,63}", req["email"])
                           and not os.path.lexists(CERTS / self.domain) and shutil.which("certbot"), "CERT")
        if opt.get("basicUser"):
            config_require(AUTH_DIR.resolve() == AUTH_DIR and not os.path.lexists(AUTH_DIR / self.domain), "AUTH")
        self.text = render_site(self)

    @property
    def site_url(self):
        domain = self.domain
        canonical = self.opt.get("canonical")
        if canonical in ("www", "bare"):
            domain = ("www." if canonical == "www" else "") + domain.removeprefix("www.")
        return ("https://" if self.tls else "http://") + domain

    def preview(self):
        files = [{"path": str(self.path), "text": self.text}]
        if self.pool:
            files.append(dict(path=str(self.pool), text=self.pool_text))
        files.extend(dict(path=str(path), text=data) for path, data in self.services.files.items())
        # Include choices that don't appear in an Nginx file, without binding or storing passwords.
        choices = {k: self.req.get(k) for k in ("options", "root", "database", "dbName", "linkDatabase", "email", "terms")}
        choices["dbUser"] = (self.req.get("dbLogin") or {}).get("name")
        if self.kind == "customTemplate":
            choices["target"] = self.req.get("target")
        choices["poolIdentity"] = self.pool_identity
        if self.laravel:
            choices["laravelVersion"] = self.laravel.major
            choices["composer"] = self.laravel.composer
        revision = hashlib.sha256(json.dumps([files, choices], sort_keys=True).encode()).hexdigest()
        return dict(files=files, revision=revision, poolUser=self.user if self.pool_identity else None,
                    laravelVersion=choices.get("laravelVersion"))


class SiteSetup:
    def __init__(self, plan):
        self.plan = plan
        self.undo = contextlib.ExitStack()
        self.created = []
        self.keep_user = False

    def mkdir(self, root):
        for folder in [*reversed(root.parents), root]:
            if os.path.lexists(folder):
                config_require(folder.is_dir() and folder.resolve() == folder, "ROOT")
            else:
                folder.mkdir(mode=0o755)
                self.created.append(folder)
                self.undo.callback(self.remove_empty, folder)

    @staticmethod
    def remove_empty(folder):
        with contextlib.suppress(OSError):
            folder.rmdir()

    def install(self, path, contents, mode=0o644, gid=0):
        st = publish(path, contents.encode(), None, dict(uid=os.geteuid(), gid=gid, mode=mode))
        self.undo.callback(publish, path, None, st, None)

    def grant(self, folder, writable=False):
        # Only the named project directories. Never recursively chown existing files.
        fd = os.open(folder, os.O_DIRECTORY | os.O_NOFOLLOW | os.O_RDONLY)
        try:
            before = os.fstat(fd)
            gid = self.plan.pool_identity.gid if self.plan.pool_identity and self.plan.kind == "laravel" else self.account.pw_gid
            if folder in self.created:
                os.fchown(fd, self.account.pw_uid, gid)
            elif writable:
                os.fchown(fd, -1, gid)
                os.fchmod(fd, stat.S_IMODE(before.st_mode) | 0o2070)
                self.undo.callback(self.restore, folder, before)
        finally:
            os.close(fd)

    @staticmethod
    def restore(folder, before):
        fd = os.open(folder, os.O_DIRECTORY | os.O_NOFOLLOW | os.O_RDONLY)
        try:
            config_require(os.path.samestat(os.fstat(fd), before), "ROLLBACK_WEB")
            os.fchown(fd, -1, before.st_gid)
            os.fchmod(fd, stat.S_IMODE(before.st_mode))
        finally:
            os.close(fd)

    def remove_user(self):
        if not self.keep_user:
            checked(["userdel", self.plan.user], "ROLLBACK_WEB")

    def prepare(self):
        p = self.plan
        opt = p.opt
        if opt.get("systemUser"):
            checked(["useradd", "--system", "--user-group", "--no-create-home", "--home-dir",
                     str(p.root or "/nonexistent"), "--shell", "/usr/sbin/nologin", p.user], "SITE_USER")
            self.undo.callback(self.remove_user)
        if p.root:
            if p.laravel:
                empty_project(p.root)
            self.mkdir(p.root if p.laravel else p.public)
            if opt.get("systemUser") or p.kind in ("laravel", "wordpress", "symfony"):
                self.account = pwd.getpwnam(p.user)
                if p.root in self.created or p.kind == "wordpress" or p.laravel:
                    self.grant(p.root, writable=p.kind == "wordpress" or bool(p.laravel))
                if p.kind == "laravel" and not p.laravel:
                    for relative in ("storage", "storage/app", "storage/logs", "storage/framework",
                                     "storage/framework/cache", "storage/framework/cache/data", "storage/framework/sessions",
                                     "storage/framework/views", "bootstrap/cache"):
                        folder = p.root / relative
                        self.mkdir(folder)
                        self.grant(folder, writable=True)
                if p.kind == "symfony" and p.pool:
                    folder = p.root / "var"
                    self.mkdir(folder)
                    self.grant(folder, writable=True)
        if p.issue and not p.laravel:
            self.mkdir(p.challenge)
        if p.pool:
            unit = "php" + p.version + "-fpm"
            self.undo.callback(systemctl, "reload", unit)
            self.install(p.pool, p.pool_text)
            checked(["/usr/sbin/php-fpm" + p.version, "-t"], "POOL")
            systemctl("reload", unit)
            sock = Path(p.endpoint.removeprefix("unix:"))
            for _ in range(50):
                if sock.is_socket():
                    break
                time.sleep(0.1)
            config_require(sock.is_socket(), "POOL")
        if opt.get("basicUser"):
            password = p.req.get("basicPassword", "")
            config_require(isinstance(password, str) and 1 <= len(password.encode()) <= 255
                           and not re.search(r"[\x00-\x1f\x7f]", password), "AUTH")
            result = subprocess.run(["openssl", "passwd", "-6", "-stdin"], input=(password + "\n").encode(),
                                    capture_output=True, timeout=10)
            config_require(result.returncode == 0 and result.stdout.startswith(b"$6$"), "AUTH")
            self.mkdir(AUTH_DIR)
            self.install(AUTH_DIR / p.domain, opt["basicUser"] + ":" + result.stdout.decode(), 0o640,
                         grp.getgrnam("www-data").gr_gid)
        if p.kind == "node":
            with socket.socket() as test:
                try:
                    test.bind(("127.0.0.1", opt["port"]))
                except OSError:
                    config_require(False, "NODE")

    def start_services(self):
        self.plan.services.activate(self)
        if self.plan.kind == "node":
            for _ in range(50):
                try:
                    with socket.create_connection(("127.0.0.1", self.plan.opt["port"]), timeout=0.25):
                        return
                except OSError:
                    time.sleep(0.1)
            config_require(False, "NODE")

    def wordpress(self, database):
        p = self.plan
        admin = p.req.get("wpPassword", "")
        config_require(database and database.login and isinstance(admin, str) and len(admin) >= 8 and len(admin.encode()) <= 255
                       and not re.search(r"[\x00-\x1f\x7f]", admin), "WP")
        cli = shutil.which("wp")
        config_require(cli and not any(p.root.iterdir()) and not (p.root.parent / "wp-config.php").exists(), "WP")
        with tempfile.TemporaryDirectory() as cache:
            os.chown(cache, self.account.pw_uid, self.account.pw_gid)

            def wp(reason, *args, secret=None):
                command = ["runuser", "-u", p.user, "--", "env", "-i", "PATH=/usr/bin:/bin:/usr/local/bin",
                           "HOME=" + cache, "WP_CLI_CACHE_DIR=" + cache, cli, "--path=" + str(p.root), *args]
                result = subprocess.run(command, cwd=cache, input=(secret + "\n").encode() if secret else b"",
                                        umask=0o077 if reason == "WP_CONFIG" else 0o022,
                                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=180)
                config_require(result.returncode == 0, reason)
            try:
                wp("WP_DOWNLOAD", "core", "download")
            finally:
                self.keep_user = any(p.root.iterdir())
            wp("WP_CONFIG", "config", "create", "--dbname=" + database.name, "--dbuser=" + database.login["name"],
               "--dbhost=localhost", "--skip-check", "--prompt=dbpass", secret=database.login["password"])
            checked(["runuser", "-u", p.user, "--", "chmod", "600", str(p.root / "wp-config.php")], "WP_CONFIG")
            database.create()
            wp("WP_INSTALL", "core", "install", "--url=" + p.site_url,
               "--title=" + p.domain, "--admin_user=" + p.opt["wpAdmin"], "--admin_email=" + p.opt["wpEmail"],
               "--skip-email", "--prompt=admin_password", secret=admin)
