"""Exercise the bundled worker on a disposable container with real PHP-FPM."""
import json
import os
from pathlib import Path
import subprocess
import sys

if not (Path("/.dockerenv").is_file() and os.environ.get("VM_DISPOSABLE_FPM") == "1"):
    sys.exit("Run this only inside the disposable FPM container.")

directory = Path("/etc/php/8.4/fpm/pool.d")
worker = Path("/tmp/FPMTool.py")
original = (directory/"www.conf").read_bytes()


def request(action, pool=None, expect=None, **options):
    payload = dict(version="8.4", action=action, **options)
    if pool:
        payload.update({key:pool[key] for key in ("file","name","revision")})
    p = subprocess.run(["python3","-I",str(worker)], input=json.dumps(payload),
                       text=True, capture_output=True, timeout=30)
    if expect:
        assert p.returncode and expect in p.stderr, (action, p.stdout, p.stderr)
    else:
        assert not p.returncode, (action, p.stderr)
        if action == "list":
            return json.loads(p.stdout)["pools"]
        if action in ("update", "delete"):
            backup = Path(p.stdout.strip())
            assert backup.is_file() and backup.stat().st_mode & 0o777 == 0o600
            return backup.read_bytes()


def find(name):
    return next(pool for pool in request("list") if pool["name"] == name)


base = dict(user="www-data",group="www-data",listen="/run/php/shop.sock",pm="dynamic",
            **{"pm.max_children":"6","pm.start_servers":"2","pm.min_spare_servers":"1",
               "pm.max_spare_servers":"4","listen.mode":"0660"})
assert find("www")["fields"]["user"] == "www-data"
request("create",name="../demo",fields=base,expect="VM_FPM_INVALID")
request("create",name="demo",fields={**base,"user":"root"},expect="VM_FPM_ACCOUNT")
request("create",name="demo",fields={**base,"listen":"/run/php/" + "a"*110},expect="VM_FPM_INVALID")
request("create",name="demo",fields={**base,"include":"/etc/other"},expect="VM_FPM_INVALID")
link = directory/"occupied.conf"
link.symlink_to("missing-file")
request("create",name="occupied",fields=base,expect="VM_FPM_EXISTS")
assert link.is_symlink()
link.unlink()
print("PASS restricted paths, account checks and occupied names",flush=True)
request("create",name="shop",fields=base)
first = find("shop")
assert first["fields"] == base
request("create",name="shop",fields=base,expect="VM_FPM_EXISTS")
request("create",name="another",fields=base,expect="VM_FPM_LISTEN")
request("update",first,fields={"pm.max_children":"1\nphp_value[password] = bad"},expect="VM_FPM_INVALID")
print("PASS create with socket, duplicate names, duplicate listeners, bad directive",flush=True)
saved = (directory/"shop.conf").read_bytes()
assert request("update",first,fields={"listen":"127.0.0.1:9065","pm":"ondemand","pm.process_idle_timeout":"10s",
                                      "php_admin_value[memory_limit]":"128M"}) == saved
assert find("shop")["fields"]["php_admin_value[memory_limit]"] == "128M"
request("delete",first,expect="VM_FPM_CHANGED")
request("update",find("shop"),fields={"pm":"static","php_admin_value[memory_limit]":""})
assert "php_admin_value[memory_limit]" not in find("shop")["fields"]
print("PASS TCP, modes, PHP limits, backups and stale file detection",flush=True)
saved = (directory/"shop.conf").read_bytes()
request("update",find("shop"),fields={"pm.max_children":"0"},expect="VM_FPM_TEST")
assert (directory/"shop.conf").read_bytes() == saved
request("create",name="broken",fields={**base,"pm.max_children":"0"},expect="VM_FPM_TEST")
assert not (directory/"broken.conf").exists()
assert request("delete",find("shop")) == saved
assert not (directory/"shop.conf").exists()
request("delete",find("www"),expect="VM_FPM_TEST")
assert (directory/"www.conf").read_bytes() == original
print("PASS failed create, edit and last-pool deletion rollback", flush=True)
mixed = directory/"custom.conf"
mixed.write_text("; keep\n[media]\nuser = www-data\nlisten = /run/php/media.sock\npm = static\npm.max_children = 2 ; keep me\nenv[TOKEN] = private\n\n; next pool\n[other]\nuser = www-data\nlisten = /run/php/other.sock\npm = static\npm.max_children = 1\n")
other = mixed.read_bytes().split(b"[other]")[1]
assert "private" not in str(find("media"))
request("update",find("media"),fields={"pm.max_children":"3","request_terminate_timeout":"12s"})
assert "pm.max_children = 3 ; keep me" in mixed.read_text() and "env[TOKEN] = private" in mixed.read_text()
assert find("media")["shared"]
request("create",name="media",fields=base,expect="VM_FPM_EXISTS")
request("delete",find("media"))
assert mixed.read_bytes().split(b"[other]")[1] == other and "[media]" not in mixed.read_text()
assert "; next pool" in mixed.read_text()
request("delete",find("other"))
assert not mixed.exists()
print("PASS shared files, comments, unrelated settings, hidden secrets, deleting one section",flush=True)
request("update",find("www"),fields={"pm.max_children":"9"})
assert (directory/"www.conf").read_bytes() == original.replace(b"\npm.max_children = 5\n", b"\npm.max_children = 9\n")
request("update",find("www"),fields={"pm.max_children":"5"})
assert (directory/"www.conf").read_bytes() == original
print("PASS one-line change preserves the rest of Debian's www.conf",flush=True)
subprocess.run(["php-fpm8.4","-t"],check=True)
