"""One Nginx renderer for read-only preview and publication."""
import hashlib
import ipaddress
import shutil
import urllib.parse

PHP_KINDS = ("php", "wordpress", "laravel", "symfony")
REMOTE_KINDS = ("proxy", "docker", "redirect")
AUTH_DIR = Path("/etc/nginx/vaultmonitor-auth")
NODE_BINARY = Path("/usr/bin/node")
PHP_BIN = Path("/usr/bin")


def nginx_features():
    result = subprocess.run(["/usr/sbin/nginx", "-V"], stdin=subprocess.DEVNULL, capture_output=True, timeout=5)
    flags = (result.stdout + result.stderr).decode("utf8", "replace")
    version = re.search(r"nginx/(\d+)\.(\d+)\.(\d+)", flags)
    return dict(http2="--with-http_v2_module" in flags, http3="--with-http_v3_module" in flags,
                modern=bool(version and tuple(map(int, version.groups())) >= (1, 25, 1)))


def wizard_catalog():
    versions = sorted((p.name for p in PHP_ROOT.glob("*") if PHP_VERSION.fullmatch(p.name)
                       and (p / "fpm/pool.d").is_dir()), reverse=True)
    certificates = sorted(p.name for p in CERTS.glob("*") if POOL_NAME.fullmatch(p.name)
                          and (p / "privkey.pem").is_file() and (certificate_expiry(str(p / "fullchain.pem")) or 0) > time.time())
    ports = [dict(name=next(iter(names)), port=port) for port, names in sorted(local_containers().items()) if len(names) == 1]
    supervisor = bool(shutil.which("supervisorctl"))
    return dict(targets=php_targets(), versions=versions, certificates=certificates, ports=ports,
                wordpress=bool(shutil.which("wp")), composer=bool(shutil.which("composer")),
                supervisor=supervisor, supervisorRunning=supervisor_running() if supervisor else None,
                node=NODE_BINARY.is_file(), **nginx_features())


def validate_domains(names):
    config_require(isinstance(names, list) and 1 <= len(names) <= 32 and
                   all(isinstance(d, str) and d.isascii() and len(d) <= 253 and d.lower() == d and HOST.fullmatch(d)
                       for d in names) and len(names) == len(set(names)), "ALIASES")


def check_certificate(name, domains, inspect=False):
    config_require(isinstance(name, str) and POOL_NAME.fullmatch(name) and (CERTS / name / "privkey.pem").is_file(), "CERT_MATCH")
    chain = str(CERTS / name / "fullchain.pem")
    config_require((certificate_expiry(chain) or 0) > time.time(), "CERT_MATCH")
    names, uncovered = [], []
    for i, host in enumerate(domains):
        args = ["openssl", "x509", "-noout", "-in", chain, "-checkhost", host]
        if inspect and i == 0:
            args.extend(["-ext", "subjectAltName"])
        result = subprocess.run(args, stdin=subprocess.DEVNULL, capture_output=True, timeout=4)
        output = result.stdout.decode("utf8", "replace")
        if inspect and i == 0:
            # Display DNS SANs only. OpenSSL checks each host, including wildcard depth.
            for value in re.findall(r"(?:^|[,\s])DNS:((?:\*\.)?[A-Za-z0-9.-]+)(?=\s|,|$)", output.lower(), re.I):
                if HOST.fullmatch(value.removeprefix("*.")) and value not in names:
                    names.append(value)
        if f"Hostname {host} does NOT match certificate" in output.splitlines():
            config_require(inspect, "CERT_MATCH:" + host)
            uncovered.append(host)
        else:
            config_require(result.returncode == 0 and f"Hostname {host} does match certificate" in output.splitlines(), "CERT_MATCH")
    return dict(names=names, uncovered=uncovered)


def destination(url):
    # Literal HTTP(S) destination, no userinfo, variables or configuration syntax.
    config_require(isinstance(url, str) and len(url) <= 2048 and
                   re.fullmatch(r"https?://(?:[a-zA-Z0-9._-]+|\[[0-9a-fA-F:]+\])(?::[0-9]{1,5})?(?:/[a-zA-Z0-9_./~%-]*)?", url), "UPSTREAM")
    try:
        parts = urllib.parse.urlsplit(url)
        config_require(parts.hostname and parts.port != 0 and ".." not in parts.path.split("/"), "UPSTREAM")
    except ValueError:
        config_require(False, "UPSTREAM")
    return url


def validate_options(req):
    domain = req["domain"]
    config_require(len(domain) <= 200 and HOST.fullmatch(domain), "SITE")
    opt = req.get("options", {})
    kind = opt.get("kind", "php" if req.get("target") else "static")
    config_require(kind in (*PHP_KINDS, *REMOTE_KINDS, "static", "node", "customTemplate"), "SITE")
    keys = template_keys(req) if kind == "customTemplate" else set()
    if "installLaravel" in opt:
        config_require(kind == "laravel" and type(opt["installLaravel"]) is bool, "SITE")
    if "processManager" in opt:
        config_require(kind in ("laravel", "node") and opt["processManager"] in ("systemd", "supervisor"), "SERVICE")
    for field in ("queue", "scheduler"):
        if field in opt:
            config_require(type(opt[field]) is bool, "SERVICE")
    names = [domain, *opt.get("aliases", [])]
    validate_domains(names)
    www = opt.get("canonical", "none")
    bare = domain.removeprefix("www.")
    config_require(www in ("none", "www", "bare") and (www == "none" or
                   {bare, "www." + bare}.issubset(names)), "ALIASES")
    for field, default, limit in [("uploadMB", 64, 4096), ("timeout", 60, 3600)]:
        n = opt.get(field, default)
        config_require(type(n) is int and 1 <= n <= limit, "LIMITS")
    allowed = opt.get("allow", [])
    config_require(isinstance(allowed, list) and len(allowed) <= 100, "IP")
    for value in allowed:
        try:
            config_require(isinstance(value, str) and re.fullmatch(r"[a-fA-F0-9.:/]+", value), "IP")
            ipaddress.ip_network(value, strict=True)
        except ValueError:
            config_require(False, "IP")
    if opt.get("basicUser"):
        config_require(re.fullmatch(r"[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,62}", opt["basicUser"]), "AUTH")
    if kind in ("proxy", "redirect"):
        url = destination(opt["destination"])
        if kind == "redirect":
            config_require(urllib.parse.urlsplit(url).hostname not in names, "UPSTREAM")
    if kind in ("docker", "node"):
        port = opt["port"]
        config_require(type(port) is int and 1 <= port <= 65535 and port not in (80, 443), "UPSTREAM")
        if kind == "docker":
            config_require(local_containers().get(port) == {opt.get("container")}, "UPSTREAM")
        else:
            config_require(port >= 1024 and re.fullmatch(r"(?:[a-zA-Z0-9_][a-zA-Z0-9_.-]*/)*[a-zA-Z0-9_][a-zA-Z0-9_.-]*\.[cm]?js",
                                                       opt["entry"]), "NODE")
    if opt.get("systemUser"):
        config_require(kind not in REMOTE_KINDS and re.fullmatch(r"[a-z_][a-z0-9_-]{0,30}", opt["systemUser"])
                       and opt["systemUser"] not in ("root", "nobody", "www-data"), "SITE_USER")
    config_require(not opt.get("certificate") or req["tls"], "CERT_MATCH")
    if opt.get("certificate"):
        check_certificate(opt["certificate"], names)
    if kind in PHP_KINDS or keys.intersection({"php_endpoint", "php_version"}):
        config_require(bool(opt.get("poolVersion")) != bool(req.get("target")), "POOL")
        config_require(not opt.get("systemUser") or opt.get("poolVersion"), "POOL")
    else:
        config_require(not req.get("target") and not opt.get("poolVersion"), "POOL")
    if kind == "wordpress":
        config_require(req.get("database") == "mysql"
                       and re.fullmatch(r"[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,59}", opt["wpAdmin"])
                       and re.fullmatch(r"[a-zA-Z0-9_+.][a-zA-Z0-9_+.-]*@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,63}", opt["wpEmail"]), "WP")
    return kind, names


def render_site(plan, challenge_only=False):
    opt, names, kind = plan.opt, plan.names, plan.kind
    if kind == "customTemplate" and not challenge_only:
        return render_custom_template(plan)
    domain, tls = names[0], plan.tls
    name = "    server_name " + " ".join(names) + ";"
    ipv6 = Path("/proc/net/if_inet6").exists()

    def listen(port, flags=""):
        return [f"    listen {addr}{port}{flags};" for addr in (["", "[::]:"] if ipv6 else [""])]

    acme = []
    if plan.issue:
        acme = ["    location ^~ /.well-known/acme-challenge/ {", "        auth_basic off;", "        allow all;",
                f"        root {plan.challenge};", "        try_files $uri =404;", "    }"]
    if challenge_only:
        return "\n".join(["server {", *listen(80), name, *acme, "    location / { return 404; }", "}", ""])
    canonical = opt.get("canonical", "none")
    bare = domain.removeprefix("www.")
    preferred = "www." + bare if canonical == "www" else bare if canonical == "bare" else "$host"
    redirect_http = tls and opt.get("forceHTTPS", True)
    lines = []
    if redirect_http:
        lines += ["server {", *listen(80), name, *acme,
                  "    location / { return 301 https://" + preferred + "$request_uri; }", "}", ""]
    lines.append("server {")
    if not redirect_http:
        lines += listen(80)
    if tls:
        cert = CERTS / (opt.get("certificate") or domain)
        flags = nginx_features() if opt.get("http2") or opt.get("http3") else {}
        config_require(all(not opt.get(k) or flags[k] for k in ("http2", "http3")), "PROTOCOL")
        legacy = opt.get("http2") and not flags["modern"]
        lines += listen(443, " ssl http2" if legacy else " ssl")
        if opt.get("http2") and not legacy:
            lines.append("    http2 on;")
        if opt.get("http3"):
            lines += listen(443, " quic") + ["    http3 on;", "    add_header Alt-Svc 'h3=\":443\"; ma=86400' always;"]
        lines += [f"    ssl_certificate {cert}/fullchain.pem;", f"    ssl_certificate_key {cert}/privkey.pem;"]
    lines += [name, f"    access_log {LOGS}/{domain}.access.log combined;", f"    error_log {LOGS}/{domain}.error.log;"]
    if not redirect_http:
        lines += acme
    if canonical != "none":
        other = bare if canonical == "www" else "www." + bare
        lines.append("    if ($host = " + other + ") { return 301 $scheme://" + preferred + "$request_uri; }")
    timeout = opt.get("timeout", 60)
    lines += [f"    client_max_body_size {opt.get('uploadMB', 64)}m;", f"    client_body_timeout {timeout}s;",
              f"    send_timeout {timeout}s;"]
    if opt.get("basicUser"):
        lines += ['    auth_basic "Restricted";', f"    auth_basic_user_file {AUTH_DIR}/{domain};"]
    if opt.get("allow"):
        lines += [f"    allow {item};" for item in opt["allow"]] + ["    deny all;"]
    if kind == "redirect":
        dest = opt["destination"].rstrip("/")
        # Defer the redirect until after the access phase, including Basic Auth.
        lines += ["    location / { try_files '' @destination; }",
                  "    location @destination { return 301 " + dest + "$request_uri; }"]
    elif kind in ("proxy", "docker", "node"):
        dest = opt["destination"] if kind == "proxy" else f"http://127.0.0.1:{opt['port']}"
        lines += ["    location / {", f"        proxy_pass {dest};", "        proxy_http_version 1.1;",
                  "        proxy_set_header Host $host;", "        proxy_set_header X-Real-IP $remote_addr;",
                  "        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;",
                  "        proxy_set_header X-Forwarded-Proto $scheme;", f"        proxy_connect_timeout {timeout}s;",
                  f"        proxy_send_timeout {timeout}s;", f"        proxy_read_timeout {timeout}s;"]
        if dest.startswith("https:"):
            lines += ["        proxy_ssl_server_name on;", "        proxy_ssl_verify on;",
                      "        proxy_ssl_trusted_certificate /etc/ssl/certs/ca-certificates.crt;"]
        if opt.get("basicUser"):
            lines.append('        proxy_set_header Authorization "";')
        lines.append("    }")
    else:
        lines += [f"    root {plan.public};", "    location ~ /\\. { deny all; }"]
        if not plan.endpoint:
            lines += ["    index index.html;", "    location / { try_files $uri $uri/ =404; }"]
        else:
            front = kind in ("laravel", "symfony")
            lines += ["    index index.php index.html;", "    location / { try_files $uri $uri/ /index.php?$query_string; }"]
            if kind == "wordpress":
                lines += ["    location = /wp-config.php { deny all; }", r"    location ~* /uploads/.*\.php$ { deny all; }"]
            lines += ["    location = /index.php {" if front else r"    location ~ \.php$ {",
                      "        try_files $uri =404;", "        include fastcgi.conf;",
                      f"        fastcgi_read_timeout {timeout}s;", f"        fastcgi_send_timeout {timeout}s;",
                      f"        fastcgi_pass {plan.endpoint};", "    }"]
        lines.append(r"    location ~* \.php(?:/|$) { return 404; }")
    return "\n".join(lines + ["}", ""])
