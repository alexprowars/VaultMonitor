"""Delete just the confirmed Certbot lineage. Never read or remove private key files."""
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import json

CONFIG = Path("/etc")
ENV = dict(os.environ, LC_ALL="C", PATH=os.environ.get("PATH", "") + ":/usr/sbin:/snap/bin")


def call(args, error):
    result = subprocess.run(args, stdin=subprocess.DEVNULL, capture_output=True, env=ENV, timeout=60)
    if result.returncode:
        sys.exit(error)
    return result.stdout.decode("utf-8", "replace")


def check_references(name):
    references = (f"/etc/letsencrypt/live/{name}/", f"/etc/letsencrypt/archive/{name}/")

    def inspect(text):
        for line in text.splitlines():
            if not line.lstrip().startswith("#") and any(path in line for path in references):
                sys.exit("VM_CERT_IN_USE")

    if (CONFIG / "nginx/nginx.conf").is_file() and shutil.which("nginx", path=ENV["PATH"]):
        inspect(call(["nginx", "-T"], "VM_CERT_CHECK"))
    for directory in ("nginx/sites-enabled", "nginx/conf.d", "apache2/sites-enabled", "apache2/conf-enabled",
                      "apache2/mods-enabled", "postfix", "dovecot", "dovecot/conf.d", "haproxy"):
        folder = CONFIG / directory
        if not folder.is_dir():
            continue
        for file in folder.iterdir():
            if file.name.startswith(".") or not file.is_file():
                continue
            if directory in ("postfix", "dovecot", "dovecot/conf.d", "haproxy") and file.suffix not in (".cf", ".conf", ".cfg", ".ext"):
                continue
            if file.stat().st_size > 4 * 1024 * 1024:
                sys.exit("VM_CERT_CHECK")
            inspect(file.read_text(errors="replace"))


def delete_certificate(request):
    name = request["name"]
    if not re.fullmatch(r"[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,199}", name):
        sys.exit("VM_CERT_STALE")
    args = ["--non-interactive", "--cert-name", name]
    listing = call(["certbot", "certificates", *args], "VM_CERT_CHECK")
    entries = listing.split("Certificate Name: ")[1:]
    if len(entries) != 1 or entries[0].splitlines()[0].strip() != name:
        sys.exit("VM_CERT_STALE")
    fields = dict(line.strip().split(": ", 1) for line in entries[0].splitlines()[1:] if ": " in line.strip())
    fields.setdefault("Domains", fields.get("Identifiers", ""))
    for key, label in (("path", "Certificate Path"), ("key", "Private Key Path"), ("domains", "Domains"), ("serial", "Serial Number")):
        if request[key] != fields.get(label, ""):
            sys.exit("VM_CERT_STALE")
    directory = f"/etc/letsencrypt/live/{name}/"
    if (not request["serial"] or not request["domains"] or
            request["path"] != directory + "fullchain.pem" or request["key"] != directory + "privkey.pem"):
        sys.exit("VM_CERT_STALE")
    check_references(name)
    call(["certbot", "delete", *args], "VM_CERT_DELETE")


if __name__ == "__main__":
    try:
        delete_certificate(json.load(sys.stdin))
    except (OSError, KeyError, ValueError, TypeError, IndexError, subprocess.TimeoutExpired):
        sys.exit("VM_CERT_CHECK")
