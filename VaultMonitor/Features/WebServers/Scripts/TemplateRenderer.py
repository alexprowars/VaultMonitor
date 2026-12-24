"""Literal Nginx template expansion. No expressions, recursive expansion or file lookups."""
TEMPLATE_KEYS = {"domain", "server_names", "root", "php_endpoint", "php_version",
                 "ssl_certificate", "ssl_certificate_key", "ssl_trusted_certificate", "acme_root", "auth_file"}
TEMPLATE_NAME = re.compile(r"[a-zA-Z_][a-zA-Z0-9_]{0,62}")
# An unmatched opener is an error, even if a valid placeholder starts inside it.
TEMPLATE_SLOT = re.compile(r"\{\{([a-zA-Z_][a-zA-Z0-9_]{0,62})\}\}|\{\{")
TEMPLATE_LIMIT = 256 * 1024


def template_require(ok):
    config_require(ok, "TEMPLATE")


def template_token(value):
    return (isinstance(value, str) and 1 <= len(value) <= 2048 and
            re.fullmatch(r"[a-zA-Z0-9_.,:/@+%~=\[\]-]+", value) and ".." not in value.split("/"))


def template_value(field, value):
    kind = field.get("type")
    template_require(kind in ("string", "integer", "port", "ip", "domain", "url", "path", "list")
                     and type(field.get("required", True)) is bool)
    if kind == "list":
        choices = field.get("choices")
        template_require(isinstance(choices, list) and choices and all(map(template_token, choices))
                         and len(set(choices)) == len(choices))
    if kind == "integer":
        low, high = field.get("min", -2**63), field.get("max", 2**63 - 1)
        template_require(type(low) is int and type(high) is int and low <= high)
    if value == "" and field.get("required") is False:
        return
    template_require(template_token(value))
    if kind == "integer":
        template_require(re.fullmatch(r"-?[0-9]+", value) and low <= int(value) <= high)
    elif kind == "port":
        template_require(re.fullmatch(r"[0-9]+", value) and 1 <= int(value) <= 65535)
    elif kind == "ip":
        try:
            template_require("%" not in value and ipaddress.ip_address(value))
        except ValueError:
            template_require(False)
    elif kind == "domain":
        template_require(len(value) <= 253 and HOST.fullmatch(value))
    elif kind == "url":
        destination(value)
    elif kind == "path":
        template_require(value.startswith("/") and "." not in value.split("/"))
    elif kind == "list":
        template_require(value in choices)


def template_keys(req):
    opt = req["options"]
    template = opt.get("template")
    template_require(isinstance(template, dict))
    source, meta, values = (template.get(key) for key in ("source", "metadata", "values"))
    template_require(isinstance(source, str) and source.strip() and "\0" not in source
                     and len(source.encode()) <= TEMPLATE_LIMIT and isinstance(meta, dict)
                     and meta.get("schemaVersion") == 1 and isinstance(values, dict))
    fields = meta.get("parameters")
    template_require(isinstance(fields, list) and len(fields) <= 100 and len(fields) == len(values))
    keys = set(TEMPLATE_SLOT.findall(source))
    template_require("" not in keys)
    # Every custom key must be declared once, used, and have one submitted value.
    template_require(keys - TEMPLATE_KEYS == set(values))
    declared = set()
    for field in fields:
        template_require(isinstance(field, dict))
        key = field.get("key")
        template_require(isinstance(key, str) and TEMPLATE_NAME.fullmatch(key) and key in values and key not in declared)
        declared.add(key)
        template_value(field, values[key])
    template_require(("root" in keys) == bool(req.get("root")) and (not opt.get("systemUser") or "root" in keys))
    template_require(("auth_file" in keys) == bool(opt.get("basicUser")))
    template_require(("ssl_certificate" in keys) == ("ssl_certificate_key" in keys) == req["tls"])
    template_require("ssl_trusted_certificate" not in keys or req["tls"])
    template_require(not req["tls"] or opt.get("certificate") or "acme_root" in keys)
    template_require(not opt.get("aliases") or "server_names" in keys)
    return keys


def render_custom_template(plan):
    spec = plan.opt["template"]
    cert = CERTS / (plan.opt.get("certificate") or plan.domain)
    values = dict(spec["values"], domain=plan.domain, server_names=" ".join(plan.names),
                  root=plan.root, php_endpoint=plan.endpoint, php_version=plan.version,
                  ssl_certificate=cert / "fullchain.pem", ssl_certificate_key=cert / "privkey.pem",
                  ssl_trusted_certificate=cert / "chain.pem",
                  acme_root=plan.challenge, auth_file=AUTH_DIR / plan.domain)
    remaining = CONFIG_LIMIT - len(spec["source"].encode())

    def substitute(match):
        nonlocal remaining
        value = values[match[1]]
        template_require(value is not None)
        text = str(value)
        remaining -= len(text.encode()) - len(match[0])
        template_require(remaining >= 0)
        return text

    text = TEMPLATE_SLOT.sub(substitute, spec["source"])
    # The wizard checks collisions and certificate coverage and binds databases
    # to this exact set of domains. Do not silently publish a different identity.
    config_require(set(site_layout(text)["domains"]) == set(plan.names), "TEMPLATE_NAMES")
    return text
