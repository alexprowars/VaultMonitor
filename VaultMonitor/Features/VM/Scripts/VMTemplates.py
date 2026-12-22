"""Per-pool VM presets and independent offline disk templates."""

TEMPLATE_DIR = ".vaultmonitor-templates"


def template_directory(path, create=False):
    folder(path, create, 0o700)
    st = path.stat()
    require(st.st_uid == os.geteuid() and st.st_mode & 0o077 == 0
            and st.st_dev == path.parent.stat().st_dev, "VM_KVM_PATH")
    return path


def template_name(label):
    require(isinstance(label, str) and label.isprintable() and 1 <= len(label) <= 80 and
            label == label.strip() and "/" not in label and "\\" not in label, "VM_TEMPLATE_NAME")
    return label


def template_settings(r):
    # Explicit allowlist. Neither the VM XML nor SSH keys, boot flags, MACs or
    # guest identities belong in a reusable configuration.
    mode = r["mode"]
    require(mode in ("iso", "import", "cloud", "template"))
    require(r["graphics"] in ("vnc", "spice"))
    require(all(type(r[k]) is bool for k in ("windows", "efi", "vncClipboard")))
    require(type(r.get("virtioVideo", False)) is bool)
    require(not r["vncClipboard"] or r["graphics"] == "vnc")
    user = r["user"] if mode == "cloud" else ""
    install = r.get("installGuestAgent", False)
    require(type(install) is bool and (not install or mode == "cloud"))
    if mode == "cloud":
        require(not r["windows"] and re.fullmatch(r"[a-z_][a-z0-9_-]{0,30}", user), "VM_KVM_KEY")
    network = identifier(r["network"]) if r["network"] else ""
    image = r["image"] if mode != "template" else ""
    if image:
        require(Path(image).is_absolute() and Path(image).suffix.lower() in MEDIA
                and (Path(image).suffix.lower() == ".iso") == (mode == "iso"))
        require(re.fullmatch(r"[0-9a-f]{64}", r["imageStamp"]))
    return dict(name=template_name(r["name"]), mode=mode, windows=r["windows"], efi=r["efi"] or r["windows"],
                cpu=number(r["cpu"], 1, 256), memory=number(r["memory"], 256, 4194304),
                size=number(r["size"], 1, 65536) if mode == "iso" else 0,
                graphics=r["graphics"], vncClipboard=r["vncClipboard"], network=network, user=user,
                tuning=clean_tuning(r["tuning"]), installGuestAgent=install, virtioVideo=r.get("virtioVideo", False),
                image=image, sourcePool=identifier(r["sourcePool"]) if image else "",
                imageStamp=r["imageStamp"] if image else "")


def check_template_drives(drives):
    require(isinstance(drives, list) and len(drives) <= 26)
    targets = set()
    for disk in drives:
        target = disk["target"]
        require(disk["bus"] in ("virtio", "sata", "scsi") and isinstance(target, str) and
                re.fullmatch(r"(vd|sd)[a-z]", target) and target not in targets, "VM_KVM_DISK")
        targets.add(target)
    # domain_xml also needs a free SATA address for the removable drive.
    require(any("sd" + x not in targets for x in "abcdef"), "VM_KVM_COMPLEX")


def read_template(row, uid):
    require(row["usable"] and re.fullmatch(r"[a-f0-9]{32}", uid), "VM_KVM_CHANGED")
    base = template_directory(Path(row["path"]) / TEMPLATE_DIR)
    path = template_directory(base / uid)
    data = path / "manifest.json"
    token = file_token(data)
    require(data.stat().st_size <= 2 * 1024 * 1024)
    info = json.loads(data.read_bytes())
    spec = template_settings(info)
    drives = info["drives"]
    check_template_drives(drives)
    require(bool(drives) == (spec["mode"] == "template"))
    files = [path / (str(i) + ".qcow2") for i in range(len(drives))]
    stamp = digest(row["stamp"], uid, token, *[file_token(p) for p in files])
    spec.update(id=uid, pool=row["id"], stamp=stamp, date=number(info["date"], 0, 2**53),
                driveCount=len(files), targets=[d["target"] for d in drives],
                bytes=sum(p.stat().st_blocks * 512 for p in files))
    return spec, path, files, drives


def list_templates(pools):
    result = []
    for row in pools:
        if not row["usable"]:
            continue
        try:
            root = template_directory(Path(row["path"]) / TEMPLATE_DIR)
            for path in root.iterdir():
                if not re.fullmatch(r"[a-f0-9]{32}", path.name):
                    continue
                try:
                    result.append(read_template(row, path.name)[0])
                except (KeyError, OSError, TypeError, ValueError, AttributeError):
                    continue
        except (ValueError, OSError):
            continue
    return sorted(result, key=lambda x: x["name"].casefold())


def selected_template(conn, r):
    ref = r["template"]
    row = pool_row(conn.storagePoolLookupByUUIDString(identifier(ref["pool"])))
    try:
        result = read_template(row, ref["id"])
    except (OSError, KeyError, TypeError, AttributeError):
        raise ValueError("VM_KVM_CHANGED")
    require(result[0]["stamp"] == ref["stamp"], "VM_KVM_CHANGED")
    return result


def template_source(conn, r):
    spec, _, files, drives = selected_template(conn, r)
    require(spec["mode"] == "template" and r["mode"] == "template" and
            all(r[key] == spec[key] for key in ("windows", "efi")), "VM_KVM_CHANGED")
    sources = []
    for path, drive in zip(files, drives):
        require(not in_use(conn, path), "VM_KVM_ATTACHED")
        require(image_format(path) == "qcow2", "VM_KVM_DISK")
        sources.append((path, "qcow2", drive["target"], drive["bus"]))
    return sources


def capture_settings(conn, r):
    _, tree = current(conn, r, offline=True)
    spec = disk_spec(tree)
    tuning, _ = resource_state(tree)
    tuning["nics"] = []
    spec["tuning"] = tuning
    graphics = tree.find("devices/graphics")
    spec.update(name=r["name"], mode="template", network="", vncClipboard=False,
                graphics="spice" if graphics is not None and graphics.get("type") == "spice" else "vnc")
    return template_settings(spec), check_disks(tree)


def save_template(conn, r):
    pool, parent = get_pool(conn, r)
    row = pool_row(pool)
    base = template_directory(parent / TEMPLATE_DIR, r["op"] in ("newTemplate", "captureTemplate"))
    lock = os.open(base, os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        template_change(conn, r, row, base)
    finally:
        os.close(lock)


def template_change(conn, r, row, base):
    op = r["op"]
    drives, sources = [], []
    editing = op == "editTemplate"
    if editing or op == "deleteTemplate":
        original, dest, files, drives = selected_template(conn, r)
        require(original["pool"] == row["id"] and dest.parent == base, "VM_KVM_CHANGED")
        if op == "deleteTemplate":
            require(set(dest.iterdir()) == set(files + [dest / "manifest.json"]), "VM_KVM_CHANGED")
            require(not any(in_use(conn, p) for p in files), "VM_KVM_ATTACHED")
            for path in files + [dest / "manifest.json"]:
                path.unlink()
            dest.rmdir()
            return
        if drives:
            require(all(r[k] == original[k] for k in ("mode", "windows", "efi")), "VM_KVM_CHANGED")

    if op == "captureTemplate":
        spec, sources = capture_settings(conn, r)
        drives = [dict(target=t, bus=b) for _, _, t, b in sources]
        check_template_drives(drives)
    else:
        prepare_tuning(conn, r, len(drives) or 1)
        spec = template_settings(r)
        require(bool(drives) == (spec["mode"] == "template"))
        if spec["image"]:
            path = selected_file(conn, r)
            if spec["mode"] != "iso":
                require(not in_use(conn, path), "VM_KVM_ATTACHED")
                image_format(path)
        if spec["vncClipboard"]:
            require(supports_clipboard(conn), "VM_KVM_COMPLEX")
        selected_network(conn, r)
    require(not any(t["name"].casefold() == spec["name"].casefold() and
                    (not editing or t["id"] != original["id"]) for t in list_templates([row])), "VM_TEMPLATE_EXISTS")
    spec.update(date=int(time.time()), drives=drives)
    if sources:
        needed = sum(p.stat().st_blocks * 512 for p, *_ in sources)
        require(shutil.disk_usage(base).free > needed, "VM_TEMPLATE_SPACE")
        before = [file_token(p) for p, *_ in sources]

    # Only a complete, validated template gets a visible ID. The temporary
    # directory is on the same filesystem and cleaned up on any failed copy.
    with tempfile.TemporaryDirectory(prefix=".staging-", dir=base) as tmp:
        stage = Path(tmp)
        for i, (src, fmt, _, _) in enumerate(sources):
            disk = stage / (str(i) + ".qcow2")
            copy_disk(src, fmt, disk)
            run("qemu-img", "check", "-f", "qcow2", str(disk), timeout=3600)
        if sources:
            _, current_drives = capture_settings(conn, r)
            require(sources == current_drives and before == [file_token(p) for p, *_ in sources], "VM_KVM_CHANGED")
        manifest_path = stage / "manifest.json"
        manifest_path.write_text(json.dumps(spec, ensure_ascii=False), encoding="utf-8")
        get_pool(conn, r)
        if editing:
            selected_template(conn, r)
            manifest_path.replace(dest / "manifest.json")
        else:
            stage.rename(base / uuid.uuid4().hex)
