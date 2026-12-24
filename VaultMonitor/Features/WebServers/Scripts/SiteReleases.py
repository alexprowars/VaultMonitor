"""Recognize an existing current -> releases/<name> deployment. Never run project code."""
RELEASE_NAME = re.compile(r"[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,127}")


def release_inventory(layout, *, allow_base=None):
    if not layout["root"] or "$" in layout["root"] or not layout["domains"]:
        return None
    root = Path(layout["root"])
    current = root.parent if root.name == "public" else root
    base = current.parent
    # Release switching keeps the wizard's path restrictions. An archive can
    # recognize this layout in an existing site's custom document root.
    allowed = allow_base or web_directory
    if current.name != "current" or not allowed(base) or base.resolve() != base or not current.is_symlink():
        return None
    folder = base / "releases"
    if folder.resolve() != folder or not folder.is_dir():
        return None
    link = current.lstat()
    active = current.resolve(strict=True)
    if active.parent != folder or not RELEASE_NAME.fullmatch(active.name):
        return None
    choices = []
    for path in folder.iterdir():
        if not RELEASE_NAME.fullmatch(path.name) or path.is_symlink() or not path.is_dir():
            continue
        served = path / "public" if root != current else path
        if not served.is_symlink() and served.is_dir():
            choices.append(dict(name=path.name, revision=site_stamp(path.stat()) + "/" + site_stamp(served.stat())))
    if not any(item["name"] == active.name for item in choices):
        return None
    return dict(link=str(current), revision=site_stamp(link), active=active.name,
                choices=sorted(choices, key=lambda item: item["name"], reverse=True))


def switch_release(req, path, data, st):
    config_require(site_stamp(st) == req["revision"], "SITE_CHANGED")
    layout = site_layout(data.decode())
    info = release_inventory(layout)
    config_require(info and req["linkRevision"] == info["revision"]
                   and req["release"] in info["choices"] and req["release"]["name"] != info["active"], "SITE_CHANGED")
    current = Path(info["link"])
    destination = "releases/" + req["release"]["name"]
    # Stage in a private directory on the same filesystem. Only replace the link.
    with tempfile.TemporaryDirectory(dir=current.parent, prefix=".vaultmonitor-") as directory:
        staged = Path(directory) / "current"
        staged.symlink_to(destination)
        fresh = release_inventory(layout)
        config_require(fresh and fresh["revision"] == info["revision"] and req["release"] in fresh["choices"]
                       and site_stamp(path.lstat()) == req["revision"], "SITE_CHANGED")
        os.replace(staged, current)
