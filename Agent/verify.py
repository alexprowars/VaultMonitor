"""Verify the bundled agent data in an app or a mounted release image."""
import gzip
import hashlib
import json
from pathlib import Path
import sys

resources = Path(sys.argv[1])
version = Path(__file__).with_name("VERSION").read_text().strip()
manifest = json.loads((resources / "AgentManifest.json").read_bytes())
if not (resources / "Agent-LICENSE.txt").stat().st_size or version != manifest["version"]:
    sys.exit("Missing agent notices or incorrect version")
for arch, machine in [("amd64", 62), ("arm64", 183)]:
    path = resources / f"vaultmonitor-agent-{arch}.gz"
    image = manifest["images"][arch]
    if path.stat().st_mode & 0o111 or path.stat().st_size != image["size"]:
        sys.exit(f"Invalid agent archive for {arch}")
    raw = gzip.decompress(path.read_bytes())
    if (raw[:6] != b"\x7fELF\x02\x01" or int.from_bytes(raw[18:20], "little") != machine
            or len(raw) > 16 * 1024 * 1024 or hashlib.sha256(raw).hexdigest() != image["sha256"]):
        sys.exit(f"Invalid agent payload for {arch}")
    print(f"Verified VaultMonitor Agent {version} ({arch})")
