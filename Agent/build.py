"""Cross-compile the two offline payloads before Xcode signs VaultMonitor."""
import gzip
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parent
cache = root.parent / ".build" / "agent"
dest = Path(sys.argv[1]).resolve()
dest.mkdir(parents=True, exist_ok=True)
cache.mkdir(parents=True, exist_ok=True)
env = dict(os.environ, GOOS="linux", CGO_ENABLED="0", GOWORK="off",
           GOCACHE=str(cache / "go-cache"), GOMODCACHE=str(cache / "go-mod"))
env["PATH"] += ":/opt/homebrew/bin:/usr/local/go/bin:/usr/local/bin"
if not shutil.which("go", path=env["PATH"]):
    sys.exit("Install Go 1.26 or newer to build the bundled VaultMonitor agents.")


def go(*args):
    return subprocess.check_output(["go", *args], cwd=root, env=env, text=True).strip()


version = (root / "VERSION").read_text().strip()
manifest = {"version": version, "images": {}}
goroot = Path(go("env", "GOROOT"))
licenses = {"Go": goroot if (goroot / "LICENSE").exists() else goroot.parent}
for arch in ("amd64", "arm64"):
    env["GOARCH"] = arch
    with tempfile.TemporaryDirectory(dir=cache) as tmp:
        binary = Path(tmp) / "vaultmonitor-agent"
        go("build", "-mod=readonly", "-trimpath", "-buildvcs=false", "-ldflags=-s -w", "-o", str(binary), ".")
        raw = binary.read_bytes()
    archive = gzip.compress(raw, compresslevel=6, mtime=0)
    (dest / f"vaultmonitor-agent-{arch}.gz").write_bytes(archive)
    manifest["images"][arch] = {"size": len(archive), "sha256": hashlib.sha256(raw).hexdigest()}
    pattern = "{{with .Module}}{{if not .Main}}{{.Path}}@{{.Version}}|{{.Dir}}{{end}}{{end}}"
    for item in go("list", "-mod=readonly", "-deps", "-f", pattern, ".").splitlines():
        if item:
            module, directory = item.split("|", 1)
            licenses[module] = Path(directory)

with (dest / "Agent-LICENSE.txt").open("w") as out:
    for name, directory in sorted(licenses.items()):
        notices = sorted(p for p in directory.iterdir() if p.is_file() and
                         p.name.lower().startswith(("license", "copying", "notice")))
        if not notices:
            sys.exit(f"Missing license for {name}")
        for notice in notices:
            print(name, notice.read_text(), sep="\n\n", end="\n\n", file=out)
(dest / "AgentManifest.json").write_text(json.dumps(manifest, sort_keys=True) + "\n")
