"""Bounded Nginx statistics. Never send raw access log lines to the Mac."""
from collections import deque
from datetime import datetime
from functools import lru_cache

LOGS = Path("/var/log/nginx")
LOG_LIMIT = 10000
BYTE_LIMIT = 8 * 1024 * 1024
HOST = re.compile(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)+", re.I)
PASS = re.compile(r"(?:unix:/[a-zA-Z0-9_./-]+|(?:127\.0\.0\.1|\[::1\]):[0-9]{1,5})")
REQUEST = re.compile(rb'^[^"\r\n]*\[([^\]]+)\] "([^"]*)" ([1-5][0-9]{2}) ([0-9]{1,18}|-)(?: |$)')


@lru_cache(maxsize=2048)
def request_time(value):
    try:
        return int(datetime.strptime(value.decode("ascii"), "%d/%b/%Y:%H:%M:%S %z").timestamp())
    except (ValueError, OverflowError):
        return None


def site_stamp(st):
    return f"{st.st_dev}:{st.st_ino}:{st.st_size}:{st.st_ctime_ns}"


def directives(text):
    # Only rewrite complete static directives. Keep comments, quoted strings
    # and braces out of the token stream and retain the original value spans.
    tokens, stack, rows = [], [], []
    for m in re.finditer(r'''#[^\n]*|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|[{};]|(?:\$\{\w+\}|\\.|[^\s{};#"'\\])+''', text):
        word = m[0]
        if word.startswith("#"):
            continue
        if word == "{":
            stack.append((tokens[0][0] if tokens else "", m.end()))
        elif word == "}":
            if stack:
                stack.pop()
        elif word == ";":
            if tokens and stack and stack[0][0] == "server":
                rows.append((stack[0][1], tokens[0][0], tokens[1:], len(stack)))
        else:
            tokens.append(m)
            continue
        tokens = []
    return rows


class ServerValues:
    """Resolve literal paths and sockets in one server block, without evaluating rewrites."""
    def __init__(self, rows):
        self.names, self.assignments, self.defaults = {}, {}, set()
        for block, key, args, depth in rows:
            if key == "server_name" and args:
                self.names.setdefault(block, args[0][0].strip("\"'").lower())
            if key == "set" and len(args) == 2:
                name = (block, args[0][0].strip("\"'").lower())
                self.assignments.setdefault(name, set()).add(args[1][0].strip("\"'"))
                if depth == 1:
                    self.defaults.add(name)

    def candidates(self, block, raw):
        value = raw.strip("\"'")
        host = self.names.get(block, "")
        if HOST.fullmatch(host):
            value = re.sub(r"\$\{server_name\}|\$server_name\b", host, value)
        variable = re.match(r"^\$(?:\{(\w+)\}|(\w+))(?=/|$)", value)
        if not variable:
            return {value}
        name = (block, "$" + (variable[1] or variable[2]).lower())
        # A conditional set alone cannot account for requests that skip it.
        # Keep all branches, including overrides in nested locations.
        if name not in self.defaults:
            return {value}
        choices = self.assignments[name]
        # Bound expansion when a variable is referenced by many locations.
        if len(choices) > 32:
            return {value}
        for choice in choices:
            if not (choice.startswith("/") or PASS.fullmatch(choice)) or "$" in choice or "\\" in choice:
                return {value}
        return {v + value[variable.end():] for v in choices}

    def unique(self, rows, key):
        values = set()
        for block, directive, args, _ in rows:
            if directive != key:
                continue
            if len(args) != 1:
                return None
            values.update(self.candidates(block, args[0][0]))
            if len(values) != 1:
                return None
        return next(iter(values), None)


def local_proxy_port(proxies):
    # Several routes can lead to the same published port. Every one must agree.
    ports = set()
    for args in proxies:
        if len(args) != 1:
            return None
        match = re.fullmatch(r"https?://127\.0\.0\.1:([0-9]{1,5})(?:/.*)?", args[0][0].strip("\"'"))
        if not match or not 1 <= int(match[1]) <= 65535:
            return None
        ports.add(int(match[1]))
    return next(iter(ports)) if len(ports) == 1 else None


def site_layout(text, *, discover=False):
    rows = directives(text)
    names = dict.fromkeys(m[0].strip("\"'").lower() for _, key, args, _ in rows if key == "server_name" for m in args)
    domains = [n for n in names if len(n) <= 253 and HOST.fullmatch(n)]
    roots = {v[0][0].strip("\"'") for _, k, v, _ in rows if k == "root" and len(v) == 1}
    passes = [v for _, k, v, _ in rows if k == "fastcgi_pass"]
    logs = set()
    off_depths = set()
    for _, key, args, depth in rows:
        if key != "access_log" or not args:
            continue
        destination = args[0][0].strip("\"'")
        if destination == "off":
            # A location may opt out while the rest of the server logs normally.
            off_depths.add(depth)
            continue
        fmt = args[1][0].strip("\"'") if len(args) > 1 and "=" not in args[1][0] else "combined"
        logs.add((destination, fmt))
    blocks = set(b for b, k, _, _ in rows if k == "server_name")
    single = len(names) == 1 and len(domains) == 1
    direct = passes[0][0] if len(passes) == 1 and len(passes[0]) == 1 and PASS.fullmatch(passes[0][0][0]) else None
    endpoint = direct if single else None
    root = next(iter(roots)) if len(roots) == 1 else None
    pool = direct[0] if direct else None
    if discover:
        # A server-level document root may coexist with location-specific roots.
        # Inferred paths and sockets are for display only, never edits or removal.
        variables = ServerValues(rows)
        defaults = [row for row in rows if row[1] == "root" and row[3] == 1]
        root = variables.unique(defaults or rows, "root")
        if root and ("$" in root or not root.startswith("/")):
            root = None
        resolved = variables.unique(rows, "fastcgi_pass")
        pool = resolved if resolved and PASS.fullmatch(resolved) else None
    can_add_log = single and len(blocks) == 1 and not logs and 1 not in off_depths
    # Display aliases and the matching pool, but keep the stricter single-name rule for edits.
    main = {b for b, k, v, _ in rows if k == "server_name" and domains
            and any(m[0].strip("\"'").lower() == domains[0] for m in v)}
    listen = [v for b, k, v, _ in rows if b in main and k == "listen" and v]
    ports = {int(m[1]) for v in listen
             if (m := re.fullmatch(r"(?:(?:0\.0\.0\.0|127\.0\.0\.1|\*):)?(80|443)", v[0][0]))
             and ("ssl" in [x[0] for x in v]) == (m[1] == "443")}
    certificates = {v[0][0].strip("\"'") for b, k, v, _ in rows if b in main and k == "ssl_certificate" and len(v) == 1}
    proxies = [v for _, k, v, _ in rows if k == "proxy_pass"]
    proxy_port = local_proxy_port(proxies) if not passes and (discover or len(proxies) == 1) else None
    runtime = ("php" if passes else "proxy" if proxies
               else "unknown" if any(k == "include" for _, k, _, _ in rows) else "static" if roots else "unknown")
    return dict(domains=domains, root=root, runtime=runtime, pool=pool, certificates=certificates,
                proxyPort=proxy_port,
                port=max(ports) if ports else 80 if main and not listen else None,
                endpoint=endpoint, logs=logs, off_depths=off_depths, addLog=next(iter(blocks)) if can_add_log else None)


def same_log_elsewhere(path, logfile):
    # Treat a named combined log as shared if another enabled vhost declares it.
    for link in (NGINX / "sites-enabled").rglob("*"):
        if not link.is_file() or link.resolve() == path:
            continue
        try:
            if link.stat().st_size > CONFIG_LIMIT:
                return True
            for _, key, args, _ in directives(link.read_text()):
                if key == "access_log" and args and args[0][0].strip("\"'") == str(logfile):
                    return True
        except (OSError, UnicodeError):
            return True
    return False


def site_stats(path, layout, shared=same_log_elsewhere, compact=False, events=False):
    logs = layout["logs"]
    if not logs:
        return dict(issue="off" if 1 in layout["off_depths"] else "inherited")
    if len(logs) != 1:
        return dict(issue="multiple")
    destination, fmt = next(iter(logs))
    logfile = Path(destination)
    if (logfile.parent != LOGS or not re.fullmatch(r"[a-zA-Z0-9_][a-zA-Z0-9_.-]*", logfile.name)
            or fmt not in ("combined", "vhost_combined")):
        return dict(issue="format")
    if fmt == "combined" and (logfile.name == "access.log" or shared(path, logfile)):
        return dict(issue="shared")
    if fmt == "vhost_combined" and not layout["domains"]:
        return dict(issue="shared")
    limit, size = (2000, 512 * 1024) if compact else (LOG_LIMIT, BYTE_LIMIT)
    try:
        with open(logfile, "rb", opener=lambda name, flags: os.open(name, flags | os.O_NONBLOCK | os.O_NOFOLLOW)) as src:
            st = os.fstat(src.fileno())
            if not stat.S_ISREG(st.st_mode):
                return dict(issue="format")
            offset = max(st.st_size - size, 0)
            src.seek(offset)
            data = src.read(size)
    except OSError:
        return dict(issue="missing", path=str(logfile))
    lines = data.splitlines()[int(offset > 0):]
    counts = [0] * 5
    traffic = skipped = 0
    now = int(time.time())
    minutes = [0] * 15
    recent = deque(maxlen=100)
    oldest = None
    for line in lines[-limit:]:
        if fmt == "vhost_combined":
            host, _, line = line.partition(b" ")
            if host.split(b":")[0].decode("ascii", "ignore").lower() not in layout["domains"]:
                continue
        match = REQUEST.match(line)
        if not match:
            skipped += 1
            continue
        if match[2].startswith(b"HEAD / HTTP/") and b'"VaultMonitor/Health"' in line:
            continue
        code = int(match[3])
        counts[code // 100 - 1] += 1
        traffic += 0 if match[4] == b"-" else int(match[4])
        stamp = request_time(match[1])
        if stamp is not None:
            oldest = stamp if oldest is None else min(stamp, oldest)
            if 0 <= now - stamp < 900:
                minutes[14 - (now - stamp) // 60] += 1
        if events:
            request = re.match(rb"([A-Z]{1,16}) (/[^ ?#]*)", match[2])
            recent.append(dict(time=stamp, status=code,
                               request=request[0][:256].decode("utf8", "replace") if request else "—"))
    if not sum(counts) and skipped:
        return dict(issue="format", path=str(logfile))
    limited = offset > 0 or len(lines) > limit
    if limited and oldest is not None:
        # Do not draw zeros for time outside the sampled portion of a busy log.
        minutes = minutes[-max(1, (now - oldest) // 60 + 1):]
    return dict(path=str(logfile), counts=counts, bytes=min(traffic, 2**63 - 1), skipped=skipped,
                minutes=minutes if oldest is not None or not sum(counts) else None,
                partialMinute=limited and (oldest is None or oldest > now - 60),
                events=list(reversed(recent)) if events else None,
                limited=limited, hasExclusions=bool(layout["off_depths"]))


def site_report(path, data, st, events=False, probe=False):
    layout = site_layout(data.decode(), discover=True)
    endpoint = layout["endpoint"]
    targets = php_targets()
    info = site_identity(layout, targets)
    if probe and info["domains"] and info["port"] and len(list(site_links(NGINX / "sites-enabled", path))) == 1:
        check_site(info)
    result = dict(revision=site_stamp(st), domains=layout["domains"], root=layout["root"], summary=info,
                  endpoint=endpoint[0] if endpoint else None, canLog=layout["addLog"] is not None,
                  statistics=site_stats(path, layout, events=events), targets=targets)
    try:
        result["database"] = linked_database(path, layout["domains"])
    except (OSError, SystemExit, TypeError, KeyError, ValueError, RuntimeError):
        result["metadataError"] = True
    return result
