"""Read bounded Nginx statistics without transferring request lines to the Mac."""

LOGS = Path("/var/log/nginx")
LOG_LIMIT = 10000
BYTE_LIMIT = 8 * 1024 * 1024
HOST = re.compile(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)+", re.I)
PASS = re.compile(r"(?:unix:/[a-zA-Z0-9_./-]+|(?:127\.0\.0\.1|\[::1\]):[0-9]{1,5})")
REQUEST = re.compile(rb'^[^"\r\n]*\[[^\]]+\] "[^"]*" ([1-5][0-9]{2}) ([0-9]{1,18}|-)(?: |$)')


def site_stamp(st):
    return f"{st.st_dev}:{st.st_ino}:{st.st_size}:{st.st_ctime_ns}"


def directives(text):
    # Only rewrite complete static directives. Keep comments, quoted strings
    # and braces out of the token stream and retain the original value spans.
    tokens, stack, rows = [], [], []
    for m in re.finditer(r'''#[^\n]*|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|[{};]|(?:\\.|[^\s{};#"'\\])+''', text):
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


def site_layout(text):
    rows = directives(text)
    names = {m[0].strip("\"'").lower() for _, key, args, _ in rows if key == "server_name" for m in args}
    domains = sorted(n for n in names if HOST.fullmatch(n))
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
    endpoint = passes[0][0] if single and len(passes) == 1 and len(passes[0]) == 1 and PASS.fullmatch(passes[0][0][0]) else None
    can_add_log = single and len(blocks) == 1 and not logs and 1 not in off_depths
    return dict(domains=domains, root=next(iter(roots)) if len(roots) == 1 else None,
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


def site_stats(path, layout):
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
    if fmt == "combined" and (logfile.name == "access.log" or same_log_elsewhere(path, logfile)):
        return dict(issue="shared")
    if fmt == "vhost_combined" and not layout["domains"]:
        return dict(issue="shared")
    try:
        with open(logfile, "rb", opener=lambda name, flags: os.open(name, flags | os.O_NONBLOCK | os.O_NOFOLLOW)) as src:
            st = os.fstat(src.fileno())
            if not stat.S_ISREG(st.st_mode):
                return dict(issue="format")
            offset = max(st.st_size - BYTE_LIMIT, 0)
            src.seek(offset)
            data = src.read(BYTE_LIMIT)
    except OSError:
        return dict(issue="missing", path=str(logfile))
    lines = data.splitlines()[int(offset > 0):]
    counts = [0] * 5
    traffic = skipped = 0
    for line in lines[-LOG_LIMIT:]:
        if fmt == "vhost_combined":
            host, _, line = line.partition(b" ")
            if host.split(b":")[0].decode("ascii", "ignore").lower() not in layout["domains"]:
                continue
        match = REQUEST.match(line)
        if not match:
            skipped += 1
            continue
        counts[int(match[1]) // 100 - 1] += 1
        traffic += 0 if match[2] == b"-" else int(match[2])
    if not sum(counts) and skipped:
        return dict(issue="format", path=str(logfile))
    return dict(path=str(logfile), counts=counts, bytes=traffic, skipped=skipped,
                limited=offset > 0 or len(lines) > LOG_LIMIT, hasExclusions=bool(layout["off_depths"]))


def site_report(path, data, st):
    layout = site_layout(data.decode())
    endpoint = layout["endpoint"]
    return dict(revision=site_stamp(st), domains=layout["domains"], root=layout["root"],
                endpoint=endpoint[0] if endpoint else None, canLog=layout["addLog"] is not None,
                statistics=site_stats(path, layout), targets=php_targets())
