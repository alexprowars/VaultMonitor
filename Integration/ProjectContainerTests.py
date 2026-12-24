"""Exercise the actual bundled script composition against disposable Debian services."""
import base64
import http.client
import json
import os
from pathlib import Path
import socket
import ssl
import subprocess
import sys
import time

if not (Path("/.dockerenv").is_file() and os.environ.get("VM_DISPOSABLE_WEB") == "1"):
    sys.exit("Run this only inside the disposable project test container.")

tools = {"web": ["ConfigStore", "ConfigFiles", "PHPRuntime", "SiteReport", "SiteDashboard", "SiteReleases", "SiteMetadata", "SiteDatabase", "TemplateRenderer", "SiteTemplate", "SiteLaravel", "SupervisorRuntime", "SiteServices", "SiteProvision", "Certbot", "SiteResources", "SiteLogin", "SiteRemoval", "SiteBackup", "WebTool"],
         "cache": ["PHPRuntime", "OPcacheTool"], "config": ["ConfigStore", "ConfigFiles", "MySQLSettings", "ConfigTool"],
         "supervisor": ["ConfigStore", "SupervisorRuntime", "SupervisorTool"],
         "pool": ["ConfigStore", "FPMTool"]}
source = {k: "\n".join(Path("/tmp/" + file + ".py").read_text() for file in files) for k, files in tools.items()}


def request(tool, action, error=None, **args):
    # Match the app's stdin transport even when the worker exceeds Linux's single-argument limit.
    loader = "import sys; exec(compile(sys.stdin.buffer.read(int(sys.argv[1])), sys.argv[2], 'exec'))"
    p = subprocess.run(["python3", "-I", "-c", loader, str(len(source[tool].encode())), tool],
                       input=source[tool] + json.dumps(dict(action=action, **args)),
                       text=True, capture_output=True, timeout=720 if args.get("options", {}).get("kind") in ("wordpress", "laravel") else 40)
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
helper.write_text("""#!/bin/sh
case "$*" in
    "--no-ask-password reload nginx") exec nginx -s reload ;;
    "--no-ask-password reload php8.4-fpm") kill -USR2 "$(cat /run/php/php8.4-fpm.pid)" ;;
    *) exit 1 ;;
esac
""")
helper.chmod(0o755)
site = Path("/etc/nginx/sites-available/dev/shop.example.org.conf")
site.parent.mkdir()
home = Path("/home/dev")
home.mkdir(mode=0o751)
home_mode = home.stat().st_mode
root = home / "www/shop.example.org/public"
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
            database="mysql", dbName="shopdb", linkDatabase=True)
request("web", "create", **args)
assert link.resolve() == site and root.is_dir() and home.stat().st_mode == home_mode
assert "access_log /var/log/nginx/shop.example.org.access.log combined;" in site.read_text()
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
assert report["root"] == str(root)
assert report["statistics"]["counts"] == [0,1,0,1,0], report
assert report["statistics"]["hasExclusions"]
print("PASS server access log counts two requests, excludes two locations with access_log off", flush=True)
assert report["statistics"]["bytes"] > 5
assert report["database"]["name"] == "shopdb"
snapshot = request("web", "sites", paths=[str(site)], probe=True)[str(site)]
assert snapshot["summary"]["status"] == 200 and snapshot["summary"]["pool"]["name"] == "www", snapshot
assert snapshot["statistics"]["minutes"][-1] == 2, snapshot
assert request("web", "report", path=str(site))["statistics"]["counts"] == [0,1,0,1,0]
before = site.read_text()
change = dict(path=str(site), enabled=True, revision=report["revision"],
              target=next(t for t in report["targets"] if t["name"] == "shop"))
request("web", "switch", **change)
assert "unix:/run/php/shop.sock" in site.read_text()
request("web", "switch", "VM_CONFIG_CHANGED", **change)
restore(site, "nginx")
assert site.read_text() == before
print("PASS Nginx, MariaDB, HTTP/PHP from /home/dev/www, per-site stats, pool change and restore", flush=True)
link.unlink()
request("config", "save", "VM_CONFIG_NGINX", kind="nginx", path=str(site), previous=before, text=before + "bad_directive;")
assert site.read_text() == before and not link.exists()
new_site = site.with_name("two.example.org.conf")
other = dict(args, domain="two.example.org", path=str(new_site), root="/var/www/two")
request("web", "create", "VM_CONFIG_DB", **other)
assert not new_site.exists() and not Path("/var/www/two").exists()
assert len(list((Path.home()/".local/share/vaultmonitor/sites").glob("*.json"))) == 1
subprocess.run(["runuser", "-u", "postgres", "--", "createuser", "-d", "root"], check=True)
# Emulate issuance with a disposable self-signed certificate. No external domains contacted.
certbot = Path("/usr/local/bin/certbot")
certbot.write_text("""#!/bin/sh
set -e
[ "$1" = certonly ] && [ "$2" = --webroot ] && [ "$6" = two.example.org ] || exit 1
folder=/etc/letsencrypt/live/two.example.org
mkdir -p "$folder"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=two.example.org -addext "subjectAltName=DNS:two.example.org,DNS:secure.example.org,DNS:*.home.example.org" -keyout "$folder/privkey.pem" -out "$folder/fullchain.pem"
""")
certbot.chmod(0o755)
other.update(database="postgres", dbName="shopdata", tls=True, email="dev@example.org", terms=True)
request("web", "create", **other)
assert "listen 443 ssl" in new_site.read_text()
secure = request("web", "sites", paths=[str(new_site)])[str(new_site)]["summary"]
assert secure["tls"] and secure["expires"] > time.time() and secure["certificate"] == "two.example.org", secure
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
    req = dict(domain=domain, path=str(path), root="/var/www/" + domain, target=target, tls=False,
               database=engine, dbName=name, linkDatabase=True, dbLogin=dict(name=user, password=secret))
    request("web", "create", error, **req)
    assert path.exists() == (error is None)
    assert (link.parent / ("dev-" + path.name)).exists() == (error is None)
    if path.exists():
        assert secret not in path.read_text()


admin = ["mariadb", "--batch", "--skip-column-names"]
settings = request("config", "mysqlSettings")
assert settings["kind"] == "mariadb"
assert settings["values"]["collation_server"] in settings["collations"][settings["values"]["character_set_server"]]
request("config", "mysqlSave", revision=settings["revision"],
        changes=dict(character_set_server="latin1", collation_server="latin1_bin", sql_mode=""))
settings = request("config", "mysqlSettings")
assert settings["explicitMode"] and settings["values"]["sql_mode"] == ""
request("config", "mysqlSave", revision=settings["revision"], changes=dict(sql_mode=None))
assert not request("config", "mysqlSettings")["explicitMode"]
restore(settings["path"], "mariadb")
assert request("config", "mysqlSettings")["explicitMode"]
subprocess.run(["service", "mariadb", "restart"], check=True)
assert query(admin, "SELECT @@global.character_set_server, @@global.collation_server") == "latin1\tlatin1_bin"
print("PASS MariaDB settings, empty and inherited SQL mode, history and restart", flush=True)
query(admin, "CREATE DATABASE appXsql;")
provision("mysql", "sql.example.org", "app_sql", "web_sql")
assert query(admin, "SELECT DEFAULT_CHARACTER_SET_NAME, DEFAULT_COLLATION_NAME FROM information_schema.SCHEMATA "
                    "WHERE SCHEMA_NAME='app_sql'") == "latin1\tlatin1_bin"
Path(settings["path"]).unlink()
subprocess.run(["service", "mariadb", "restart"], check=True)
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

# Prepared releases are switched by changing one symlink. Neither site data nor Nginx needs a rewrite.
project = Path("/srv/release-demo")
current = project / "current"
for version in ["v1", "v2"]:
    public = project / "releases" / version / "public"
    public.mkdir(parents=True)
    (public / "index.html").write_text(version)
current.symlink_to("releases/v1")
config = site.with_name("release.conf")
config.write_text(f"server {{ listen 80; server_name release.example.org; root {current}/public; }}")
(Path("/etc/nginx/sites-enabled") / config.name).symlink_to(config)
subprocess.run(["nginx", "-s", "reload"], check=True)
time.sleep(0.4)
for expected, destination in [("v1", "v2"), ("v2", "v1")]:
    conn = http.client.HTTPConnection("127.0.0.1")
    conn.request("GET", "/", headers={"Host": "release.example.org"})
    reply = conn.getresponse()
    assert reply.status == 200 and reply.read().decode() == expected
    conn.close()
    report = request("web", "report", path=str(config), releases=True)
    releases = report["releases"]
    assert releases["active"] == expected
    switch = dict(path=str(config), revision=report["revision"], linkRevision=releases["revision"],
                  release=next(v for v in releases["choices"] if v["name"] == destination))
    request("web", "release", **switch)
    request("web", "release", "VM_CONFIG_SITE_CHANGED", **switch)
assert current.resolve().name == "v1"
print("PASS prepared site release switch, stale activation rejected, original release restored", flush=True)


def advanced(name, kind, *, https=False, **options):
    domain = name + ".example.org"
    spec = dict(domain=domain, path=str(site.with_name(domain + ".conf")), root="/srv/" + name,
                tls=https, options=dict(kind=kind, **options))
    preview = request("web", "preview", **spec)
    assert not Path(spec["path"]).exists()
    spec["previewRevision"] = preview["revision"]
    return spec, preview["files"]


def get(host, path="/", headers=None):
    conn = http.client.HTTPConnection("127.0.0.1", timeout=5)
    conn.request("GET", path, headers={"Host": host + ".example.org", **(headers or {})})
    reply = conn.getresponse()
    result = reply.status, reply.read(), reply.getheader("Location")
    conn.close()
    return result


catalog = request("web", "catalog")
assert "8.4" in catalog["versions"] and "two.example.org" in catalog["certificates"]
assert {row["name"] for row in catalog["targets"] if row["live"]} == {"www", "shop"}
wildcard = "test.home.example.org"
alias = "www." + wildcard
coverage = request("web", "certificate", certificate="two.example.org", domains=[wildcard, alias, "home.example.org"])
assert "*.home.example.org" in coverage["names"] and coverage["uncovered"] == [alias, "home.example.org"], coverage
request("web", "certificate", "VM_CONFIG_ALIASES", certificate="two.example.org", domains=["-invalid"])
spec, files = advanced("test.home", "static", https=True, certificate="two.example.org")
assert "server_name " + wildcard + ";" in files[0]["text"] and alias not in files[0]["text"]
spec["options"].update(aliases=[alias], canonical="bare")
for action in ("preview", "create"):
    request("web", action, "VM_CONFIG_CERT_MATCH:" + alias, **spec)
assert not Path(spec["path"]).exists()
print("PASS wildcard accepts one level and identifies the nested www alias before publishing", flush=True)

php, files = advanced("dedicated", "php", poolName="testpool", poolVersion="8.4", systemUser="vm_testphp",
                      aliases=["www.dedicated.example.org", "alias.example.org"], canonical="bare",
                      basicUser="operator", allow=["127.0.0.1"], uploadMB=18, timeout=41)
assert len(files) == 2 and not Path(files[1]["path"]).exists()
credential = "unique-test-pass"
request("web", "create", "VM_CONFIG_SITE_CHANGED", **dict(php, previewRevision="stale"), basicPassword=credential)
request("web", "create", **php, basicPassword=credential)
for f in files:
    assert Path(f["path"]).read_text() == f["text"] and credential not in f["text"]
(Path(php["root"])/"index.php").write_text("<?php echo 'dedicated';")
time.sleep(0.5)
headers = {"Authorization": "Basic " + base64.b64encode(("operator:" + credential).encode()).decode()}
assert get("dedicated")[0] == 401
assert get("alias", headers=headers)[:2] == (200, b"dedicated")
assert get("www.dedicated", "/item?x=3")[2] == "http://dedicated.example.org/item?x=3"
print("PASS exact Nginx/FPM preview, dedicated system account, PHP socket, aliases, Basic Auth and www", flush=True)

failed, files = advanced("conflict", "php", poolName="conflict", poolVersion="8.4", systemUser="vm_conflict")
failed.update(database="mysql", dbName="shopdb")
request("web", "create", "VM_CONFIG_SITE_CHANGED", **failed)
failed["previewRevision"] = request("web", "preview", **failed)["revision"]
request("web", "create", "VM_CONFIG_DB", **failed)
assert not any(Path(f["path"]).exists() for f in files)
assert not Path(failed["root"]).exists() and not os.path.lexists(link.parent / "dev-conflict.example.org.conf")
assert subprocess.run(["getent", "passwd", "vm_conflict"]).returncode == 2
assert query(admin + ["shopdb"], "SELECT 1;") == "1"
print("PASS stale database choice blocked and failed creation removed pool, Nginx site and Linux user", flush=True)

# A custom proxy has no document root or PHP pool. Database creation is independent.
spec = dict(domain="tpl.example.org", path=str(site.with_name("tpl.example.org.conf")), tls=False,
            database="postgres", dbName="tpl_db", linkDatabase=True, dbLogin=dict(name="tpl_user"),
            options=dict(kind="customTemplate", template=dict(
                metadata=dict(schemaVersion=1, parameters=[dict(key="port", type="port", required=True)]),
                values=dict(port="8123"), source="""# {{domain}}
server {
    listen 80;
    server_name {{server_names}};
    location / {
        proxy_set_header Host $host;
        proxy_pass http://127.0.0.1:{{port}};
    }
}
""")))
review = request("web", "preview", **spec)
assert not Path(spec["path"]).exists() and len(review["files"]) == 1
spec["dbLogin"]["password"] = secret
spec["previewRevision"] = review["revision"]
spec["options"]["template"]["values"]["port"] = "8124"
request("web", "create", "VM_CONFIG_SITE_CHANGED", **spec)
spec["options"]["template"]["values"]["port"] = "8123"
request("web", "create", **spec)
assert Path(spec["path"]).read_text() == review["files"][0]["text"]
assert request("web", "report", path=spec["path"])["database"]["name"] == "tpl_db"
assert query(psql + ["-h", "127.0.0.1", "-U", "tpl_user", "-d", "tpl_db"],
             "CREATE TABLE public.custom(i int); SELECT current_user;", login) == "tpl_user"
print("PASS custom Nginx proxy without a root, exact preview, PostgreSQL login and binding", flush=True)

broken, files = advanced("tpl-broken", "customTemplate", template=dict(
    metadata=dict(schemaVersion=1, parameters=[]), values={},
    source="server { server_name {{domain}}; root {{root}}; bad_directive; }"))
request("web", "create", "VM_CONFIG_NGINX", **broken)
assert not Path(broken["path"]).exists() and not Path(broken["root"]).exists()
assert not os.path.lexists(link.parent / "dev-tpl-broken.example.org.conf")
print("PASS custom configuration validation rolled back the site, link and directory", flush=True)

custom_php, files = advanced("tpl.home", "customTemplate", https=True, poolVersion="8.4", poolName="tpl_site",
                             certificate="two.example.org", basicUser="operator", template=dict(
                                 metadata=dict(schemaVersion=1, parameters=[]), values={}, source=r"""server {
    listen 443 ssl;
    server_name {{domain}};
    ssl_certificate {{ssl_certificate}};
    ssl_certificate_key {{ssl_certificate_key}};
    root {{root}};
    auth_basic "Private";
    auth_basic_user_file {{auth_file}};
    location = /index.php {
        include fastcgi.conf;
        fastcgi_pass {{php_endpoint}};
    }
}
"""))
assert len(files) == 2 and credential not in str(files)
request("web", "create", **custom_php, basicPassword=credential)
for file in files:
    assert Path(file["path"]).read_text() == file["text"]
(Path(custom_php["root"]) / "index.php").write_text("<?php echo 'custom php';")
time.sleep(0.5)
tls_context = ssl.create_default_context(cafile="/etc/letsencrypt/live/two.example.org/fullchain.pem")
for auth, code in [({}, 401), (headers, 200)]:
    with socket.create_connection(("127.0.0.1", 443), timeout=3) as sock:
        with tls_context.wrap_socket(sock, server_hostname=custom_php["domain"]) as client:
            conn = http.client.HTTPConnection(custom_php["domain"])
            conn.sock = client
            conn.request("GET", "/index.php", headers=auth)
            reply = conn.getresponse()
            assert reply.status == code and (code != 200 or reply.read() == b"custom php"), reply.status
            conn.close()
print("PASS custom TLS virtual host with Basic Auth and dedicated PHP-FPM pool", flush=True)

for spec, files in [
        advanced("routed", "proxy", destination="http://127.0.0.1:8123"),
        advanced("moved", "redirect", destination="https://target.example.org"),
        advanced("denied", "static", allow=["192.0.2.0/24"]),
        advanced("secure", "static", https=True, certificate="two.example.org", http2=catalog["http2"], http3=catalog["http3"])]:
    request("web", "create", **spec)
    assert Path(spec["path"]).read_text() == files[0]["text"]
(Path("/srv/denied")/"index.html").write_text("not public")
time.sleep(0.5)
assert get("denied")[0] == 403
assert get("moved", "/item?x=3")[2] == "https://target.example.org/item?x=3"
assert get("secure", "/item")[2] == "https://secure.example.org/item"
context = ssl.create_default_context(cafile="/etc/letsencrypt/live/two.example.org/fullchain.pem")
context.set_alpn_protocols(["h2", "http/1.1"])
with socket.create_connection(("127.0.0.1", 443), timeout=3) as sock:
    with context.wrap_socket(sock, server_hostname="secure.example.org") as tls:
        if catalog["http2"]:
            assert tls.selected_alpn_protocol() == "h2"
httpd = subprocess.Popen([sys.executable, "-I", "-m", "http.server", "8123", "--bind", "127.0.0.1",
                          "--directory", "/srv/denied"], stderr=subprocess.DEVNULL)
try:
    time.sleep(0.3)
    assert get("routed")[:2] == (200, b"not public")
    assert get("tpl")[:2] == (200, b"not public")
finally:
    httpd.terminate()
    httpd.wait()
print("PASS HTTP forwarding, permanent redirect, IP denial, existing TLS certificate and HTTP protocol settings", flush=True)

# Use tiny front controllers to verify the PHP route and write permissions without framework downloads.
for framework in ("laravel", "symfony"):
    base = Path("/srv") / framework
    (base / "public").mkdir(parents=True)
    (base / "private.txt").write_text("private")
    (base / "public/index.php").write_text("<?php echo '" + framework + "';")
    (base / "public/extra.php").write_text("<?php echo 'unintended';")
    req, files = advanced(framework, framework, poolName=framework, poolVersion="8.4",
                          systemUser="vm_" + framework, queue=False, scheduler=False)
    request("web", "create", **req)
    time.sleep(0.35)
    assert get(framework, "/missing")[:2] == (200, framework.encode())
    assert get(framework, "/extra.php")[0] == 404
    assert get(framework, "/private.txt")[1] != b"private"
    for folder in (["storage/logs", "bootstrap/cache"] if framework == "laravel" else ["var"]):
        subprocess.run(["runuser", "-u", "vm_" + framework, "--", "test", "-w", str(base / folder)], check=True)
print("PASS Laravel and Symfony public roots, PHP front controller isolation and directory access", flush=True)

# An existing pool runs as its own system user, regardless of client-supplied fields.
existing = next(t for t in request("web", "catalog")["targets"] if t["name"] == "testpool")
pool_config = Path("/etc/php/8.4/fpm/pool.d/testpool.conf")
before = pool_config.read_bytes()
project = Path("/srv/reuse")
(project / "public").mkdir(parents=True)
(project / "artisan").touch()
(project / "public/index.php").write_text("<?php echo file_put_contents(__DIR__.'/../storage/logs/probe', 'ok');")
reuse = dict(domain="reuse.example.org", root=str(project), path=str(site.with_name("reuse.example.org.conf")),
             tls=False, target=dict(existing, user="root"), options=dict(kind="laravel"))
preview = request("web", "preview", **reuse)
assert preview["poolUser"] == "vm_testphp" and len(preview["files"]) == 4, preview
for unit in preview["files"][1:3]:
    assert "User=vm_testphp\n" in unit["text"] and "php8.4 artisan" in unit["text"]
reuse["options"].update(queue=False, scheduler=False)
preview = request("web", "preview", **reuse)
assert len(preview["files"]) == 1 and existing["endpoint"] in preview["files"][0]["text"]
request("web", "create", **reuse, previewRevision=preview["revision"])
time.sleep(0.35)
assert get("reuse")[:2] == (200, b"2") and pool_config.read_bytes() == before
assert (project / "storage/logs/probe").owner() == "vm_testphp"
print("PASS existing pool leaves PHP-FPM intact and supplies Laravel runtime, worker and filesystem identity", flush=True)

if os.environ.get("VM_TEST_LARAVEL") == "1":
    import sqlite3
    assert catalog["composer"]
    fresh_root = home / "www/fresh"
    fresh = dict(domain="fresh.example.org", path=str(site.with_name("fresh.example.org.conf")), root=str(fresh_root),
                 target=existing, tls=False, options=dict(kind="laravel", installLaravel=True, queue=False, scheduler=False))
    preview = request("web", "preview", **fresh)
    assert preview["laravelVersion"] == 13 and not fresh_root.exists()
    assert str(fresh_root / "public") in preview["files"][0]["text"]
    fresh_root.mkdir()
    (fresh_root / ".keep").write_text("existing")
    request("web", "create", "VM_CONFIG_LARAVEL_FOLDER", **fresh, previewRevision=preview["revision"])
    assert (fresh_root / ".keep").read_text() == "existing"
    (fresh_root / ".keep").unlink()
    request("web", "create", **fresh, previewRevision=preview["revision"])
    env_file = fresh_root / ".env"
    assert env_file.stat().st_mode & 0o077 == 0 and env_file.owner() == "vm_testphp"
    env = env_file.read_text()
    assert "APP_KEY=base64:" in env and "APP_DEBUG=false" in env and "APP_URL=http://fresh.example.org" in env
    assert (fresh_root / "vendor/autoload.php").owner() == "vm_testphp"
    with sqlite3.connect(fresh_root / "database/database.sqlite") as db:
        assert db.execute("SELECT COUNT(*) FROM migrations").fetchone()[0] > 0
    time.sleep(0.5)
    assert get("fresh")[0] == 200 and get("fresh", "/.env")[0] in (403, 404)
    print("PASS Laravel via Composer in /home/dev/www, nonempty folder rejected, private .env, SQLite and real PHP response", flush=True)

    sql_root = Path("/srv/newmysql")
    sql_spec = dict(domain="newmysql.example.org", path=str(site.with_name("newmysql.example.org.conf")), root=str(sql_root),
                    database="mysql", dbName="laravel_db", linkDatabase=True, tls=False,
                    options=dict(kind="laravel", installLaravel=True, poolVersion="8.4", poolName="newmysql",
                                 systemUser="vm_laravel_db", queue=False, scheduler=False,
                                 aliases=["www.newmysql.example.org"], canonical="www"))
    if os.environ.get("VM_TEST_RUNTIME") == "1":
        sql_spec["options"].update(queue=True, scheduler=True, processManager="supervisor")
    review = request("web", "preview", **sql_spec, dbLogin=dict(name="laravel_app"))
    assert not sql_root.exists() and "DB_PASSWORD" not in json.dumps(review)
    request("web", "create", **sql_spec, previewRevision=review["revision"],
            dbLogin=dict(name="laravel_app", password=secret + '"${TEST}#'))
    assert "APP_URL=http://www.newmysql.example.org" in (sql_root / ".env").read_text()
    assert (sql_root / ".env").owner() == "vm_laravel_db"
    assert int(query(admin + ["laravel_db"], "SELECT COUNT(*) FROM migrations;")) > 0
    time.sleep(0.5)
    assert get("www.newmysql")[0] == 200
    print("PASS new Laravel pool, database and login, special password characters, migrations and canonical URL", flush=True)
    if os.environ.get("VM_TEST_RUNTIME") == "1":
        rows = request("supervisor", "list")
        assert len(rows) == 2 and all(r["state"] == "RUNNING" and "newmysql.example.org" in r["id"] for r in rows)
        print("PASS fresh Laravel queue and scheduler started through Supervisor after migrations", flush=True)

    pg_spec = dict(fresh, domain="newpg.example.org", path=str(site.with_name("newpg.example.org.conf")),
                   root="/srv/newpg", database="postgres", dbName="laravel_pg", linkDatabase=True)
    review = request("web", "preview", **pg_spec, dbLogin=dict(name="LaravelPG"))
    request("web", "create", **pg_spec, previewRevision=review["revision"], dbLogin=dict(name="LaravelPG", password=secret))
    app_db = psql + ["-h", "127.0.0.1", "-U", "LaravelPG", "-d", "laravel_pg"]
    assert int(query(app_db, "SELECT COUNT(*) FROM migrations;", dict(os.environ, PGPASSWORD=secret))) > 0
    time.sleep(0.5)
    assert get("newpg")[0] == 200
    print("PASS new PostgreSQL login, Laravel migrations and live request", flush=True)

if os.environ.get("VM_TEST_WORDPRESS") == "1":
    cms = dict(domain="cms.example.org", root="/srv/cms", path=str(site.with_name("cms.example.org.conf")), tls=False,
               database="mysql", dbName="cms_app", linkDatabase=True,
               options=dict(kind="wordpress", poolVersion="8.4", poolName="cms", systemUser="vm_cms",
                            wpAdmin="cmsadmin", wpEmail="tester@example.org"))
    shared = dict(cms, target=existing, options=dict(kind="wordpress", wpAdmin="cmsadmin", wpEmail="tester@example.org"))
    preview = request("web", "preview", **shared, dbLogin=dict(name="cmsapp"))
    assert preview["poolUser"] == "vm_testphp" and len(preview["files"]) == 1
    review = request("web", "preview", **cms, dbLogin=dict(name="cmsapp"))
    request("web", "create", "VM_CONFIG_SITE_CHANGED", **cms, previewRevision=review["revision"],
            dbLogin=dict(name="otherapp", password=secret), wpPassword="admin-test-1234")
    request("web", "create", "VM_CONFIG_SITE_CHANGED", **shared, previewRevision=review["revision"],
            dbLogin=dict(name="cmsapp", password=secret), wpPassword="admin-test-1234")
    request("web", "create", **shared, previewRevision=preview["revision"], dbLogin=dict(name="cmsapp", password=secret),
            wpPassword="admin-test-1234")
    assert Path("/srv/cms/wp-config.php").stat().st_mode & 0o077 == 0
    assert Path("/srv/cms/wp-config.php").owner() == "vm_testphp" and pool_config.read_bytes() == before
    cms_login = dict(os.environ, MYSQL_PWD=secret)
    assert query(admin + ["-u", "cmsapp", "cms_app"], "SELECT user_login FROM wp_users;", cms_login) == "cmsadmin"
    time.sleep(0.4)
    assert get("cms", "/wp-login.php")[0] == 200
    print("PASS WordPress install via WP-CLI, database, administrator, private wp-config and PHP-FPM", flush=True)

if os.environ.get("VM_TEST_RUNTIME") == "1":
    # Verify the exact unit files without needing a privileged container running systemd as PID 1.
    import shlex
    with_node = Path("/srv/nodeapp")
    with_node.mkdir()
    (with_node / "server.js").write_text("""
        require('http').createServer((req, res) => res.end(process.env.NODE_ENV + req.url))
            .listen(Number(process.env.PORT), process.env.HOST);
    """)
    app, files = advanced("nodeapp", "node", port=3012, entry="server.js")
    (Path("/srv/laravel") / "artisan").touch()
    job = dict(domain="jobs.example.org", path=str(site.with_name("jobs.example.org.conf")), root="/srv/laravel",
               tls=False, options=dict(kind="laravel", poolName="jobs", poolVersion="8.4"))
    units = []
    for f in files[1:] + request("web", "preview", **job)["files"][2:]:
        path = Path("/tmp") / Path(f["path"]).name
        path.write_text(f["text"])
        units.append(str(path))
    subprocess.run(["systemd-analyze", "verify", "--man=no", *units], check=True)
    # Run the reviewed Node command as its configured user behind the actual proxy.
    unit = dict(line.split("=", 1) for line in files[1]["text"].splitlines() if "=" in line)
    proc = subprocess.Popen(["runuser", "-u", unit["User"], "--", "env", *shlex.split(unit["Environment"]),
                             *shlex.split(unit["ExecStart"])], cwd=unit["WorkingDirectory"])
    try:
        for _ in range(50):
            try:
                conn = http.client.HTTPConnection("127.0.0.1", 3012, timeout=2)
                conn.connect()
                conn.close()
                break
            except ConnectionRefusedError:
                time.sleep(0.1)
        proxy, _ = advanced("nodeproxy", "proxy", destination="http://127.0.0.1:3012")
        request("web", "create", **proxy)
        time.sleep(0.4)
        assert get("nodeproxy", "/ping?x=3")[:2] == (200, b"production/ping?x=3")
    finally:
        proc.terminate()
        proc.wait(timeout=10)
    print("PASS verified Laravel and Node systemd files, real Node service command and Nginx proxy", flush=True)

    assert catalog["supervisor"] and catalog["supervisorRunning"]
    prior = {r["id"]: r["pid"] for r in request("supervisor", "list")}
    (project / "artisan").write_text("<?php echo $argv[1], PHP_EOL; fwrite(STDERR, 'diagnostic'); sleep(3600);")
    jobs = dict(job, root=str(project), target=existing, options=dict(kind="laravel", processManager="supervisor"))
    review = request("web", "preview", **jobs)
    assert len(review["files"]) == 2 and {r["id"]: r["pid"] for r in request("supervisor", "list")} == prior
    planned = review["files"][1]
    assert planned["path"] == "/etc/supervisor/conf.d/vaultmonitor-jobs.example.org.conf"
    assert "artisan queue:work" in planned["text"] and "artisan schedule:work" in planned["text"]
    assert "user=vm_testphp" in planned["text"]
    request("web", "create", **jobs, previewRevision=review["revision"])
    assert Path(planned["path"]).read_text() == planned["text"]

    def supervised(name):
        return next(r for r in request("supervisor", "list") if r["id"].endswith("jobs.example.org-" + name))

    queue, scheduler = supervised("queue"), supervised("scheduler")
    assert queue["state"] == scheduler["state"] == "RUNNING"
    assert "queue:work" in request("supervisor", "logs", id=queue["id"], channel="stdout")
    assert "diagnostic" in request("supervisor", "logs", id=queue["id"], channel="stderr")
    request("supervisor", "stop", **queue)
    stopped = supervised("queue")
    assert stopped["state"] == "STOPPED" and stopped["pid"] is None
    request("supervisor", "start", **stopped)
    request("supervisor", "stop", "VM_CONFIG_SUPERVISOR_CHANGED", **queue)
    second = supervised("queue")
    request("supervisor", "restart", **second)
    assert supervised("queue")["pid"] != second["pid"] and supervised("scheduler")["pid"] == scheduler["pid"]
    for bad in ["all", "vaultmonitor-jobs.example.org:*", "-c", "one;two"]:
        request("supervisor", "stop", "VM_CONFIG_SUPERVISOR_TARGET", id=bad)
    print("PASS real Supervisor group, logs, stop/start/restart, unchanged sibling and stale PID guard", flush=True)

    app["options"]["processManager"] = "supervisor"
    request("web", "create", "VM_CONFIG_SITE_CHANGED", **app)
    review = request("web", "preview", **app)
    request("web", "create", **dict(app, previewRevision=review["revision"]))
    time.sleep(0.35)
    assert get("nodeapp", "/hello")[:2] == (200, b"production/hello")
    # A later database failure must undo only the new group and config.
    failed = dict(app, domain="undo.example.org", path=str(site.with_name("undo.example.org.conf")),
                  options=dict(app["options"], port=3041), database="mysql", dbName="app_sql")
    review = request("web", "preview", **failed)
    request("web", "create", "VM_CONFIG_DB", **dict(failed, previewRevision=review["revision"]))
    assert not Path(review["files"][1]["path"]).exists()
    assert all("undo.example.org" not in p["id"] for p in request("supervisor", "list"))
    assert supervised("scheduler")["pid"] == scheduler["pid"]
    print("PASS Supervisor Node proxy, changed manager rejected and targeted rollback", flush=True)

    # Also manage a standalone program created outside the wizard.
    Path("/etc/supervisor/conf.d/legacy.conf").write_text(
        "[program:legacy]\ncommand=/bin/sleep 120\nuser=www-data\nautostart=false\n")
    for args in (["reread"], ["add", "legacy"]):
        subprocess.run(["supervisorctl", "-c", "/etc/supervisor/supervisord.conf", *args], check=True)
    legacy = next(p for p in request("supervisor", "list") if p["id"] == "legacy")
    assert legacy["state"] == "STOPPED"
    request("supervisor", "start", **legacy)
    active = next(p for p in request("supervisor", "list") if p["id"] == "legacy")
    assert active["state"] == "RUNNING" and active["pid"]
    request("supervisor", "stop", **active)
    assert {r["id"]: r["pid"] for r in request("supervisor", "list") if r["id"] in prior} == prior
    print("PASS standalone Supervisor process installed outside the wizard, earlier groups still running", flush=True)


def removal(name, *keys):
    path = site.with_name(name + ".example.org.conf")
    deletion = dict(path=str(path), enabled=True, link=str(link.parent / ("dev-" + path.name)))
    plan = request("web", "prepareDelete", **deletion)
    choices = {item["id"]: item for item in plan["items"]}
    assert all(choices.get(k, {}).get("revision") for k in keys), plan
    return dict(deletion, revision=plan["revision"], confirmation=plan["domains"][0],
                cleanup={k: choices[k]["revision"] for k in keys}), choices


# Disabled sites also count as consumers. New references invalidate the preview.
spec, _ = advanced("cleanup", "php", poolName="cleanup", poolVersion="8.4", basicUser="operator")
spec.update(database="mysql", dbName="cleanup_db", linkDatabase=True)
spec["previewRevision"] = request("web", "preview", **spec)["revision"]
request("web", "create", **spec, basicPassword=credential)
folder = Path(spec["root"])
(folder / ".env").write_text("private")
outside = Path("/srv/not-part-of-site")
outside.mkdir()
(outside / "keep").touch()
(folder / "external").symlink_to(outside)
auth = Path("/etc/nginx/vaultmonitor-auth") / spec["domain"]
variable_site = Path("/etc/nginx/conf.d/vm-variable-root.conf")
variable_text = """server {
    server_name utility.example.org;
    set $root_path /usr/share/admin;
    root $root_path;
    if ($host = staff.example.org) { set $root_path /srv/staff; }
}"""
variable_site.write_text(variable_text)
remove, opts = removal("cleanup", "database", "pool", "auth", "files")
variable_site.write_text(variable_text.replace("/srv/staff", str(folder)))
blocked = removal("cleanup")[1]["files"]
assert blocked["reason"] == "shared" and blocked["source"] == str(variable_site) and blocked["line"] == 4, blocked
request("web", "delete", "VM_CONFIG_DELETE_CHANGED", **remove)
variable_site.write_text(variable_text)
other_site = site.with_name("another.conf")
other_site.write_text(f"server {{ server_name another.example.org; root {folder}/public; "
                      "location / { fastcgi_pass unix:/run/php/vm-8.4-cleanup.sock; } }")
request("web", "delete", "VM_CONFIG_DELETE_CHANGED", **remove)
assert folder.exists() and auth.exists()
_, shared = removal("cleanup")
assert shared["files"]["reason"] == shared["pool"]["reason"] == "shared"
other_site.unlink()
# Nginx cannot be reloaded, so the worker must retain all optional resources.
invalid.write_text("bad_directive;")
request("web", "delete", "VM_CONFIG_NGINX", **remove)
invalid.unlink()
assert (folder / ".env").exists() and auth.exists() and query(admin + ["cleanup_db"], "SELECT 1;") == "1"
remove, _ = removal("cleanup", "database", "pool", "auth", "files")
broken = pool_config.with_name("broken.conf")
broken.write_text("[broken]\nnot_a_php_setting = 1\n")
request("web", "delete", "VM_CONFIG_FPM", **remove)
broken.unlink()
assert Path(remove["path"]).is_file() and Path(remove["link"]).resolve() == Path(remove["path"])
assert Path("/etc/php/8.4/fpm/pool.d/cleanup.conf").exists() and auth.exists() and folder.exists()
assert query(admin + ["cleanup_db"], "SELECT 1;") == "1"
remove, _ = removal("cleanup", "database", "pool", "auth", "files")
assert request("web", "delete", **remove) is None
assert not folder.exists() and (outside / "keep").exists() and not auth.exists()
assert not Path("/etc/php/8.4/fpm/pool.d/cleanup.conf").exists()
assert query(admin, "SHOW DATABASES LIKE 'cleanup_db';") == ""
assert pool_config.exists()
variable_site.unlink()
print("PASS selective Nginx, PHP-FPM, auth, MariaDB and folder deletion, shared paths, rollback and symlink isolation", flush=True)

remove, choices = removal("pg", "database")
assert choices["dbUser"]["needsDatabase"], choices
request("web", "delete", "VM_CONFIG_DELETE_LOGIN_DB",
        **dict(remove, cleanup={"dbUser": choices["dbUser"]["revision"]}))
assert query(pg, "SELECT i FROM public.demo;", dict(os.environ, PGPASSWORD=secret)) == "7"
assert request("web", "delete", **remove) is None
assert query(psql + ["-d", "postgres"], "SELECT COUNT(*) FROM pg_database WHERE datname='app_pg';") == "0"
assert query(psql + ["-d", "postgres"], "SELECT COUNT(*) FROM pg_roles WHERE rolname='WebRole';") == "1"
assert Path(choices["files"]["target"]).is_dir()
print("PASS selected PostgreSQL database deleted, role and unchecked files retained", flush=True)

provision("mysql", "sqluser.example.org", "sql_data", "sql_user")
remove, choices = removal("sqluser", "dbUser")
assert choices["dbUser"]["target"] == "MySQL · sql_user@localhost"
request("web", "delete", "VM_CONFIG_DELETE_CHANGED", **dict(remove, confirmation=""))
query(admin, "GRANT SELECT ON shopdb.* TO 'sql_user'@'localhost';")
request("web", "delete", "VM_CONFIG_DELETE_CHANGED", **remove)
assert removal("sqluser")[1]["dbUser"]["reason"] == "otherAccess"
query(admin, "REVOKE SELECT ON shopdb.* FROM 'sql_user'@'localhost';")
query(admin, "CREATE USER 'sql_user'@'127.0.0.1' ACCOUNT LOCK;")
remove, _ = removal("sqluser", "dbUser")
assert request("web", "delete", **remove) is None
assert query(admin, "SELECT Host FROM mysql.user WHERE User='sql_user';") == "127.0.0.1"
assert query(admin + ["sql_data"], "SELECT 1;") == "1"
provision("mysql", "sqlboth.example.org", "sql_both", "sql_both")
remove, _ = removal("sqlboth", "database", "dbUser")
assert request("web", "delete", **remove) is None
assert query(admin, "SELECT COUNT(*) FROM mysql.user WHERE User='sql_both';") == "0"
assert query(admin, "SHOW DATABASES LIKE 'sql_both';") == ""
print("PASS MariaDB login alone and with database, extra grants, exact localhost account and confirmation", flush=True)

pg_admin = psql + ["-d", "postgres"]
provision("postgres", "pguser.example.org", "pguser_data", "AppLogin")
remove, _ = removal("pguser", "dbUser")
query(pg_admin, 'GRANT CONNECT ON DATABASE shopdata TO "AppLogin";')
request("web", "delete", "VM_CONFIG_DELETE_CHANGED", **remove)
assert removal("pguser")[1]["dbUser"]["reason"] == "otherAccess"
query(pg_admin, 'REVOKE CONNECT ON DATABASE shopdata FROM "AppLogin";')
remove, _ = removal("pguser", "dbUser")
assert request("web", "delete", **remove) is None
assert query(pg_admin, "SELECT COUNT(*) FROM pg_roles WHERE rolname='AppLogin';") == "0"
assert query(psql + ["-d", "pguser_data"], "SELECT 1;") == "1"
provision("postgres", "pgboth.example.org", "both_pg", "BothLogin")
query(psql + ["-h", "127.0.0.1", "-U", "BothLogin", "-d", "both_pg"], "CREATE TABLE demo(i int);",
      dict(os.environ, PGPASSWORD=secret))
remove, choices = removal("pgboth", "database", "dbUser")
assert choices["dbUser"]["needsDatabase"], choices
assert request("web", "delete", **remove) is None
assert query(pg_admin, "SELECT COUNT(*) FROM pg_roles WHERE rolname='BothLogin';") == "0"
assert query(pg_admin, "SELECT COUNT(*) FROM pg_database WHERE datname='both_pg';") == "0"
print("PASS PostgreSQL role alone and with owned tables, extra grants and database dependency", flush=True)

if os.environ.get("VM_TEST_RUNTIME") == "1":
    remove, choices = removal("jobs", "supervisor")
    assert choices["pool"]["reason"] == choices["files"]["reason"] == "shared", choices
    assert request("web", "delete", **remove) is None
    assert not Path(planned["path"]).exists() and pool_config.exists() and project.exists()
    assert all("jobs.example.org" not in p["id"] for p in request("supervisor", "list"))
    _, choices = removal("nodeapp")
    assert choices["supervisor"]["reason"] == "shared"
    proxy_remove, _ = removal("nodeproxy")
    assert request("web", "delete", **proxy_remove) is None
    remove, choices = removal("nodeapp", "supervisor", "files")
    request("web", "delete", "VM_CONFIG_DELETE_WORKERS",
            **dict(remove, cleanup={"files": remove["cleanup"]["files"]}))
    assert with_node.is_dir()
    assert request("web", "delete", **remove) is None
    assert not with_node.exists()
    assert {r["id"]: r["pid"] for r in request("supervisor", "list") if r["id"] in prior} == prior
    print("PASS Supervisor group-only cleanup, retained shared Laravel root and Node service dependency", flush=True)

    if os.environ.get("VM_TEST_LARAVEL") == "1":
        # A variable in an unrelated site's alias is no reason to keep this Laravel project.
        assets = site.with_name("assets.conf")
        assets.write_text("server { server_name assets.example.org; location ~ ^/icons/(.*)$ { alias /usr/share/icons/$1; } }")
        remove, choices = removal("newmysql", "pool", "supervisor", "files")
        assert choices["files"]["target"] == str(sql_root)
        assets.write_text("server { server_name assets.example.org; root " + str(sql_root.parent) + "/$host/public; }")
        blocked = removal("newmysql")[1]["files"]
        assert blocked["reason"] == "dynamicRoot" and blocked["source"] == str(assets), blocked
        request("web", "delete", "VM_CONFIG_DELETE_CHANGED", **remove)
        assert (sql_root / "artisan").is_file()
        assets.unlink()
        remove, choices = removal("newmysql", "pool", "supervisor", "files")
        assert request("web", "delete", **remove) is None
        assert not sql_root.exists()
        assert not Path("/etc/php/8.4/fpm/pool.d/newmysql.conf").exists()
        assert all("newmysql.example.org" not in p["id"] for p in request("supervisor", "list"))
        assert int(query(admin + ["laravel_db"], "SELECT COUNT(*) FROM migrations;")) > 0
        assert subprocess.run(["getent", "passwd", "vm_laravel_db"], stdout=subprocess.DEVNULL).returncode == 0
        assert (fresh_root / "artisan").exists()
        print("PASS fresh Laravel project root, pool and Supervisor removed with unchecked database and user retained", flush=True)

    # Replace the simulated issuer with real Certbot and a local CA fixture.
    import runpy
    certbot.unlink()
    certificate_fixture = runpy.run_path("Integration/CertificateFixture.py")
    ssl_spec, _ = advanced("test", "static", https=True, certificate=certificate_fixture["name"])
    request("web", "create", **ssl_spec)
    remove, _ = removal("test", "certificate")
    extra = Path("/etc/nginx/conf.d/extra.conf")
    extra.write_text(f"server {{ listen 4443 ssl; ssl_certificate {certificate_fixture['live']}/fullchain.pem; "
                     f"ssl_certificate_key {certificate_fixture['live']}/privkey.pem; }}")
    request("web", "delete", "VM_CONFIG_DELETE_CHANGED", **remove)
    extra.unlink()
    assert certificate_fixture["renewal"].exists()
    assert request("web", "delete", **remove) is None
    assert not certificate_fixture["renewal"].exists() and not certificate_fixture["live"].exists()
    assert Path("/etc/letsencrypt/live/two.example.org/privkey.pem").exists()
    print("PASS dedicated Certbot lineage deletion, protected shared certificate and unchanged unrelated key", flush=True)
