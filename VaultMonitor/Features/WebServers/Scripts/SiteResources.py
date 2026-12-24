"""Resolve optional deletion targets on the server. No client-supplied paths or service names."""
from types import SimpleNamespace


# Certificates and database names can be shared by disabled sites too.
def other_configs(site):
    seen = {site}

    def failed(error):
        raise error

    for folder in ("sites-available", "sites-enabled", "conf.d"):
        base = NGINX / folder
        if not base.exists():
            continue
        for parent, directories, files in os.walk(base, onerror=failed):
            for name in directories:
                child = Path(parent) / name
                if child.is_symlink():
                    raise OSError(None, "Symlinked configuration directory", str(child))
            for name in files:
                file = (Path(parent) / name).resolve(strict=True)
                if file in seen:
                    continue
                seen.add(file)
                yield file, reference_text(file)


def reference_text(file):
    # This file is only searched, never replaced. Hard links are safe to read.
    with open(file, "rb", opener=lambda name, flags: os.open(name, flags | os.O_NOFOLLOW | os.O_NONBLOCK)) as src:
        st = os.fstat(src.fileno())
        if not stat.S_ISREG(st.st_mode) or st.st_size > CONFIG_LIMIT:
            raise OSError(None, "Unsupported configuration file", str(file))
        data = src.read(CONFIG_LIMIT + 1)
        if len(data) != st.st_size or b"\0" in data:
            raise OSError(None, "Invalid configuration file", str(file))
        return data.decode("utf8", "replace")


def overlaps(root, path):
    return root.is_relative_to(path) or path.is_relative_to(root)


@lru_cache(maxsize=1)
def nginx_prefix():
    try:
        version = checked(["/usr/sbin/nginx", "-V"], "NGINX", capture=True)
        match = re.search(rb"(?:^|\s)--prefix=(/[^\s]+)", version.stderr)
        return Path(os.fsdecode(match[1])) if match else None
    except (OSError, SystemExit, subprocess.TimeoutExpired):
        return None


def root_conflict(root, value):
    # A variable in an unrelated tree (e.g. /usr/share/docs/$1) cannot
    # refer to the project. Reject only overlaps and unresolved paths.
    if not value.startswith("/"):
        if value.startswith("$") or not (prefix := nginx_prefix()):
            return "dynamicRoot"
        value = str(prefix / value)
    literal, variable, tail = value.partition("$")
    if variable:
        if ".." in tail.split("/"):
            return "dynamicRoot"
        literal = literal.rsplit("/", 1)[0] or "/"
    path = Path(literal)
    if overlaps(root, path) or overlaps(root, path.resolve()):
        return "dynamicRoot" if variable else "shared"
    return None


class References:
    def __init__(self, texts):
        self.roots, self.domains, self.ports, self.contents = [], set(), set(), []
        for source, text in texts:
            self.contents.append(text)
            rows = directives(text)
            variables = ServerValues(rows)
            for block, key, args, _ in rows:
                values = [arg[0].strip("\"'") for arg in args]
                if key == "server_name":
                    self.domains.update(value.lower() for value in values)
                if key in ("root", "alias") and values:
                    for value in variables.candidates(block, args[0][0]):
                        self.roots.append((source, value, args[0]))
                if key == "proxy_pass" and values:
                    match = re.match(r"https?://(?:127\.0\.0\.1|localhost|\[::1\]):(\d+)(?:/|$)", values[0])
                    if match:
                        self.ports.add(int(match[1]))

    def folder_conflict(self, root):
        for source, value, token in self.roots:
            reason = root_conflict(root, value)
            if reason:
                return dict(reason=reason, source=source, line=token.string.count("\n", 0, token.start()) + 1)
        return None

    def used(self, value):
        return any(value in text for text in self.contents)


def contains_mount(root, *, include_root=True):
    # st_dev alone does not distinguish bind mounts of the same filesystem.
    with open("/proc/self/mountinfo", encoding="utf8", errors="replace") as mounts:
        for line in mounts:
            mount = re.sub(r"\\([0-7]{3})", lambda m: chr(int(m[1], 8)), line.split()[4])
            if Path(mount).is_relative_to(root) and (include_root or Path(mount) != root):
                return True
    return False


def folder_restriction(root):
    if (not root.is_absolute() or not web_directory(root) or root == Path("/var/www/html")
            or (root.is_relative_to(HOMES) and len(root.relative_to(HOMES).parts) <= 2)
            or not all(re.fullmatch(r"[a-zA-Z0-9_-][a-zA-Z0-9_.-]*", part) for part in root.parts[1:])
            or any(p.is_relative_to(root) for p in (NGINX, UNIT_DIR, SUPERVISOR_DIR, VERSION_HOME, PHP_ROOT, CERTS))):
        return "folder"
    if root.resolve(strict=True) != root:
        return "linkedRoot"
    if not root.is_dir():
        return "missingRoot"
    if contains_mount(root):
        return "mount"
    if not shutil.rmtree.avoids_symlink_attacks:
        return "unsafeRemoval"
    return None


def database_command(row):
    # Restrict deletion to the local server. Never read credentials from the project.
    validate_link(row)
    if row["engine"] == "mysql":
        client = shutil.which("mariadb") or shutil.which("mysql")
        config_require(client, "DB")
        return [client, "--protocol=socket", "--batch", "--skip-column-names", "--raw"]
    return ["psql", "-X", "-w", "-h", "/var/run/postgresql", "-v", "ON_ERROR_STOP=1", "-qAt", "-d", "postgres"]


def database_identity(row):
    args = database_command(row)
    name = row["name"]
    if row["engine"] == "mysql":
        query = f"SELECT @@datadir FROM information_schema.schemata WHERE BINARY schema_name = '{name}';"
        directory = db_run(args, "DB", query.encode()).decode().strip()
        config_require(directory.startswith("/") and "\n" not in directory, "DB")
        # A re-created schema with the same name must be reviewed again.
        path = Path(directory) / name.replace("-", "@002d")
        info = path.lstat()
        config_require(stat.S_ISDIR(info.st_mode), "DB")
        return [str(path), info.st_dev, info.st_ino, info.st_ctime_ns]
    query = f"SELECT oid FROM pg_database WHERE datname = '{name}' AND NOT datistemplate;"
    oid = db_run(args, "DB", query.encode()).strip()
    config_require(oid.isdigit(), "DB")
    return int(oid)


def other_databases(file, row):
    for other in file.parent.iterdir():
        if other == file or other.suffix != ".json":
            continue
        meta, _ = read_record(other)
        db = meta["database"]
        validate_link(db)
        if db["engine"] == row["engine"]:
            yield db


def shared_database(file, row):
    return any(db["name"].casefold() == row["name"].casefold() for db in other_databases(file, row))


def generated_services(domain, kind, text, layout):
    # Re-render the wizard template to distinguish our unit/group from a custom
    # program with a similar name. The working directory must match the vhost.
    supervised = kind == "supervisor"
    folder = re.search(r"^(?:directory|WorkingDirectory)=(/[^\n]+)$", text, re.M)
    user = re.search(r"^(?:user|User)=([a-zA-Z_][a-zA-Z0-9_.-]*\$?)$", text, re.M)
    group = re.search(r"^Group=(\d+)$", text, re.M)
    config_require(folder and user and user[1] != "root", "SERVICE")
    plan = SimpleNamespace(domain=domain, root=Path(folder[1]), user=user[1],
                           pool_identity=SimpleNamespace(gid=int(group[1])) if group else None,
                           opt=dict(processManager="supervisor" if supervised else "systemd"))
    if layout["proxyPort"]:
        entry = re.search(r"^.*=/usr/bin/node ([A-Za-z0-9_./-]+)$", text, re.M)
        config_require(entry and ".." not in Path(entry[1]).parts and layout["runtime"] == "proxy", "SERVICE")
        plan.kind = "node"
        plan.opt.update(entry=entry[1], port=layout["proxyPort"])
    else:
        php = re.search(r"^.*=/usr/bin/php(\d+\.\d+) artisan ", text, re.M)
        config_require(php and layout["pool"] and str(plan.root / "public") == layout["root"], "SERVICE")
        plan.kind, plan.version = "laravel", php[1]
        plan.opt.update(queue="artisan queue:work" in text, scheduler="artisan schedule:" in text)
    return plan.root, SiteServices(plan, render_only=True)


class SiteResources:
    def __init__(self, path, text):
        self.path, self.text = path, text
        self.layout = site_layout(text)
        self.domains = self.layout["domains"]
        self.domain = self.domains[0] if self.domains else None
        self.items, self.files, self.workers = {}, {}, set()
        self.metadata = self.root = self.database = self.certificate = None
        self.db_identity = self.login = None
        self.references = self.scan_source = None

    def add(self, key, label, identity=None, reason=None, paths=None, source=None, line=None):
        item = dict(id=key, target=label)
        if reason:
            item["reason"] = reason
            if source:
                item["source"] = str(source)
                if line:
                    item["line"] = line
        else:
            if paths:
                self.files[key] = paths
                identity = [(str(p), site_stamp(st)) for p, st in paths]
            binding = [str(self.path), self.domains, key, label, identity]
            item["revision"] = hashlib.sha256(json.dumps(binding, sort_keys=True).encode()).hexdigest()
        self.items[key] = item

    def inspect(self):
        try:
            self.references = References(other_configs(self.path))
        except (SystemExit, OSError, UnicodeError, RuntimeError) as error:
            self.scan_source = getattr(error, "filename", None)
        self.inspect_database()
        if self.database and self.database.get("user"):
            self.inspect_login()
        self.inspect_certificate()
        self.inspect_pool()
        if self.domain:
            self.inspect_auth()
            self.inspect_services()
        self.inspect_folder()
        return list(self.items.values())

    def inspect_database(self):
        file = site_record(self.path, self.domains)
        if not os.path.lexists(file):
            return
        label = "MySQL / PostgreSQL"
        try:
            row = linked_database(self.path, self.domains)
            config_require(row and self.domains and site_stamp(file.lstat()) == row["revision"], "CHANGED")
            self.metadata = (file, file.lstat())
            self.database = row
            label = ("MySQL" if row["engine"] == "mysql" else "PostgreSQL") + " · " + row["name"]
            if shared_database(file, row):
                return self.add("database", label, reason="shared")
            self.db_identity = database_identity(row)
            self.add("database", label, [row, self.db_identity])
        except (SystemExit, OSError, ValueError, TypeError, KeyError, AttributeError):
            self.add("database", label, reason="unverified")

    def inspect_login(self):
        row = self.database
        label = ("MySQL · " + row["user"] + "@localhost" if row["engine"] == "mysql"
                 else "PostgreSQL · " + row["user"])
        try:
            reason, login = site_login(self.metadata[0], row)
            if reason:
                return self.add("dbUser", label, reason=reason)
            if login["needsDatabase"] and "revision" not in self.items["database"]:
                return self.add("dbUser", label, reason="dependentLogin")
            if self.db_identity is None:
                self.db_identity = database_identity(row)
            self.login = login
            self.add("dbUser", label, [row, self.db_identity, login])
            if login["needsDatabase"]:
                self.items["dbUser"]["needsDatabase"] = True
        except (SystemExit, OSError, ValueError, TypeError, KeyError, AttributeError, IndexError):
            self.add("dbUser", label, reason="unverified")

    def inspect_certificate(self):
        chains = self.layout["certificates"]
        if not chains:
            return
        label = ", ".join(sorted(chains))
        try:
            config_require(len(chains) == 1, "CERT")
            chain = Path(label)
            name = chain.parent.name
            keys = {args[0][0].strip("\"'") for _, k, args, _ in directives(self.text)
                    if k == "ssl_certificate_key" and len(args) == 1}
            config_require(chain.parent.parent == CERTS and chain.name == "fullchain.pem"
                           and keys == {str(chain.parent / "privkey.pem")} and self.references, "CERT")
            if self.references.used(str(chain.parent) + "/"):
                return self.add("certificate", label, reason="shared")
            identity = certificate_identity(name)
            names = set(identity["domains"].lower().split())
            if not names or not names.issubset(self.domains):
                return self.add("certificate", label, reason="shared")
            self.certificate = identity
            self.add("certificate", label, identity)
        except (SystemExit, OSError, ValueError, IndexError, subprocess.TimeoutExpired):
            self.add("certificate", label, reason="unverified")

    def inspect_pool(self):
        endpoint = self.layout["pool"]
        if not endpoint:
            return
        label = endpoint
        try:
            matches = [p for p in php_targets() if p["endpoint"] == endpoint]
            config_require(len(matches) == 1 and self.references, "POOL")
            row = matches[0]
            name, version = row["name"], row["version"]
            label = f"PHP {version} · {name}"
            if self.references.used(endpoint.removeprefix("unix:")):
                return self.add("pool", label, reason="shared")
            if name == "www" or endpoint != f"unix:/run/php/vm-{version}-{name}.sock":
                return self.add("pool", label, reason="custom")
            file = PHP_ROOT / version / "fpm/pool.d" / (name + ".conf")
            config_require(file.resolve() == file, "POOL")
            data, st = current_file(file)
            config_require(data and re.findall(r"^\s*\[([^]]+)\]", data.decode(), re.M) == [name]
                           and not re.search(rb"^\s*include\s*=", data, re.M | re.I), "POOL")
            self.php = version
            self.add("pool", label, paths=[(file, st)])
        except (OSError, UnicodeError, RuntimeError, SystemExit):
            self.add("pool", label, reason="unverified")

    def inspect_auth(self):
        auth = AUTH_DIR / self.domain
        if not any(k == "auth_basic_user_file" and args and args[0][0].strip("\"'") == str(auth)
                   for _, k, args, _ in directives(self.text)):
            return
        try:
            config_require(self.references and auth.resolve() == auth, "AUTH")
            _, st = current_file(auth)
            config_require(st, "AUTH")
            self.add("auth", str(auth), reason="shared" if self.references.used(str(auth)) else None, paths=[(auth, st)])
        except (SystemExit, OSError, RuntimeError):
            self.add("auth", str(auth), reason="unverified")

    def inspect_services(self):
        group = "vaultmonitor-" + self.domain
        self.group = group
        for kind in ("queue", "scheduler", "node", "supervisor"):
            file = (SUPERVISOR_DIR / (group + ".conf") if kind == "supervisor" else
                    UNIT_DIR / (group + "-" + kind + ".service"))
            if not os.path.lexists(file):
                continue
            self.workers.add(kind)
            label = str(file)
            try:
                config_require(file.resolve() == file and self.references, "SERVICE")
                data, _ = current_file(file)
                root, service = generated_services(self.domain, kind, data.decode(), self.layout)
                config_require(file in service.files, "SERVICE")
                paths = []
                for p, expected in service.files.items():
                    config_require(p.resolve() == p, "SERVICE")
                    contents, st = current_file(p)
                    config_require(contents == expected.encode(), "SERVICE")
                    paths.append((p, st))
                self.root = root
                if self.domain in self.references.domains or self.layout["proxyPort"] in self.references.ports:
                    self.add(kind, label, reason="shared")
                    continue
                if kind == "supervisor":
                    self.programs = {group + ":" + name for name in service.enabled}
                    config_require(supervisor_running(), "SUPERVISOR")
                    label = group + " · " + ", ".join(n.removeprefix(group + "-") for n in service.enabled)
                elif kind == "scheduler":
                    label = file.name + " + " + file.with_suffix(".timer").name
                self.add(kind, label, paths=paths)
            except (OSError, UnicodeError, RuntimeError, SystemExit, AttributeError):
                self.add(kind, label, reason="unverified")

    def inspect_folder(self):
        root = self.root
        public = self.layout["root"]
        if root is None and public and self.layout["runtime"] in ("php", "static"):
            root = Path(public)
            # Never infer a parent just from its name. Require a framework marker.
            if root.name == "public" and self.layout["pool"] and "location = /index.php" in self.text and (
                    (root.parent / "artisan").is_file() or (root.parent / "bin/console").is_file()):
                root = root.parent
        if root is None:
            return
        label = str(root)
        try:
            reason = folder_restriction(root)
            if reason:
                return self.add("files", label, reason=reason)
            if public and self.layout["runtime"] != "proxy" and Path(public).resolve(strict=True) != Path(public):
                return self.add("files", label, reason="linkedRoot", source=public)
            if self.references is None:
                return self.add("files", label, reason="configScan", source=self.scan_source)
            conflict = self.references.folder_conflict(root)
            if conflict:
                return self.add("files", label, **conflict)
            for key in sorted(self.workers):
                if not self.items[key].get("revision"):
                    reason = "shared" if self.items[key].get("reason") == "shared" else "workerCheck"
                    return self.add("files", label, reason=reason, source=self.items[key]["target"])
            worker = self.other_worker(root)
            if worker:
                return self.add("files", label, reason="shared", source=worker)
            self.root, self.root_stat = root, root.lstat()
            self.add("files", label, site_stamp(self.root_stat))
        except FileNotFoundError as error:
            self.add("files", label, reason="missingRoot", source=error.filename)
        except (OSError, RuntimeError, SystemExit, IndexError) as error:
            self.add("files", label, reason="folderCheck", source=getattr(error, "filename", None))

    def other_worker(self, root):
        own = {p for key in self.workers for p, _ in self.files.get(key, [])}
        for folder, suffix in ((UNIT_DIR, ".service"), (SUPERVISOR_DIR, ".conf")):
            if not folder.is_dir():
                continue
            for file in folder.iterdir():
                if file in own or file.suffix != suffix or not file.is_file():
                    continue
                text = reference_text(file.resolve())
                for value in re.findall(r"^\s*(?:WorkingDirectory|directory)\s*=\s*(-?/[^\n]+)", text, re.M):
                    other = Path(value.strip().lstrip("-").strip('"'))
                    if other != Path("/") and overlaps(root, other.resolve()):
                        return file
        return None
