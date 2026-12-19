"""Reproduce the bind conflict, then verify both modes over loopback only."""
import json
import shutil
import socket
import subprocess
import time

tool = shutil.which("iperf3")
if not tool:
    raise SystemExit("Install iperf3 first")

with socket.socket() as sock:
    sock.bind(("127.0.0.1", 0))
    port = str(sock.getsockname()[1])

server = [tool, "-s", "-B", "127.0.0.1", "-p", port]
client = [tool, "-c", "127.0.0.1", "-p", port, "-t", "3", "-b", "10M", "-J", "--connect-timeout", "5000"]

def measure(reverse):
    result = subprocess.run(client + (["-R"] if reverse else []), capture_output=True, check=True, timeout=12)
    report = json.loads(result.stdout)
    assert report["end"]["sum_received"]["bits_per_second"] > 0
    assert bool(report["start"]["test_start"]["reverse"]) == reverse

def start(extra):
    process = subprocess.Popen(server + extra, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    time.sleep(0.25)
    if process.poll() is not None:
        raise RuntimeError(process.stderr.read().decode())
    return process

def finish(process):
    if process.poll() is None:
        process.terminate()
    process.wait(timeout=5)

daemon = start([])
try:
    conflict = subprocess.run(server + ["-1"], capture_output=True, timeout=3)
    assert conflict.returncode and b"Address already in use" in conflict.stderr, conflict.stderr
    print("Confirmed bind conflict on a private loopback port")
    for reverse in [False, True]:
        measure(reverse)
        assert daemon.poll() is None
    print("Both directions passed using the existing server")
finally:
    finish(daemon)

for reverse in [False, True]:
    single = start(["-1"])
    try:
        measure(reverse)
        assert single.wait(timeout=5) == 0
    finally:
        finish(single)
print("Both directions passed with successive single-use servers on the same port")
