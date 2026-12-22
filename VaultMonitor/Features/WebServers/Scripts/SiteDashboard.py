"""Read-only site discovery. A bad vhost must not hide unrelated projects."""
import http.client
import socket
import ssl
from concurrent.futures import ThreadPoolExecutor


def enabled_sites(layouts):
    # Index once per refresh, including links not represented by the UI inventory.
    # Unknown owners make combined logs unsafe to attribute to a single site.
    owners, active = {}, {}
    complete = True
    for link in (NGINX / "sites-enabled").rglob("*"):
        try:
            if not link.is_file():
                continue
            path = link.resolve(strict=True)
            active[path] = active.get(path, 0) + 1
            if path in layouts:
                logs = layouts[path]["logs"]
            else:
                data, _ = current_file(path)
                logs = site_layout(data.decode())["logs"]
            for filename, _ in logs:
                owners.setdefault(Path(filename), set()).add(path)
        except (OSError, ValueError, RuntimeError, SystemExit):
            complete = False

    def shared(path, logfile):
        return not complete or bool(owners.get(logfile, set()) - {path})

    return active, shared


@lru_cache(maxsize=256)
def certificate_expiry(filename):
    # Read only a Certbot full chain, never arbitrary config-supplied paths.
    try:
        chain = Path(filename)
        actual = chain.resolve(strict=True)
        archive = CERTS.parent / "archive" / chain.parent.name
        if actual != chain and not (actual.parent == archive and re.fullmatch(r"fullchain[0-9]+\.pem", actual.name)):
            return None
        with open(actual, "rb", opener=lambda n, f: os.open(n, f | os.O_NONBLOCK | os.O_NOFOLLOW)) as src:
            if not stat.S_ISREG(os.fstat(src.fileno()).st_mode):
                return None
            result = subprocess.run(["openssl", "x509", "-noout", "-enddate"], input=src.read(65536),
                                    stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=2)
        if result.returncode == 0:
            return ssl.cert_time_to_seconds(result.stdout.decode().strip().split("=", 1)[1])
    except (OSError, ValueError, RuntimeError, IndexError, subprocess.TimeoutExpired):
        pass
    return None


@lru_cache(maxsize=1)
def local_containers():
    # Query the local engine only when a literal IPv4 loopback proxy is present.
    ports = {}
    if not Path("/var/run/docker.sock").is_socket():
        return ports
    try:
        result = subprocess.run(["docker", "--host", "unix:///var/run/docker.sock", "ps", "--format",
                                 "{{.Names}}\t{{.Ports}}"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL, timeout=3, text=True)
        if result.returncode == 0:
            for line in result.stdout.splitlines():
                name, _, bindings = line.partition("\t")
                for port in re.findall(r"(?:^|,\s*)(?:127\.0\.0\.1|0\.0\.0\.0):([0-9]+)->[0-9]+/tcp", bindings):
                    ports.setdefault(int(port), set()).add(name)
    except (OSError, ValueError, subprocess.TimeoutExpired):
        pass
    return ports


def site_identity(layout, targets):
    pools = [p for p in targets if p["endpoint"] == layout["pool"]]
    result = dict(domains=layout["domains"], root=layout["root"], runtime=layout["runtime"],
                  pool=pools[0] if len(pools) == 1 else None, port=layout["port"],
                  tls=bool(layout["certificates"]) or layout["port"] == 443)
    if layout["proxyPort"]:
        matches = local_containers().get(layout["proxyPort"], set())
        if len(matches) == 1:
            result.update(runtime="docker", container=next(iter(matches)))
    if len(layout["certificates"]) == 1:
        chain = Path(next(iter(layout["certificates"])))
        if (chain.parent.parent == CERTS and chain.name == "fullchain.pem"
                and re.fullmatch(r"[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,199}", chain.parent.name)):
            result.update(certificate=chain.parent.name, expires=certificate_expiry(str(chain)))
    return result


def check_site(info):
    # Only loopback, fixed ports, no proxies, redirects, DNS, cookies or response bodies.
    # The first literal hostname selects the vhost for both HTTP and TLS.
    host, port = info["domains"][0], info["port"]
    start = time.monotonic()
    try:
        with contextlib.ExitStack() as stack:
            conn = stack.enter_context(socket.create_connection(("127.0.0.1", port), timeout=1.5))
            if port == 443:
                conn = stack.enter_context(ssl.create_default_context().wrap_socket(conn, server_hostname=host))
            conn.sendall(f"HEAD / HTTP/1.1\r\nHost: {host}\r\nUser-Agent: VaultMonitor/Health\r\nConnection: close\r\n\r\n".encode("ascii"))
            with http.client.HTTPResponse(conn, method="HEAD") as reply:
                reply.begin()
                info.update(status=reply.status, milliseconds=round((time.monotonic() - start) * 1000))
    except ssl.SSLError:
        info["failure"] = "tls"
    except socket.timeout:
        info["failure"] = "timeout"
    except (OSError, ValueError, http.client.HTTPException):
        info["failure"] = "connection"


def site_dashboard(req):
    layouts = {}
    for value in req["paths"]:
        try:
            path = target(dict(kind="nginx", path=value))
            data, _ = current_file(path)
            if data is not None:
                layouts[path] = site_layout(data.decode(), discover=True)
        except (ValueError, RuntimeError, OSError, SystemExit):
            continue  # The client keeps the original row and shows the read error.
    active, shared = enabled_sites(layouts)
    targets = php_targets()
    rows, checks = {}, []
    for path, layout in layouts.items():
        info = site_identity(layout, targets)
        rows[str(path)] = dict(summary=info, statistics=site_stats(path, layout, shared, compact=True))
        if (req.get("probe") is True and active.get(path) == 1 and info["domains"] and info["port"]):
            checks.append(info)
    if checks:
        deadline = time.monotonic() + 8

        def bounded(info):
            if time.monotonic() < deadline:
                check_site(info)
            else:
                info["failure"] = "skipped"
        with ThreadPoolExecutor(max_workers=8) as pool:
            list(pool.map(bounded, checks))
    return rows
