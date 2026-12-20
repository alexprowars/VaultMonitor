"""Test deletion using a local, test CA and a Certbot fixture inside software.sh."""
import json
import os
from pathlib import Path
import subprocess

if os.environ.get("VM_DISPOSABLE_SOFTWARE") != "1" or not Path("/.dockerenv").exists():
    raise SystemExit("Run via Integration/software.sh in a disposable container")

name = "test.example.org"
root = Path("/etc/letsencrypt")
live = root / "live" / name
archive = root / "archive" / name
renewal = root / "renewal" / (name + ".conf")
live.mkdir(parents=True)
archive.mkdir(parents=True)
renewal.parent.mkdir(exist_ok=True)
cmd = ["openssl", "req", "-x509", "-nodes", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-days", "1"]
subprocess.run(cmd + ["-subj", "/CN=Fixture", "-addext", "basicConstraints=critical,CA:TRUE",
                      "-keyout", "/tmp/fixture.pem", "-out", "chain1.pem"], cwd=archive, check=True)
subprocess.run(cmd + ["-subj", "/CN=" + name, "-addext", "subjectAltName=DNS:" + name,
                      "-CA", "chain1.pem", "-CAkey", "/tmp/fixture.pem",
                      "-keyout", "privkey1.pem", "-out", "cert1.pem"], cwd=archive, check=True)
(archive / "fullchain1.pem").write_bytes((archive / "cert1.pem").read_bytes() + (archive / "chain1.pem").read_bytes())
lines = ["archive_dir = " + str(archive)]
for field in ("cert", "privkey", "chain", "fullchain"):
    path = archive / (field + "1.pem")
    link = live / (field + ".pem")
    link.symlink_to(path)
    lines.append(f"{field} = {link}")
renewal.write_text("\n".join(lines + ["[renewalparams]", "authenticator = standalone", ""]))
listing = subprocess.check_output(["certbot", "certificates", "--non-interactive", "--cert-name", name], text=True)
fields = dict(line.strip().split(": ", 1) for line in listing.splitlines() if ": " in line.strip())
assert fields.get("Certificate Name") == name, listing
request = dict(name=name, domains=fields.get("Domains", fields.get("Identifiers")), serial=fields["Serial Number"],
               path=fields["Certificate Path"], key=fields["Private Key Path"])
assert request["domains"] == name, listing
worker = "VaultMonitor/Features/SSL/Scripts/CertificateTool.py"


def run(data, error=None):
    result = subprocess.run(["python3", "-I", worker], input=json.dumps(data), text=True, capture_output=True)
    if error:
        assert result.returncode and error in result.stderr, result
        assert renewal.exists() and (live / "privkey.pem").exists()
    else:
        assert result.returncode == 0, result
        assert not renewal.exists() and not live.exists() and not archive.exists()


run(dict(request, name="../bad"), "VM_CERT_STALE")
run(dict(request, serial="deadbeef"), "VM_CERT_STALE")
run(dict(request, domains="other.example.org"), "VM_CERT_STALE")
run(dict(request, path=request["path"] + "2"), "VM_CERT_STALE")
site = Path("/etc/nginx/conf.d/test.conf")
site.write_text(f"server {{ listen 4443 ssl; ssl_certificate {request['path']}; ssl_certificate_key {request['key']}; }}\n")
run(request, "VM_CERT_IN_USE")
site.write_text("invalid directive;\n")
run(request, "VM_CERT_CHECK")
site.write_text("# " + request["path"] + "\n")
run(request)
print("Certbot stale selection, Nginx references, failed check and confirmed deletion passed")
