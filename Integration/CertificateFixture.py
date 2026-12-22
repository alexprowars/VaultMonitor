"""Create a local test CA and a Certbot lineage only inside a disposable test container."""
import os
from pathlib import Path
import subprocess

if not Path("/.dockerenv").is_file() or "1" not in (os.getenv("VM_DISPOSABLE_WEB"), os.getenv("VM_DISPOSABLE_SOFTWARE")):
    raise SystemExit("Run in a disposable test container.")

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
