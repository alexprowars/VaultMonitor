"""Offline catalog and streaming checks with a real, disposable libvirt pool."""
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import socket
import subprocess
import sys
import threading
from unittest.mock import patch


def check_iso_download(root, pool):
    worker = dict(__name__="worker")
    source = "\n".join((root / (script + ".py")).read_text() for script in ("VMCore", "VMStorage", "VMISO"))
    exec(compile(source, "VMISO", "exec"), worker)
    worker["lv"].registerErrorHandler(lambda *_: None, None)
    catalog = worker["iso_catalog"]

    def reject(task, code):
        try:
            task()
        except ValueError as error:
            assert str(error) == code, error
        else:
            raise AssertionError(code)

    def metadata(url):
        sha = "a" * 64
        if url == worker["UBUNTU"]:
            return '<a href="24.04/"></a><a href="26.04/"></a><a href="27.04/"></a>'
        if url.startswith(worker["UBUNTU"]):
            if "24.04/" in url:
                raise TimeoutError()
            return "\n".join(sha + " *ubuntu-26.04." + v + "-live-server-amd64.iso" for v in ("9", "10", "11-beta"))
        if url.startswith(worker["DEBIAN"]):
            suffix = "netinst" if "iso-cd/" in url else "DVD-1"
            return (sha + "  debian-13.8.0-amd64-" + suffix + ".iso\n" +
                    sha + "  debian-99.0.0-amd64-DVD-10.iso\n" + sha + "  debian-edu-13.8.0-amd64-netinst.iso")
        assert url == worker["FEDORA"]
        return json.dumps([dict(version=v, arch="x86_64", size="900000", sha256=sha, link=
                           f"https://{host}/pub/fedora/linux/releases/{v}/Server/x86_64/iso/Fedora-Server-dvd-x86_64-{v}.iso")
                           for v, host in [("46 Beta", "download.fedoraproject.org"), ("47", "example.org"),
                                           ("45", "download.fedoraproject.org"), ("44", "download.fedoraproject.org")]])

    with patch.dict(worker, metadata=metadata, image_size=lambda _: 1234567):
        assert [i["edition"] for i in catalog("debian")["images"]] == ["Netinst", "DVD 1"]
        ubuntu = catalog("ubuntu")
        assert ubuntu["images"][0]["size"] == 1234567
        assert ubuntu["partial"] and [i["version"] for i in ubuntu["images"]] == ["26.04.10"]
        assert [i["version"] for i in catalog("fedora")["images"]] == ["45"]
    with patch.dict(worker, metadata=lambda _: "<html>error</html>"):
        reject(lambda: catalog("ubuntu"), "VM_ISO_CATALOG")
        reject(lambda: catalog("debian"), "VM_ISO_CATALOG")
        reject(lambda: catalog("fedora"), "VM_ISO_CATALOG")

    for url in ("file:///etc/hosts", "http://127.0.0.1/", "http://[::1]/", "http://169.254.169.254/",
                "https://u:p@public.org/", "http://10.2.3.4/", "http://[::ffff:127.0.0.1]/", "https://a.org:0/"):
        reject(lambda: worker["open_http"](url, 1), "VM_ISO_URL")

    payload = bytearray(1024 * 1024)
    start = 16 * 2048
    payload[start:start + 7] = b"\x01CD001\x01"
    payload[start + 80:start + 84] = (len(payload) // 2048).to_bytes(4, "little")
    payload[start + 128:start + 130] = (2048).to_bytes(2, "little")
    expected = hashlib.sha256(payload).hexdigest()

    proceed = threading.Event()

    class Server(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            if self.path.startswith("/redirect"):
                self.send_response(302)
                self.send_header("Location", "http://127.0.0.1/private" if self.path == "/redirect-local" else "/image")
                self.end_headers()
                return
            body = b"<html>not an image</html>" if self.path == "/bad" else payload
            self.send_response(200)
            if self.path != "/chunk":
                self.send_header("Content-Length", str(len(body) + int(self.path == "/short")))
            self.end_headers()
            if self.path == "/wait":
                proceed.wait(5)
            try:
                self.wfile.write(body)
            except (BrokenPipeError, ConnectionResetError):
                pass

    directory = Path(pool["path"])
    target = directory / "Тест ISO.iso"
    base = dict(pool=pool["id"], poolPath=str(directory), poolStamp=pool["stamp"], name=target.name, sha256=expected)
    events = []
    with ThreadingHTTPServer(("127.0.0.1", 0), Server) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        addresses = worker["public_addresses"]

        def local_test_endpoint(host, port):
            if host == "test.invalid":
                return [(socket.AF_INET, socket.SOCK_STREAM, 0, server.server_address)]
            return addresses(host, port)

        def download(path="/image", check=lambda: None, **kwargs):
            request = dict(base, url="http://test.invalid" + path, **kwargs)
            return worker["download_iso"](request, check, events.append)

        with patch.dict(worker, public_addresses=local_test_endpoint):
            reject(lambda: download(name="../a.iso"), "VM_ISO_NAME")
            reject(lambda: download(poolStamp="changed"), "VM_KVM_MOUNT")
            reject(lambda: download("/redirect-local"), "VM_ISO_URL")
            reject(lambda: download("/bad", sha256=""), "VM_ISO_FORMAT")
            reject(lambda: download("/short"), "VM_ISO_SIZE")
            reject(lambda: download(sha256="b" * 64), "VM_ISO_SHA")
            reject(lambda: download(size=7000), "VM_ISO_SIZE")
            with patch.dict(worker, check_space=lambda *_: worker["require"](False, "VM_ISO_SPACE")):
                reject(download, "VM_ISO_SPACE")

            events.clear()

            def cancel():
                if events:
                    raise ValueError("cancel")

            reject(lambda: download(check=cancel), "cancel")
            assert not list(directory.iterdir())
            result = download("/redirect")
            assert result["sha256"] == expected and result["bytes"] == len(payload)
            assert target.read_bytes() == payload and worker["volumes"](pool)[0]["iso"]
            try:
                download("/bad")
                raise AssertionError("Overwritten")
            except FileExistsError:
                assert target.read_bytes() == payload
            target.unlink()
            result = download("/chunk", sha256="")
            assert result["sha256"] == expected and events[-1]["total"] is None
            target.unlink()
            assert not list(directory.iterdir())
        # Exercise the actual stdin framing and EOF cancellation with a live
        # HTTP response and a second process trying to claim the destination.
        program = f"""
import socket
worker = dict(__name__="worker")
exec(compile({source!r}, "VMISO", "exec"), worker)
worker["public_addresses"] = lambda *_: [(socket.AF_INET, socket.SOCK_STREAM, 0, {server.server_address!r})]
worker["iso_main"]()
"""
        for scenario in ("disconnect", "collision", "success"):
            proceed.clear()
            with subprocess.Popen([sys.executable, "-I", "-c", program], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE) as proc:
                body = dict(base, op="download", url="http://test.invalid/wait")
                proc.stdin.write(json.dumps(body).encode() + b"\n")
                proc.stdin.flush()
                assert json.loads(proc.stdout.readline())["total"] == len(payload)
                assert not target.exists() and not worker["volumes"](pool)
                if scenario == "disconnect":
                    proc.stdin.close()
                if scenario == "collision":
                    target.write_bytes(b"existing")
                proceed.set()
                status = proc.wait(timeout=8)
                if scenario == "success":
                    assert status == 0, proc.stderr.read()
                    assert json.loads(proc.stdout.readlines()[-1])["sha256"] == expected
                    assert target.read_bytes() == payload
                elif scenario == "collision":
                    assert status != 0 and b"FileExistsError" in proc.stderr.read()
                    assert target.read_bytes() == b"existing"
                else:
                    assert status != 0 and not target.exists()
                target.unlink(missing_ok=True)
                assert not list(directory.iterdir())
        server.shutdown()
    print("ISO catalog, HTTP, verification, no-clobber and cancellation passed")
