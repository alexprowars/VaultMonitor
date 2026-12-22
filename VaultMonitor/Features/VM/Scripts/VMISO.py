"""Read the publishers' catalogs and stream an ISO directly into a libvirt pool."""
from concurrent.futures import ThreadPoolExecutor
import errno
import http.client
import select
import signal
import socket
import ssl
from urllib.parse import urljoin, urlsplit

DEBIAN = "https://cdimage.debian.org/debian-cd/current/amd64/"
UBUNTU = "https://releases.ubuntu.com/"
FEDORA = "https://fedoraproject.org/releases.json"
SHA256 = re.compile(r"[0-9a-fA-F]{64}")
MAX_METADATA = 2 * 1024 * 1024


def public_addresses(host, port):
    # Connect to the checked address, including after a redirect. Keep the
    # original hostname for the TLS certificate, SNI and Host header.
    addresses = []
    for family, kind, proto, _, addr in socket.getaddrinfo(host, port, type=socket.SOCK_STREAM):
        ip = ipaddress.ip_address(addr[0])
        if isinstance(ip, ipaddress.IPv6Address) and ip.ipv4_mapped:
            ip = ip.ipv4_mapped
        require(ip.is_global and not ip.is_multicast and not ip.is_reserved and not ip.is_loopback
                and not ip.is_link_local, "VM_ISO_URL")
        addresses.append((family, kind, proto, addr))
    return addresses


def open_http(url, timeout, method="GET"):
    require(isinstance(url, str) and 0 < len(url) <= 8192 and url.isascii() and url.isprintable()
            and not any(c in url for c in (" ", "\\", "#")), "VM_ISO_URL")
    try:
        parts = urlsplit(url)
        tls = parts.scheme == "https"
        port = parts.port if parts.port is not None else (443 if tls else 80)
        host = parts.hostname
    except ValueError:
        raise ValueError("VM_ISO_URL")
    require(parts.scheme in ("https", "http") and host and parts.username is None and port
            and re.fullmatch(r"[a-z0-9.:-]+", host), "VM_ISO_URL")
    context = ssl.create_default_context() if tls else None
    for family, kind, proto, addr in public_addresses(host, port):
        sock = socket.socket(family, kind, proto)
        try:
            sock.settimeout(timeout)
            sock.connect(addr)
        except OSError:
            sock.close()
            continue
        conn = (http.client.HTTPSConnection(host, port, context=context) if tls
                else http.client.HTTPConnection(host, port))
        try:
            conn.sock = context.wrap_socket(sock, server_hostname=host) if tls else sock
            target = (parts.path or "/") + ("?" + parts.query if parts.query else "")
            conn.request(method, target, headers={"User-Agent": "VaultMonitor", "Connection": "close"})
            return conn, conn.getresponse()
        except BaseException:
            conn.close()
            sock.close()
            raise
    raise ValueError("VM_ISO_NETWORK")


@contextlib.contextmanager
def http_body(url, timeout=20, method="GET"):
    for _ in range(7):
        conn, response = open_http(url, timeout, method)
        with contextlib.closing(conn), response:
            if response.status in (301, 302, 303, 307, 308):
                location = response.getheader("Location")
                require(location, "VM_ISO_URL")
                target = urljoin(url, location)
                require(urlsplit(url).scheme != "https" or urlsplit(target).scheme == "https", "VM_ISO_URL")
                url = target
                continue
            require(response.status == 200 and not response.getheader("Content-Range")
                    and response.getheader("Content-Encoding", "identity").lower() == "identity", "VM_ISO_HTTP")
            yield response
            return
    raise ValueError("VM_ISO_URL")


def metadata(url):
    with http_body(url, timeout=8) as response:
        raw = response.read(MAX_METADATA + 1)
        require(0 < len(raw) <= MAX_METADATA, "VM_ISO_CATALOG")
        return raw.decode("utf-8")


def image_size(url):
    # Debian and Ubuntu checksum files do not include byte counts. A mirror
    # without HEAD support still works, with the size checked on GET.
    with contextlib.suppress(ValueError, OSError, http.client.HTTPException):
        with http_body(url, timeout=4, method="HEAD") as response:
            length = response.getheader("Content-Length", "")
            if re.fullmatch(r"[1-9][0-9]{0,17}", length):
                return int(length)
    return None


def sums_images(base, pattern, editions):
    # Both SHA256SUMS formats (binary '*' and text ' ') occur in practice.
    latest = {}
    for line in metadata(base + "SHA256SUMS").splitlines():
        match = re.fullmatch(r"([a-fA-F0-9]{64})\s+[*]?(\S+\.iso)", line)
        if not match:
            continue
        checksum, filename = match.groups()
        release = re.fullmatch(pattern, filename)
        if not release:
            continue
        version, variant = release.groups()
        key = tuple(map(int, version.split(".")))
        if variant not in latest or key > latest[variant][0]:
            latest[variant] = (key, dict(version=version, edition=editions[variant], url=base + filename,
                                         sha256=checksum.lower(), name=filename))
    return [latest[k][1] for k in editions if k in latest]


def debian_images(folder):
    editions = {"netinst": "Netinst", "DVD-1": "DVD 1"}
    return sums_images(DEBIAN + folder + "/", r"debian-(\d+(?:\.\d+)+)-amd64-(netinst|DVD-1)\.iso", editions)


def ubuntu_images(series):
    return sums_images(UBUNTU + series + "/",
                       r"ubuntu-(" + re.escape(series) + r"(?:\.\d+)?)-(live-server|desktop)-amd64\.iso",
                       {"live-server": "Server LTS", "desktop": "Desktop LTS"})


def fedora_images():
    editions = {"Server-dvd": "Server DVD", "Server-netinst": "Server Netinst", "Workstation-Live": "Workstation Live"}
    releases = {}
    for item in json.loads(metadata(FEDORA)):
        if not isinstance(item, dict):
            continue
        version = str(item.get("version", ""))
        if item.get("arch") != "x86_64" or not re.fullmatch(r"[0-9]+", version):
            continue
        base = "https://download.fedoraproject.org/pub/fedora/linux/releases/" + version + "/"
        url, checksum = item.get("link", ""), item.get("sha256", "")
        if not isinstance(url, str) or not url.startswith(base) or not SHA256.fullmatch(str(checksum)):
            continue
        match = re.fullmatch(r"(Server|Workstation)/x86_64/iso/Fedora-(Server-dvd|Server-netinst|Workstation-Live)"
                             r"-[a-zA-Z0-9._-]+\.iso", url[len(base):])
        if match and match[2].startswith(match[1] + "-"):
            releases.setdefault(int(version), {})[match[2]] = dict(
                version=version, edition=editions[match[2]], url=url, name=url.rsplit("/", 1)[1],
                sha256=checksum.lower(), size=int(item["size"]))
    if not releases:
        return []
    latest = releases[max(releases)]
    return [latest[k] for k in editions if k in latest]


def iso_catalog(distro):
    images = []
    expected = 0
    try:
        if distro == "fedora":
            images = fedora_images()
            expected = 3
        else:
            if distro == "debian":
                load, sources = debian_images, ["iso-cd", "iso-dvd"]
                expected = 2
            else:
                require(distro == "ubuntu")
                # Ubuntu's LTS series are the April releases in even years.
                series = set(re.findall(r'href="([0-9][02468]\.04)/"', metadata(UBUNTU)))
                load, sources = ubuntu_images, sorted(series, reverse=True)[:2]
                expected = 4
            with ThreadPoolExecutor(max_workers=4) as executor:
                jobs = [executor.submit(load, src) for src in sources]
                for job in jobs:
                    with contextlib.suppress(ValueError, OSError, http.client.HTTPException):
                        images.extend(job.result())
                sizes = executor.map(image_size, [image["url"] for image in images])
                for image, size in zip(images, sizes):
                    image["size"] = size
    except (ValueError, KeyError, TypeError, OSError, http.client.HTTPException):
        raise ValueError("VM_ISO_CATALOG")
    require(images, "VM_ISO_CATALOG")
    return dict(images=images, partial=len(images) < expected)


def check_space(directory, needed):
    fs = os.fstatvfs(directory)
    require(needed <= fs.f_bavail * fs.f_frsize, "VM_ISO_SPACE")


def check_iso(header, count):
    # Hybrid boot images can start with an MBR. Check the volume descriptors.
    for offset in range(16 * 2048, min(32 * 2048, len(header) - 2047), 2048):
        identifier = header[offset + 1:offset + 6]
        if identifier in (b"NSR02", b"NSR03"):
            return
        if identifier == b"CD001" and header[offset] == 1:
            blocks = int.from_bytes(header[offset + 80:offset + 84], "little")
            block_size = int.from_bytes(header[offset + 128:offset + 130], "little")
            require(blocks > 0 and block_size > 0 and blocks * block_size <= count, "VM_ISO_FORMAT")
            return
    raise ValueError("VM_ISO_FORMAT")


def receive_iso(response, dest, directory, r, check_cancelled, report):
    length = response.getheader("Content-Length")
    require(length is None or re.fullmatch(r"[0-9]{1,19}", length), "VM_ISO_HTTP")
    total = int(length) if length is not None else None
    require(total is None or total > 0, "VM_ISO_FORMAT")
    expected = r.get("size")
    require(expected is None or (type(expected) is int and expected > 0 and total in (None, expected)), "VM_ISO_SIZE")
    total = total or expected
    check_space(directory, total or 1)
    report(dict(bytes=0, total=total, rate=0))
    sha = hashlib.sha256()
    header = bytearray()
    count = previous = 0
    checked_until = 16 * 1024 * 1024 if total else 0
    last = time.monotonic()
    while True:
        check_cancelled()
        chunk = response.read1(256 * 1024)
        if not chunk:
            break
        count += len(chunk)
        require(not total or count <= total, "VM_ISO_SIZE")
        if len(header) < 65536:
            header.extend(chunk[:65536 - len(header)])
            if len(header) == 65536:
                check_iso(header, total or sys.maxsize)
        if count > checked_until:
            check_space(directory, (total - count + len(chunk)) if total else len(chunk))
            checked_until = count + 16 * 1024 * 1024
        dest.write(chunk)
        sha.update(chunk)
        now = time.monotonic()
        if now - last >= 0.5:
            report(dict(bytes=count, total=total, rate=(count - previous) / (now - last)))
            previous, last = count, now
    require(not total or count == total, "VM_ISO_SIZE")
    check_iso(header, count)
    actual = sha.hexdigest()
    require(not r["sha256"] or r["sha256"].lower() == actual, "VM_ISO_SHA")
    dest.flush()
    os.fsync(dest.fileno())
    return dict(bytes=count, total=count, rate=0, sha256=actual)


@contextlib.contextmanager
def iso_pool(r):
    try:
        conn, _ = connected(True)
    except lv.libvirtError:
        raise ValueError("VM_KVM_CONNECT")
    try:
        yield get_pool(conn, r)
    finally:
        conn.close()


def download_iso(r, check_cancelled, report):
    filename = r["name"]
    require(isinstance(filename, str) and filename.isprintable() and filename == filename.strip()
            and filename.lower().endswith(".iso") and not filename.startswith(".")
            and "/" not in filename and "\\" not in filename and len(filename.encode()) <= 255, "VM_ISO_NAME")
    require(r["sha256"] == "" or SHA256.fullmatch(r["sha256"]), "VM_ISO_SHA")
    with iso_pool(r) as (_, path):
        directory = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    temp = ".vaultmonitor-" + uuid.uuid4().hex + ".part"
    try:
        require(os.path.samestat(path.stat(), os.fstat(directory)), "VM_KVM_MOUNT")
        try:
            os.stat(filename, dir_fd=directory, follow_symlinks=False)
        except FileNotFoundError:
            pass
        else:
            raise FileExistsError(filename)
        check_cancelled()
        fd = os.open(temp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=directory)
        original = os.fstat(fd)

        def discard_partial():
            with contextlib.suppress(FileNotFoundError):
                if os.path.samestat(os.stat(temp, dir_fd=directory, follow_symlinks=False), original):
                    os.unlink(temp, dir_fd=directory)

        try:
            with os.fdopen(fd, "wb") as dest:
                with http_body(r["url"]) as response:
                    result = receive_iso(response, dest, directory, r, check_cancelled, report)
                # Revalidate the pool after the long network operation. Never
                # publish to a different mount or replace a competing download.
                with iso_pool(r) as (pool, current):
                    require(os.path.samestat(current.stat(), os.fstat(directory)), "VM_KVM_MOUNT")
                    info = os.stat(temp, dir_fd=directory, follow_symlinks=False)
                    require(info.st_nlink == 1 and os.path.samestat(info, original), "VM_KVM_CHANGED")
                    check_cancelled()
                    os.fchmod(fd, 0o644)
                    # Publish the open file, even if the temporary name races a rename.
                    os.link(f"/proc/self/fd/{fd}", filename, dst_dir_fd=directory, follow_symlinks=True)
                    discard_partial()
                    with contextlib.suppress(lv.libvirtError):
                        pool.refresh(0)
            return result
        except BaseException:
            discard_partial()
            raise
    finally:
        os.close(directory)


def iso_main():
    def report(event):
        print(json.dumps(event, allow_nan=False), flush=True)

    def interrupted(*_):
        raise SystemExit(1)

    for sig in (signal.SIGHUP, signal.SIGTERM, signal.SIGINT):
        signal.signal(sig, interrupted)
    lv.registerErrorHandler(lambda *_: None, None)
    request = json.loads(sys.stdin.buffer.readline(65536))
    if request["op"] == "catalog":
        report(iso_catalog(request["distro"]))
        return
    require(request["op"] == "download")
    # The client keeps stdin open after the JSON line. EOF means Cancel
    # or a disconnected SSH channel, even with a multiplexed connection.
    poller = select.poll()
    poller.register(sys.stdin, select.POLLIN | select.POLLHUP | select.POLLERR)

    def check_cancelled():
        if poller.poll(0):
            interrupted()

    report(download_iso(request, check_cancelled, report))


if __name__ == "__main__":
    try:
        iso_main()
    except PermissionError:
        sys.exit("VM_KVM_PERMISSION")
    except FileExistsError:
        sys.exit("VM_KVM_EXISTS")
    except lv.libvirtError:
        sys.exit("VM_KVM_MOUNT")
    except ssl.SSLError:
        sys.exit("VM_ISO_TLS")
    except ValueError as e:
        sys.exit(str(e) if re.fullmatch(r"VM_(?:KVM|ISO)_[A-Z_]+", str(e)) else "VM_ISO_URL")
    except OSError as e:
        sys.exit("VM_ISO_SPACE" if e.errno in (errno.ENOSPC, errno.EDQUOT) else "VM_ISO_NETWORK")
    except (KeyError, TypeError, http.client.HTTPException):
        sys.exit("VM_ISO_HTTP")
