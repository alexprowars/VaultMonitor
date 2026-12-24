"""Local server options. The client never supplies a path, SQL or a complete option file."""
import hashlib
import shutil

MYSQL_ROOT = Path("/etc/mysql")
MYSQL_KEYS = ("character_set_server", "collation_server", "sql_mode", "innodb_file_per_table",
              "innodb_buffer_pool_size", "tmp_table_size", "max_connections", "slow_query_log", "long_query_time")
MYSQL_MODES = {"STRICT_TRANS_TABLES", "ONLY_FULL_GROUP_BY", "NO_ENGINE_SUBSTITUTION", "NO_BACKSLASH_ESCAPES"}
MYSQL_ALIASES = {"log_slow_query": "slow_query_log", "log_slow_query_time": "long_query_time",
                 "tmp_memory_table_size": "tmp_table_size"}


def mysql_paths(kind):
    # Debian's my.cnf may itself be an alternatives link. Never replace that link.
    return [MYSQL_ROOT / directory / filename
            for directory in (kind + ".conf.d", "conf.d")
            for filename in ("custom.cnf", "z-vaultmonitor.cnf")]


def mysql_path(kind):
    main = (MYSQL_ROOT / "my.cnf").resolve()
    config_require(main.parent == MYSQL_ROOT, "MYSQL_PATH")
    data, _ = current_file(main)
    folders = {Path(p.decode()) for p in re.findall(rb"(?m)^[ \t]*!includedir[ \t]+([^ \t\r\n#]+)", data or b"")}
    paths = [p for p in mysql_paths(kind) if p.parent in folders and p.parent.is_dir()]
    config_require(paths, "MYSQL_PATH")
    path = next((p for p in paths if os.path.lexists(p)), paths[0].parent / "z-vaultmonitor.cnf")
    return clean_path(str(path))


def mysql_client():
    client = shutil.which("mysql") or shutil.which("mariadb")
    config_require(client, "MYSQL_CLIENT")
    return [client, "--protocol=SOCKET"]


def mysql_query(sql):
    result = subprocess.run([*mysql_client(), "--batch", "--skip-column-names", "--raw",
                             "--binary-mode", "--default-character-set=utf8mb4"],
                            input=sql.encode(), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=15)
    config_require(result.returncode == 0, "MYSQL_CLIENT")
    return result.stdout.decode().splitlines()


def mysql_server():
    names = ", ".join("'" + k + "'" for k in (*MYSQL_KEYS, *MYSQL_ALIASES, "version", "socket"))
    rows = mysql_query("SHOW GLOBAL VARIABLES WHERE Variable_name IN (" + names + ");\n"
                       "SHOW COLUMNS FROM information_schema.COLLATION_CHARACTER_SET_APPLICABILITY LIKE 'FULL_COLLATION_NAME';")
    values = {row[0].lower(): row[1] for row in (line.split("\t") for line in rows) if len(row) == 2}
    # MariaDB's UCA 1400 collations are shared across character sets. Only the
    # applicability table has their full per-charset names on newer versions.
    full = any(row.upper().startswith("FULL_COLLATION_NAME\t") for row in rows)
    column = "FULL_COLLATION_NAME" if full else "COLLATION_NAME"
    table = "COLLATION_CHARACTER_SET_APPLICABILITY" if full else "COLLATIONS"
    rows = mysql_query(f"SELECT CHARACTER_SET_NAME, {column} FROM information_schema.{table} "
                       f"WHERE CHARACTER_SET_NAME IS NOT NULL ORDER BY CHARACTER_SET_NAME, IS_DEFAULT DESC, {column};")
    collations = {}
    for row in rows:
        fields = row.split("\t")
        if len(fields) == 2 and all(re.fullmatch(r"[a-zA-Z0-9_]+", v) for v in fields):
            collations.setdefault(fields[0], []).append(fields[1])
    for alias, key in MYSQL_ALIASES.items():
        if alias in values:
            values.setdefault(key, values[alias])
    config_require(all(k in values for k in (*MYSQL_KEYS, "version", "socket")) and collations, "MYSQL_CLIENT")
    kind = "mariadb" if "mariadb" in values["version"].lower() else "mysql"
    return kind, values, collations


def mysql_option(name):
    name = name.lower().replace("-", "_")
    return MYSQL_ALIASES.get(name, name)


def mysql_parse(text, kind):
    # Only touch simple directives in server groups. Keep client settings, comments,
    # unknown options, spelling and line endings, including a final [client] section.
    lines = text.splitlines(keepends=True)
    sections = {"mysqld", "server"}
    if kind == "mariadb":
        sections.update(("mariadb", "mariadbd"))
    group, insert, entries = "", None, {}
    for index, line in enumerate(lines):
        header = re.match(r"\s*\[([^]]+)\]", line)
        if header:
            group = header[1].strip()
            if group == "mysqld":
                insert = index + 1
            continue
        if group not in sections:
            continue
        match = re.fullmatch(r"([ \t]*)([\w-]+)(?:[ \t]*=[ \t]*([^#;\r\n]*?))?([ \t]*(?:[#;][^\r\n]*)?)(\r?\n)?", line)
        if not match:
            continue
        key = mysql_option(match[2])
        if key not in MYSQL_KEYS:
            continue
        config_require(key not in entries, "MYSQL_CONFLICT")
        value = "ON" if match[3] is None else match[3].strip().strip("'\"")
        if key in ("innodb_buffer_pool_size", "tmp_table_size"):
            size = re.fullmatch(r"([0-9]{1,20})([KMGT]?)", value.upper())
            config_require(size, "MYSQL_CONFLICT")
            exponent = ("", "K", "M", "G", "T").index(size[2])
            value = str(int(size[1]) * 1024 ** exponent)
        elif key in ("character_set_server", "collation_server"):
            value = value.lower()
        elif key == "sql_mode":
            value = ",".join(mode.strip().upper() for mode in value.split(","))
        elif key == "max_connections":
            config_require(re.fullmatch(r"[0-9]{1,6}", value), "MYSQL_CONFLICT")
            value = str(int(value))
        if key in ("innodb_file_per_table", "slow_query_log"):
            config_require(value.upper() in ("ON", "OFF", "1", "0", "TRUE", "FALSE"), "MYSQL_CONFLICT")
            value = "ON" if value.upper() in ("ON", "1", "TRUE") else "OFF"
        entries[key] = (index, match, value)
    return lines, entries, insert


def mysql_patch(parsed, changes):
    lines, entries, insert = parsed
    newline = "\r\n" if lines and lines[0].endswith("\r\n") else "\n"
    extra = []
    for key, value in changes.items():
        if key not in entries:
            config_require(value is not None, "MYSQL_CONFLICT")
            extra.append(key + " = " + value + newline)
            continue
        index, match, _ = entries[key]
        suffix = match[4] + (match[5] or "")
        if value is None:
            lines[index] = suffix if match[4].strip() else ""
        else:
            separator = " " if suffix.startswith(("#", ";")) else ""
            lines[index] = match[1] + match[2] + " = " + value + separator + suffix
    if extra:
        if insert is None:
            insert = 0
            extra.insert(0, "[mysqld]" + newline)
        elif not lines[insert - 1].endswith("\n"):
            lines[insert - 1] += newline
        lines[insert:insert] = extra
    return "".join(lines).encode()


def mysql_changes(changes, snapshot):
    config_require(isinstance(changes, dict) and changes and changes.keys() <= set(MYSQL_KEYS), "MYSQL_VALUE")
    values = snapshot["values"]
    charset = changes.get("character_set_server", values["character_set_server"])
    if "character_set_server" in changes or "collation_server" in changes:
        config_require(isinstance(charset, str) and changes.get("collation_server") in snapshot["collations"].get(charset, []),
                       "MYSQL_VALUE")
    for key, value in changes.items():
        if value is None:
            config_require(key == "sql_mode" and snapshot["explicitMode"], "MYSQL_VALUE")
            continue
        config_require(isinstance(value, str) and len(value) <= 1024, "MYSQL_VALUE")
        if key == "sql_mode" and value:
            allowed = MYSQL_MODES.union(values["sql_mode"].upper().split(","))
            config_require(re.fullmatch(r"[A-Z0-9_]+(,[A-Z0-9_]+)*", value) and
                           set(value.split(",")) <= allowed, "MYSQL_VALUE")
            mysql_query("SET SESSION sql_mode='" + value + "';")
        elif key in ("innodb_file_per_table", "slow_query_log"):
            config_require(value in ("ON", "OFF"), "MYSQL_VALUE")
        elif key == "max_connections":
            minimum = 10 if snapshot["kind"] == "mariadb" else 1
            config_require(re.fullmatch(r"[0-9]{1,6}", value) and minimum <= int(value) <= 100000, "MYSQL_VALUE")
        elif key in ("innodb_buffer_pool_size", "tmp_table_size"):
            low = 5 * 1024 * 1024 if key == "innodb_buffer_pool_size" else 1024
            config_require(re.fullmatch(r"[0-9]{1,19}", value) and low <= int(value) < 2**63, "MYSQL_VALUE")
            for suffix, unit in (("G", 1024**3), ("M", 1024**2)):
                if int(value) % unit == 0:
                    changes[key] = str(int(value) // unit) + suffix
                    break
        elif key == "long_query_time":
            config_require(re.fullmatch(r"[0-9]{1,8}(\.[0-9]{1,6})?", value) and float(value) <= 31536000, "MYSQL_VALUE")
    return changes


def mysql_daemon(maria):
    daemon = shutil.which("mariadbd" if maria else "mysqld", path="/usr/sbin:/usr/bin")
    config_require(daemon, "MISSING")
    return daemon


def mysql_validate(kind, changes):
    # Do not assume a lexicographic !includedir order. Check that the selected
    # options actually win in the installed server's option-file reader.
    main = "--defaults-file=" + str(MYSQL_ROOT / "my.cnf")
    maria = kind == "mariadb"
    groups = ["mysqld", "server"] + (["mariadb", "mariadbd"] if maria else [])
    output = checked(["my_print_defaults", main, *groups], "MYSQL_CHECK", capture=True).stdout
    effective = {}
    for line in output.decode().splitlines():
        if line.startswith("--"):
            name, _, value = line[2:].partition("=")
            effective[mysql_option(name)] = value
    for key, value in changes.items():
        if value is not None:
            config_require(effective.get(key) == value, "MYSQL_CONFLICT")
    check = ["--verbose", "--help"] if maria else ["--validate-config"]
    result = checked([mysql_daemon(maria), main, *check], "MYSQL_CHECK")
    config_require(b"[ERROR]" not in result.stderr, "MYSQL_CHECK")


def mysql_settings(req):
    kind, live, collations = mysql_server()
    path = mysql_path(kind)
    data, _ = current_file(path)
    text = (data or b"").decode()
    parsed = mysql_parse(text, kind)
    entries = parsed[1]
    values = {k: entries[k][2] if k in entries else live[k] for k in MYSQL_KEYS}
    charset = values["character_set_server"]
    if "collation_server" not in entries and charset in collations and charset != live["character_set_server"]:
        values["collation_server"] = collations[charset][0]
    # A revision covers the file, the selected server and all fallback values.
    revision = hashlib.sha256(json.dumps([str(path), live, data is not None, text], sort_keys=True).encode()).hexdigest()
    snapshot = dict(kind=kind, version=live["version"], path=str(path), revision=revision, values=values,
                    collations=collations, explicitMode="sql_mode" in entries)
    if req["action"] == "mysqlSettings":
        return snapshot
    config_require(req["action"] == "mysqlSave" and req["revision"] == revision, "CHANGED")
    changes = mysql_changes(req["changes"], snapshot)
    updated = mysql_patch(parsed, changes)
    change(dict(action="mysqlSave", previous=text if data is not None else None),
           dict(path=str(path), kind=kind, changes=changes), path, updated)
