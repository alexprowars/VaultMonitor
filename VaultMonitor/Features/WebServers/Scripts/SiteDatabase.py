"""Provision the wizard's new database and optional local application login."""
import shutil
import subprocess
import re


def db_run(args, reason, data=b""):
    # SQL diagnostics may echo a statement containing the supplied password.
    # Use a private stdin pipe and return only fixed error identifiers.
    try:
        result = subprocess.run(args, input=data, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                timeout=30, start_new_session=True)
    except (OSError, subprocess.TimeoutExpired):
        config_require(False, "DB_UNCERTAIN")
    config_require(result.returncode == 0, reason)
    return result.stdout


class SiteDatabase:
    def __init__(self, req):
        self.engine, self.name = req["database"], req["dbName"]
        config_require(self.engine in ("mysql", "postgres")
                       and re.fullmatch(r"[a-zA-Z_][a-zA-Z0-9_]{0,62}", self.name)
                       and not self.name.lower().startswith("pg_")
                       and self.name.lower() not in ("mysql", "sys", "information_schema", "performance_schema",
                                                     "postgres", "template0", "template1"), "DB")
        self.login = req.get("dbLogin")
        self.mysql = self.engine == "mysql"
        if self.mysql:
            client = shutil.which("mariadb") or shutil.which("mysql")
            config_require(client, "DB")
            self.client = [client, "--batch", "--skip-column-names", "--raw", "--binary-mode",
                           "--default-character-set=utf8mb4"]
        else:
            config_require(shutil.which("createdb") and (self.login is None or shutil.which("psql")), "DB")
            self.client = ["psql", "-X", "-w", "-v", "ON_ERROR_STOP=1"]
        if self.login is None:
            return
        config_require(isinstance(self.login, dict), "DB_USER")
        user, password = self.login.get("name"), self.login.get("password")
        config_require(isinstance(user, str) and isinstance(password, str) and 1 <= len(password.encode()) <= 255
                       and not re.search(r"[\x00-\x1f\x7f-\x9f]", password), "DB_USER")
        if self.mysql:
            config_require(re.fullmatch(r"[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,31}", user)
                           and user.lower() not in ("root", "mysql", "mariadb.sys", "debian-sys-maint")
                           and not user.lower().startswith("mysql."), "DB_USER")
            self.account = f"'{user}'@'localhost'"
        else:
            config_require(re.fullmatch(r"[a-zA-Z_][a-zA-Z0-9_-]{0,62}", user)
                           and not user.lower().startswith("pg_")
                           and user.lower() not in ("postgres", "public", "current_role", "current_user",
                                                    "session_user", "none"), "DB_USER")
            self.account = f'"{user}"'

    def create_login(self):
        password = self.login["password"]
        if self.mysql:
            # NO_BACKSLASH_ESCAPES plus doubled quotes keeps password data literal.
            literal = password.replace("'", "''")
            sql = ("SET SESSION sql_mode='NO_BACKSLASH_ESCAPES';\n"
                   f"CREATE USER {self.account} IDENTIFIED BY '{literal}';\n")
            db_run(self.client, "DB_USER", sql.encode())
        else:
            # psql reads both prompts from stdin without a tty. The role and
            # password are set in one transaction, without plaintext SQL.
            db_run(self.client + ["-d", "postgres", "-1", "-c", f"CREATE ROLE {self.account} LOGIN",
                                  "-c", f"\\password {self.account}"], "DB_USER", (password + "\n").encode() * 2)

    def grant(self):
        if self.mysql:
            # An underscore in a grant is a wildcard unless partial_revokes
            # is enabled. Never grant a similarly named database by accident.
            mode = db_run(self.client, "DB_GRANT", b"SHOW GLOBAL VARIABLES LIKE 'partial_revokes';\n")
            db = self.name if mode.strip().lower() == b"partial_revokes\ton" else self.name.replace("_", "\\_")
            sql = f"GRANT ALL PRIVILEGES ON `{db}`.* TO {self.account};\n"
            db_run(self.client, "DB_GRANT", sql.encode())
        else:
            sql = (f'GRANT CONNECT, CREATE, TEMPORARY ON DATABASE "{self.name}" TO {self.account};\n'
                   f'GRANT USAGE, CREATE ON SCHEMA public TO {self.account};\n')
            db_run(self.client + ["-d", self.name, "-1", "-f", "-"], "DB_GRANT", sql.encode())

    def undo_login(self):
        if self.mysql:
            db_run(self.client, "DB_CLEANUP", f"DROP USER {self.account};\n".encode())
        else:
            db_run(self.client + ["-d", "postgres", "-c", f"DROP ROLE {self.account}"], "DB_CLEANUP")

    def create(self):
        if self.login is not None:
            # No IF NOT EXISTS: a prior account must never be granted rights,
            # have its password changed, or be removed during rollback.
            self.create_login()
        try:
            if self.mysql:
                db = f"`{self.name}`"
                db_run(self.client, "DB", f"CREATE DATABASE {db} CHARACTER SET utf8mb4;\n".encode())
            else:
                db_run(["createdb", "--no-password", self.name], "DB")
            if self.login is not None:
                self.grant()
        except SystemExit as error:
            # A database may already have clients or data. Never DROP DATABASE.
            if self.login is not None and error.code != "VM_CONFIG_DB_UNCERTAIN":
                self.undo_login()
            raise
