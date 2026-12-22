"""Review and remove only the explicitly linked local database login."""


def mysql_login(row):
    user, name = row["user"], row["name"]
    if not valid_site_login(user, True):
        return "protectedLogin", None
    args = database_command(row)
    server = db_run(args, "DB_USER", b"SELECT VERSION(); SHOW GLOBAL VARIABLES LIKE 'partial_revokes';").splitlines()
    maria = b"MariaDB" in server[0]
    db = name if b"partial_revokes\ton" in [s.lower() for s in server[1:]] else name.replace("_", "\\_")
    # Inspect grants without fetching password columns or SHOW GRANTS output.
    account = f"BINARY User = '{user}' AND Host = 'localhost'"
    if maria:
        marker = f"(SELECT JSON_VALUE(Priv, '$.password_last_changed') FROM mysql.global_priv WHERE {account})"
        elevated = f"EXISTS (SELECT 1 FROM mysql.roles_mapping WHERE {account}) OR is_role = 'Y'"
    else:
        marker = "UNIX_TIMESTAMP(password_last_changed)"
        elevated = f"""EXISTS (SELECT 1 FROM mysql.global_grants WHERE {account}) OR
            EXISTS (SELECT 1 FROM mysql.role_edges WHERE (TO_USER='{user}' AND TO_HOST='localhost')
                                                   OR (FROM_USER='{user}' AND FROM_HOST='localhost'))"""
    query = f"""SELECT COALESCE({marker}, 0), HEX(plugin),
        (CURRENT_USER() = '{user}@localhost' OR {elevated} OR
         EXISTS (SELECT 1 FROM information_schema.USER_PRIVILEGES
                 WHERE GRANTEE = CONCAT(QUOTE('{user}'),'@',QUOTE('localhost')) AND PRIVILEGE_TYPE <> 'USAGE') OR
         EXISTS (SELECT 1 FROM mysql.proxies_priv WHERE {account} OR (Proxied_user='{user}' AND Proxied_host='localhost'))),
        (EXISTS (SELECT 1 FROM mysql.db WHERE {account} AND (HEX(Db) <> '{db.encode().hex().upper()}' OR Grant_priv='Y')) OR
         EXISTS (SELECT 1 FROM mysql.tables_priv WHERE {account}) OR
         EXISTS (SELECT 1 FROM mysql.columns_priv WHERE {account}) OR
         EXISTS (SELECT 1 FROM mysql.procs_priv WHERE {account})),
        EXISTS (SELECT 1 FROM mysql.db WHERE {account})
        FROM mysql.user WHERE {account};"""
    marker, plugin, protected, other, granted = db_run(args, "DB_USER", query.encode()).strip().split(b"\t")
    if protected == b"1":
        return "protectedLogin", None
    if other == b"1":
        return "otherAccess", None
    config_require(protected == other == b"0" and granted == b"1", "DB_USER")
    # Avoid orphaning an object that runs under this account as DEFINER.
    owners = " UNION ".join(f"SELECT HEX({schema}_SCHEMA) FROM information_schema.{table} "
                            f"WHERE DEFINER='{user}@localhost'" for table, schema in
                            [("VIEWS", "TABLE"), ("TRIGGERS", "TRIGGER"), ("ROUTINES", "ROUTINE"), ("EVENTS", "EVENT")])
    schemas = set(db_run(args, "DB_USER", (owners + ";").encode()).splitlines())
    if schemas - {name.encode().hex().upper().encode()}:
        return "otherAccess", None
    return None, dict(identity=[marker.decode(), plugin.decode()], needsDatabase=bool(schemas))


def postgres_login(row, after_drop=False):
    user, name = row["user"], row["name"]
    if not valid_site_login(user, False) or user.lower() == "root":
        return "protectedLogin", None
    args = database_command(row)
    if not after_drop:
        args[-1] = name
    # The wizard grants access to the named database and its public schema.
    # Do not reassign objects or revoke rights to any other database or role.
    query = f"""WITH login AS (SELECT * FROM pg_catalog.pg_roles WHERE rolname='{user}'),
        deps AS (SELECT d.*, (d.classid='pg_database'::regclass AND d.objid=db.oid) AS site_db,
                     (d.dbid=db.oid) AS inside
                 FROM pg_catalog.pg_shdepend d
                 LEFT JOIN pg_catalog.pg_database db ON db.datname='{name}'
                 WHERE d.refclassid='pg_authid'::regclass AND d.refobjid=(SELECT oid FROM login))
        SELECT oid, (rolsuper OR rolcreaterole OR rolcreatedb OR rolreplication OR rolbypassrls OR NOT rolcanlogin
                     OR rolname IN (current_user,session_user))::int,
            (EXISTS (SELECT 1 FROM deps WHERE (site_db OR inside) IS NOT TRUE)
             OR EXISTS (SELECT 1 FROM pg_catalog.pg_auth_members m
                        WHERE m.member=login.oid OR m.grantor=login.oid OR
                          (m.roleid=login.oid AND NOT (m.member=current_user::regrole AND m.admin_option))))::int,
            (EXISTS (SELECT 1 FROM deps WHERE deptype <> 'a' OR NOT (site_db OR
                    (inside AND classid='pg_namespace'::regclass AND objid='public'::regnamespace))))::int,
            (EXISTS (SELECT 1 FROM deps WHERE site_db OR inside))::int
        FROM login;"""
    oid, protected, other, owned, linked = db_run(args, "DB_USER", query.encode()).strip().split(b"|")
    if protected == b"1":
        return "protectedLogin", None
    if other == b"1":
        return "otherAccess", None
    config_require(oid.isdigit() and protected == other == b"0" and owned in (b"0", b"1")
                   and linked == (b"0" if after_drop else b"1"), "DB_USER")
    return None, dict(identity=int(oid), needsDatabase=owned == b"1")


def site_login(file, row, after_drop=False):
    validate_link(row)
    for linked in other_databases(file, row):
        if linked.get("user"):
            if linked["user"].casefold() == row["user"].casefold():
                return "sharedLogin", None
        elif linked["name"].casefold() == row["name"].casefold():
            # A second site links the same database but did not record its login.
            return "unknownLogin", None
    return mysql_login(row) if row["engine"] == "mysql" else postgres_login(row, after_drop)


def drop_site_login(resources, database_removed):
    row = resources.database
    reason, login = site_login(resources.metadata[0], row, after_drop=database_removed)
    config_require(not reason and login["identity"] == resources.login["identity"]
                   and not login["needsDatabase"], "DELETE_CHANGED")
    if not database_removed:
        config_require(database_identity(row) == resources.db_identity, "DELETE_CHANGED")
    args = database_command(row)
    user = row["user"]
    if row["engine"] == "mysql":
        db_run(args, "DB_USER", f"DROP USER '{user}'@'localhost';\n".encode())
    else:
        statements = []
        if not database_removed:
            args[-1] = row["name"]
            statements += [f'REVOKE ALL ON SCHEMA public FROM "{user}";',
                           f'REVOKE ALL ON DATABASE "{row["name"]}" FROM "{user}";']
        statements.append(f'DROP ROLE "{user}";')
        # If any dependency still exists, roll back both scoped REVOKEs.
        db_run(args + ["-1", "-f", "-"], "DB_USER", "\n".join(statements).encode())
