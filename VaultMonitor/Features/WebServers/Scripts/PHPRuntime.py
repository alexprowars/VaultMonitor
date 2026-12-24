"""Identify the local FastCGI endpoints declared by Debian PHP-FPM pools."""
from pathlib import Path
import re

PHP_ROOT = Path("/etc/php")
PHP_VERSION = re.compile(r"[0-9]{1,2}\.[0-9]{1,2}")
SOCKET_NAME = re.compile(r"/[a-zA-Z0-9_./-]+")
POOL_NAME = re.compile(r"[a-zA-Z0-9_][a-zA-Z0-9_.-]*")


def php_targets(version=None, *, with_path=False):
    targets = []
    directories = [PHP_ROOT / version] if version else sorted(PHP_ROOT.glob("*"), reverse=True)
    for install in directories:
        if not PHP_VERSION.fullmatch(install.name) or install.resolve() != install:
            continue
        for file in sorted((install / "fpm/pool.d").glob("*.conf")):
            if file.name.startswith(".") or file.is_symlink() or not file.is_file() or file.stat().st_size > 2097152:
                continue
            pool = None
            try:
                lines = file.read_text().splitlines()
            except (OSError, UnicodeError):
                continue
            for line in lines:
                line = line.partition(";")[0].strip()
                if line.startswith("["):
                    pool = line[1:-1].strip() if line.endswith("]") else None
                    continue
                key, sep, value = line.partition("=")
                if not pool or not POOL_NAME.fullmatch(pool) or pool.lower() == "global" or not sep or key.strip().lower() != "listen":
                    continue
                value = value.strip().strip('"').replace("$pool", pool)
                if SOCKET_NAME.fullmatch(value) and ".." not in Path(value).parts:
                    endpoint = "unix:" + value
                    live = Path(value).is_socket()
                elif re.fullmatch(r"(?:127\.0\.0\.1:|\[::1\]:)?[0-9]{1,5}", value) and 0 < int(value.split(":")[-1]) <= 65535:
                    endpoint = value if ":" in value else "127.0.0.1:" + value
                    live = None
                else:
                    continue
                targets.append(dict(version=install.name, name=pool, endpoint=endpoint, live=live))
                if with_path:
                    targets[-1]["path"] = file
    # A pool with repeated listen directives is ambiguous. Never let a stale
    # or duplicated target appear as an independent selection in the UI.
    keys = [(row["version"], row["name"]) for row in targets]
    return [row for row, key in zip(targets, keys) if keys.count(key) == 1]
