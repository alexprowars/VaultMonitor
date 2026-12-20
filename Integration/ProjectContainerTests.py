"""Exercise the actual bundled script composition against disposable Debian services."""
import http.client
import json
import os
from pathlib import Path
import subprocess
import sys
import time

if not (Path("/.dockerenv").is_file() and os.environ.get("VM_DISPOSABLE_WEB") == "1"):
    sys.exit("Run this only inside the disposable project test container.")

tools = {"web": ["ConfigStore", "ConfigFiles", "PHPRuntime", "SiteReport", "SiteDatabase", "WebTool"],
         "cache": ["PHPRuntime", "OPcacheTool"], "config": ["ConfigStore", "ConfigFiles", "ConfigTool"],
         "pool": ["ConfigStore", "FPMTool"]}
source = {k: "\n".join(Path("/tmp/" + file + ".py").read_text() for file in files) for k, files in tools.items()}


def request(tool, action, error=None, **args):
    p = subprocess.run(["python3", "-I", "-c", source[tool]], input=json.dumps(dict(action=action, **args)),
                       text=True, capture_output=True, timeout=40)
    if error:
        assert p.returncode and error in p.stderr, (error, p.returncode, p.stderr)
    else:
        assert p.returncode == 0, (tool, action, p.stderr)
        if p.stdout.strip() and (tool != "pool" or action == "list"):
            return json.loads(p.stdout)


def restore(file, kind):
    item = next(row for row in request("config", "list") if row["path"] == str(file))
    args = dict(id=item["id"], path=str(file))
    p = request("config", "preview", **args)
    assert p["kind"] == kind
    request("config", "restore", **args, previous=p.get("previous"), text=p["text"])


# The container has no systemd. Translate only the application reload action.
helper = Path("/usr/local/bin/systemctl")
helper.write_text('#!/bin/sh\n[ "$*" = "--no-ask-password reload nginx" ] || exit 1\nexec nginx -s reload\n')
helper.chmod(0o755)
site = Path("/etc/nginx/sites-available/dev/shop.example.org.conf")
site.parent.mkdir()
root = Path("/var/www/shop.example.org")
link = Path("/etc/nginx/sites-enabled/dev-shop.example.org.conf")
target = next(t for t in request("web", "targets") if t["name"] == "www")
assert target["live"]
cache = dict(version="8.4", pool="www", endpoint=target["endpoint"])
assert request("cache", "status", **cache)["enabled"]
assert request("cache", "reset", **cache)["reset"]
assert not list(Path("/run").glob(".vm-opcache-*"))
print("PASS live OPcache query and reset through PHP-FPM, private probe removed", flush=True)
for sapi in ["cli", "fpm"]:
    path = Path("/etc/php/8.4") / sapi / "php.ini"
    original = path.read_text()
    args = dict(path=str(path), previous=original, kind=sapi)
    request("config", "save", "VM_CONFIG_INI", text=original + "\n[broken\n", **args)
    assert path.read_text() == original
    request("config", "save", text=original + "\nmemory_limit=312M\n", **args)
    request("config", "save", "VM_CONFIG_CHANGED", text=original, **args)
    restore(path, sapi)
    assert path.read_text() == original
print("PASS independent CLI and FPM php.ini, validation failure, stale writes and history", flush=True)
pool = Path("/etc/php/8.4/fpm/pool.d/shop.conf")
request("pool", "create", version="8.4", name="shop",
        fields={"listen":"/run/php/shop.sock","user":"www-data","group":"www-data","pm":"ondemand","pm.max_children":"2"})
record = next(p for p in request("pool", "list", version="8.4")["pools"] if p["name"] == "shop")
request("pool", "delete", version="8.4", name="shop", revision=record["revision"], file=pool.name)
assert not pool.exists()
restore(pool, "fpm")
assert pool.exists()
subprocess.run(["kill", "-USR2", Path("/run/php/php8.4-fpm.pid").read_text().strip()], check=True)
time.sleep(0.8)
args = dict(domain="shop.example.org", path=str(site), root=str(root), target=target, tls=False,
            database="mysql", dbName="shopdb")
request("web", "create", **args)
assert link.resolve() == site and root.is_dir()
subprocess.run(["mariadb", "shopdb", "-e", "SELECT 1"], check=True)
request("web", "create", "VM_CONFIG_EXISTS", **args)
(root / "index.php").write_text("<?php echo 'hello';")
site.write_text(site.read_text().replace("    location / {", """
    location = /health { access_log off; return 204; }
    location /assets/ { access_log off; return 404; }
    location / {"""))
subprocess.run(["nginx", "-t"], check=True)
subprocess.run(["nginx", "-s", "reload"], check=True)
time.sleep(0.4)
for uri, code in [("/",200),("/missing.php",404),("/health",204),("/assets/missing.jpg",404)]:
    conn = http.client.HTTPConnection("127.0.0.1")
    conn.request("GET",uri,headers={"Host":"shop.example.org"})
    reply = conn.getresponse()
    content = reply.read()
    assert reply.status == code and (code != 200 or content == b"hello"), (reply.status, content)
    conn.close()
report = request("web", "report", path=str(site))
assert report["statistics"]["counts"] == [0,1,0,1,0], report
assert report["statistics"]["hasExclusions"]
print("PASS server access log counts two requests, excludes two locations with access_log off", flush=True)
assert report["statistics"]["bytes"] > 5
before = site.read_text()
change = dict(path=str(site), enabled=True, revision=report["revision"],
              target=next(t for t in report["targets"] if t["name"] == "shop"))
request("web", "switch", **change)
assert "unix:/run/php/shop.sock" in site.read_text()
request("web", "switch", "VM_CONFIG_CHANGED", **change)
restore(site, "nginx")
assert site.read_text() == before
print("PASS Nginx, MariaDB, real HTTP/PHP requests, per-site stats, pool change and restore", flush=True)
link.unlink()
request("config", "save", "VM_CONFIG_NGINX", kind="nginx", path=str(site), previous=before, text=before + "bad_directive;")
assert site.read_text() == before and not link.exists()
new_site = site.with_name("two.example.org.conf")
other = dict(args, domain="two.example.org", path=str(new_site), root="/var/www/two")
request("web", "create", "VM_CONFIG_DB", **other)
assert not new_site.exists() and not Path("/var/www/two").exists()
subprocess.run(["runuser", "-u", "postgres", "--", "createuser", "-d", "root"], check=True)
# Emulate issuance with a disposable self-signed certificate. No external domains contacted.
certbot = Path("/usr/local/bin/certbot")
certbot.write_text("""#!/bin/sh
set -e
[ "$1" = certonly ] && [ "$2" = --webroot ] && [ "$6" = two.example.org ] || exit 1
folder=/etc/letsencrypt/live/two.example.org
mkdir -p "$folder"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=two.example.org -keyout "$folder/privkey.pem" -out "$folder/fullchain.pem"
""")
certbot.chmod(0o755)
other.update(database="postgres", dbName="shopdata", tls=True, email="dev@example.org", terms=True)
request("web", "create", **other)
assert "listen 443 ssl" in new_site.read_text()
subprocess.run(["psql", "-X", "-w", "-d", "shopdata", "-c", "SELECT 1"], check=True)
print("PASS disabled-site validation, failed database rollback, PostgreSQL and HTTPS with local test certificate", flush=True)

# Only disposable users/databases. Exercise real application logins and DDL.
subprocess.run(["runuser", "-u", "postgres", "--", "psql", "-X", "-c", "ALTER ROLE root CREATEROLE"], check=True)
secret = "aB8'\\;_$!Тест"


def query(args, sql, env=None, fail=False):
    p = subprocess.run(args, input=sql + "\n", text=True, capture_output=True, timeout=15, env=env)
    if fail:
        assert p.returncode != 0
    else:
        assert p.returncode == 0, (args, p.returncode)
    return p.stdout.strip()


def provision(engine, domain, name, user, error=None):
    path = site.with_name(domain + ".conf")
    req = dict(args, domain=domain, path=str(path), root="/var/www/" + domain,
               database=engine, dbName=name, dbLogin=dict(name=user, password=secret))
    request("web", "create", error, **req)
    assert path.exists() == (error is None)
    assert (link.parent / ("dev-" + path.name)).exists() == (error is None)
    if path.exists():
        assert secret not in path.read_text()


admin = ["mariadb", "--batch", "--skip-column-names"]
query(admin, "CREATE DATABASE appXsql;")
provision("mysql", "sql.example.org", "app_sql", "web_sql")
client = admin + ["-u", "web_sql"]
login = dict(os.environ, MYSQL_PWD=secret)
assert query(client + ["app_sql"], "CREATE TABLE demo(i int); INSERT INTO demo VALUES(9); SELECT i FROM demo;", login) == "9"
query(client + ["appXsql"], "SELECT 1;", login, fail=True)
query(client, "CREATE DATABASE outside;", login, fail=True)
provision("mysql", "taken.example.org", "unused_sql", "web_sql", "VM_CONFIG_DB_USER")
assert query(admin, "SHOW DATABASES LIKE 'unused_sql';") == ""
provision("mysql", "collision.example.org", "app_sql", "new_sql", "VM_CONFIG_DB")
assert query(admin, "SELECT COUNT(*) FROM mysql.user WHERE User='new_sql';") == "0"
assert query(client + ["app_sql"], "SELECT i FROM demo;", login) == "9"
print("PASS MariaDB localhost, password, DDL, literal underscore, conflicts and rollback", flush=True)

psql = ["psql", "-X", "-w", "-v", "ON_ERROR_STOP=1", "-qAt"]
provision("postgres", "pg.example.org", "app_pg", "WebRole")
pg = psql + ["-h", "127.0.0.1", "-U", "WebRole", "-d", "app_pg"]
login = dict(os.environ, PGPASSWORD=secret)
assert query(pg, "CREATE TABLE public.demo(i int); INSERT INTO public.demo VALUES(7); SELECT i FROM public.demo;", login) == "7"
query(pg, "CREATE DATABASE outside;", login, fail=True)
query(pg, "CREATE ROLE outside;", login, fail=True)
query(pg[:-1] + ["shopdata"], "CREATE TABLE public.outside(i int);", login, fail=True)
provision("postgres", "taken.example.org", "unused_pg", "WebRole", "VM_CONFIG_DB_USER")
assert query(psql + ["-d", "postgres"], "SELECT count(*) FROM pg_database WHERE datname='unused_pg';") == "0"
provision("postgres", "collision.example.org", "app_pg", "new_pg", "VM_CONFIG_DB")
assert query(psql + ["-d", "postgres"], "SELECT count(*) FROM pg_roles WHERE rolname='new_pg';") == "0"
assert query(pg, "SELECT i FROM public.demo;", login) == "7"
print("PASS PostgreSQL login, schema permissions, role limits, conflicts and rollback", flush=True)

sql_site = site.with_name("sql.example.org.conf")
sql_link = link.parent / "dev-sql.example.org.conf"
asset = Path("/var/www/sql.example.org/index.html")
asset.write_text("retained")
original = sql_site.read_bytes()
delete = dict(path=str(sql_site), enabled=True, link=str(sql_link))
preview = request("web", "prepareDelete", **delete)
assert preview["domains"] == ["sql.example.org"] and sql_link.resolve() == sql_site
invalid = Path("/etc/nginx/conf.d/check-rollback.conf")
invalid.write_text("bad_directive;")
request("web", "delete", "VM_CONFIG_NGINX", **delete, revision=preview["revision"])
assert sql_site.read_bytes() == original and sql_link.resolve() == sql_site
invalid.unlink()
preview = request("web", "prepareDelete", **delete)
request("web", "delete", **delete, revision=preview["revision"])
assert not sql_site.exists() and not os.path.lexists(sql_link)
assert asset.read_text() == "retained" and pool.exists()
assert query(client + ["app_sql"], "SELECT i FROM demo;", dict(os.environ, MYSQL_PWD=secret)) == "9"
assert "server_name sql.example.org;" not in subprocess.check_output(["nginx", "-T"], text=True)
restore(sql_site, "nginx")
assert sql_site.read_bytes() == original and not os.path.lexists(sql_link)
subprocess.run(["nginx", "-t"], check=True)
print("PASS Nginx delete, rollback, reload, site files and DB retained, disabled restore from history", flush=True)
