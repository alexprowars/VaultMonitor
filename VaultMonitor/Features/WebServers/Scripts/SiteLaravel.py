"""Prepare a Laravel install without downloading or writing anything during preview."""


def empty_project(root):
    config_require(root.resolve() == root and (not os.path.lexists(root) or
                   (root.is_dir() and not any(root.iterdir()))), "LARAVEL_FOLDER")


class LaravelInstall:
    def __init__(self, plan):
        self.root = plan.root
        empty_project(self.root)
        self.composer = shutil.which("composer")
        config_require(self.composer, "COMPOSER")
        self.php = PHP_BIN / ("php" + plan.version)
        version = tuple(map(int, plan.version.split(".")))
        config_require(self.php.is_file() and version >= (8, 2), "LARAVEL_PHP")
        self.major = 12 if version == (8, 2) else 13
        req = plan.req
        self.driver = {None: "sqlite", "mysql": "mysql", "postgres": "pgsql"}.get(req.get("database"))
        login = req.get("dbLogin")
        config_require(self.driver and ((self.driver == "sqlite" and login is None) or
                       (self.driver != "sqlite" and isinstance(login, dict) and login.get("name") and req.get("dbName"))),
                       "LARAVEL_DB")
        required = {"ctype", "curl", "dom", "fileinfo", "filter", "hash", "mbstring", "openssl", "pcre",
                    "pdo", "session", "tokenizer", "xml", "pdo_" + self.driver}
        for binary in (self.php, "/usr/sbin/php-fpm" + plan.version):
            output = checked([str(binary), "-m"], "LARAVEL_PHP", capture=True).stdout
            modules = set(output.decode("ascii", "ignore").lower().splitlines())
            missing = sorted(required - modules)
            if missing:
                config_require(False, "LARAVEL_MODULES:" + ",".join(missing))
            if binary == self.php:
                config_require("zip" in modules or shutil.which("unzip"), "LARAVEL_ZIP")
        self.url = plan.site_url

    def environment(self, database):
        lines = ["APP_NAME=Laravel", "APP_ENV=production", "APP_KEY=", "APP_DEBUG=false",
                 "APP_URL=" + self.url, "", "DB_CONNECTION=" + self.driver]
        if self.driver != "sqlite":
            # Keep credentials out of the preview, command line and process environment.
            def quoted(value):
                return '"' + re.sub(r'([\\\$"])', r'\\\1', value) + '"'
            lines += ["DB_HOST=" + ("localhost" if self.driver == "mysql" else "127.0.0.1"),
                      "DB_DATABASE=" + quoted(database.name),
                      "DB_USERNAME=" + quoted(database.login["name"]),
                      "DB_PASSWORD=" + quoted(database.login["password"])]
        return "\n".join(lines + ["", "SESSION_DRIVER=database", "QUEUE_CONNECTION=database", "CACHE_STORE=database", ""])

    def install(self, setup, database):
        account = setup.account
        uid = account.pw_uid
        gid = setup.plan.pool_identity.gid if setup.plan.pool_identity else account.pw_gid
        config_require(uid > 0 and gid > 0, "POOL_ACCOUNT")
        with tempfile.TemporaryDirectory(prefix="vaultmonitor-laravel-") as home:
            os.chown(home, uid, gid)
            stage = Path(home) / "project"
            env = dict(PATH="/usr/local/bin:/usr/bin:/bin", HOME=home, COMPOSER_HOME=home + "/composer")

            def run(args, reason, *, cwd=self.root, data=b"", timeout=60):
                try:
                    result = subprocess.run(args, cwd=cwd, env=env, input=data, timeout=timeout, umask=0o022,
                                            user=uid, group=gid, extra_groups=os.getgrouplist(account.pw_name, gid),
                                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                except (OSError, subprocess.TimeoutExpired):
                    config_require(False, reason)
                config_require(result.returncode == 0, reason)

            # No package scripts, plugins or default SQLite migrations during download.
            # A failed download leaves the destination empty so it can be retried.
            run([self.php, self.composer, "create-project", "--no-interaction", "--prefer-dist", "--no-progress",
                 "--no-dev", "--no-scripts", "--no-plugins", "laravel/laravel", str(stage), "^" + str(self.major) + ".0"],
                "LARAVEL_DOWNLOAD", cwd=home, timeout=480)
            config_require(all((stage / name).is_file() and (stage / name).resolve() == stage / name
                               for name in ("artisan", "public/index.php", "vendor/autoload.php")), "LARAVEL_DOWNLOAD")
            empty_project(self.root)
            try:
                run(["/bin/cp", "-Rn", str(stage) + "/.", str(self.root)], "LARAVEL_WRITE")
            finally:
                setup.keep_user = any(self.root.iterdir())
            # Exclusive creation as the pool account. Never let a privileged process
            # follow a site-controlled link while writing a password or key.
            write = """umask(0077);
                $env = fopen('.env', 'x');
                $data = stream_get_contents(STDIN);
                if (!$env || fwrite($env, $data) !== strlen($data)) exit(1);
                if ($argv[1] === 'sqlite' && !fopen('database/database.sqlite', 'x')) exit(1);"""
            run([self.php, "-r", write, self.driver], "LARAVEL_WRITE", data=self.environment(database).encode())
            run([self.php, "artisan", "package:discover", "--no-interaction"], "LARAVEL_SETUP")
            run([self.php, "artisan", "key:generate", "--force", "--no-interaction"], "LARAVEL_SETUP")
            if database:
                database.create()
            run([self.php, "artisan", "migrate", "--force", "--no-interaction"], "LARAVEL_MIGRATE")
