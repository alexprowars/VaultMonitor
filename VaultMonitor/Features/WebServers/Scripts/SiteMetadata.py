"""Optional database association, private to the SSH account. No login credentials."""
def site_record(path, domains):
    key = uuid.uuid5(uuid.NAMESPACE_URL, str(path) + "\n" + "\n".join(sorted(domains)))
    return VERSION_HOME.parent / "sites" / (str(key) + ".json")


def linked_database(path, domains):
    file = site_record(path, domains)
    if not os.path.lexists(file):
        return None
    home = file.parent
    config_require(home.resolve() == home and home.stat().st_uid == os.geteuid()
                   and not home.stat().st_mode & 0o077, "PRIVATE")
    meta, _ = read_record(file)
    config_require(meta["schemaVersion"] == 1 and meta["config"] == str(path)
                   and sorted(meta["domains"]) == sorted(domains), "CHANGED")
    row = meta["database"]
    validate_link(row)
    return dict(engine=row["engine"], name=row["name"], user=row.get("user"),
                revision=site_stamp(file.lstat()))


def validate_link(row):
    mysql = row["engine"] == "mysql"
    config_require(mysql or row["engine"] == "postgres", "DB")
    config_require(re.fullmatch(r"[a-zA-Z0-9_][a-zA-Z0-9_-]{0,63}" if mysql else r"[a-zA-Z_][a-zA-Z0-9_-]{0,62}", row["name"])
                   and row["name"].lower() not in ("mysql", "performance_schema", "information_schema", "sys",
                                                  "postgres", "template0", "template1")
                   and (mysql or not row["name"].lower().startswith("pg_")), "DB")
    if row.get("user") is not None:
        config_require(re.fullmatch(r"[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,62}", row["user"]), "DB_USER")


def save_link(path, domains, row, revision):
    config_require(domains, "SITE")
    file = site_record(path, domains)
    home = file.parent
    config_require(home.resolve() == home, "PRIVATE")
    home.mkdir(parents=True, mode=0o700, exist_ok=True)
    st = home.lstat()
    config_require(stat.S_ISDIR(st.st_mode) and st.st_uid == os.geteuid() and not st.st_mode & 0o077, "PRIVATE")
    old = linked_database(path, domains)
    config_require((old and old["revision"]) == revision, "CHANGED")
    if row is None:
        config_require(old, "CHANGED")
        file.unlink()
        return
    validate_link(row)
    private_record(file, dict(schemaVersion=1, config=str(path), domains=domains,
                              database=dict(engine=row["engine"], name=row["name"], user=row.get("user"))))
