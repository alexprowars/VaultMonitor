import errno


def export_folder(conn, source):
    _, root = get_pool(conn, source)
    location = folder(source["directory"])
    require(root == location or root in location.parents, "VM_IMPORT_PATH")
    for item in location.relative_to(root).parts:
        component(item)
    return location


def import_list(conn, source):
    result = []
    for path in export_folder(conn, source).iterdir():
        try:
            component(path.name)
            entry = path.lstat()
            directory = stat.S_ISDIR(entry.st_mode)
            if directory or (stat.S_ISREG(entry.st_mode) and path.name.lower().endswith(IMPORT_EXTENSIONS)):
                result.append(dict(name=path.name, directory=directory, bytes=entry.st_size,
                                   stamp="" if directory else file_token(path)))
        except (ValueError, OSError):
            continue
    return sorted(result, key=lambda row: (not row["directory"], row["name"].casefold()))


class ImportSource:
    def __init__(self, conn, source):
        self.conn = conn
        self.source = source
        self.folder = export_folder(conn, source)
        self.tokens = {}
        self.members = {}
        self.checksums = {}
        filename = component(source["file"])
        self.path = self.track(filename)
        require(self.tokens[self.path] == source["stamp"], "VM_KVM_CHANGED")
        self.vma = filename.lower().endswith((".vma", ".vma.zst", ".vma.gz", ".vma.lzo"))
        label = self.path.stem
        require(filename.lower().endswith(IMPORT_EXTENSIONS), "VM_IMPORT_CONFIG")
        kind = self.path.suffix[1:].upper()
        if self.vma:
            with vma_stream(self.path) as stream:
                _, config, devices = vma_header(stream)
            active = {d for d in devices if not d.startswith(("drive-efidisk", "drive-tpmstate"))}
            settings, names = pve_config(config, label, active)
            disks = [dict(file=f, size=devices[f][1], format="raw") for f in names]
            kind = "Proxmox · VMA"
        else:
            if kind == "OVA":
                filename, self.members = ova_files(self.path)
                self.manifest()
            if kind in ("OVA", "OVF"):
                settings, names = ovf_config(self.config(filename), label)
                kind = "VMware / VirtualBox · " + kind
            elif kind == "VMX":
                settings, names = vmx_config(self.config(filename), label)
                kind = "VMware · VMX"
            elif kind == "VBOX":
                settings, names = vbox_config(self.config(filename), label)
                kind = "VirtualBox"
            elif kind == "CONF":
                settings, names = pve_config(self.config(filename), label, None)
                kind = "Proxmox"
                for index, key in enumerate(names):
                    if not key.lower().endswith(IMPORT_IMAGES):
                        choices = [key + ext for ext in (".qcow2", ".raw", ".img")
                                   if (self.folder / (key + ext)).is_file()]
                        require(len(choices) == 1, "VM_IMPORT_MISSING")
                        names[index] = choices[0]
            else:
                settings, names = hardware(label, 2, 2048), [filename]
            require(1 <= len(names) <= 16, "VM_IMPORT_DISK")
            disks = [self.disk(key) for key in names]
        require(1 <= len(disks) <= 16 and len({d["file"] for d in disks}) == len(disks)
                and all(0 < d["size"] <= IMPORT_MAX for d in disks), "VM_IMPORT_DISK")
        self.verify()
        stats = {str(k): v for k, v in self.tokens.items()}
        self.info = dict(kind=kind, disks=disks, **settings, stamp=digest(source, stats, settings, disks))

    def track(self, key):
        path = self.folder / component(key)
        if path not in self.tokens:
            require(path.exists(), "VM_IMPORT_MISSING")
            self.tokens[path] = file_token(path)
            require(not in_use(self.conn, path), "VM_KVM_ATTACHED")
        return path

    def verify(self):
        require(export_folder(self.conn, self.source) == self.folder, "VM_KVM_CHANGED")
        for path, stamp in self.tokens.items():
            require(stamp == file_token(path) and not in_use(self.conn, path), "VM_KVM_CHANGED")

    def extent(self, filename):
        if self.members:
            require(filename in self.members, "VM_IMPORT_MISSING")
            return self.path, *self.members[filename]
        path = self.track(filename)
        return path, 0, path.stat().st_size

    def config(self, filename):
        path, offset, length = self.extent(filename)
        require(0 < length <= IMPORT_LIMIT, "VM_IMPORT_CONFIG")
        with path.open("rb") as file:
            data = os.pread(file.fileno(), length, offset)
        require(len(data) == length, "VM_IMPORT_CONFIG")
        for algorithm, expected in self.checksums.get(filename, []):
            require(hashlib.new(algorithm, data).hexdigest() == expected, "VM_IMPORT_CHECKSUM")
        return data

    def manifest(self):
        entries = [m for m in self.members if m.lower().endswith(".mf")]
        require(len(entries) <= 1, "VM_IMPORT_ARCHIVE")
        if entries:
            for line in self.config(entries[0]).decode("utf-8-sig").splitlines():
                if not line.strip():
                    continue
                match = re.fullmatch(r"\s*(SHA1|SHA256|SHA512)\s*\((.+)\)\s*=\s*([0-9a-f]+)\s*", line, re.I)
                require(match, "VM_IMPORT_CHECKSUM")
                key = component(unquote(match[2]).removeprefix("./"))
                self.checksums.setdefault(key, []).append((match[1].lower(), match[3].lower()))

    def disk(self, key):
        path, base, size = self.extent(key)
        with path.open("rb") as handle:
            fmt, capacity, flat = import_disk_header(key, size, lambda i, n: os.pread(handle.fileno(), n, base+i))
        if flat:
            require(flat != key and not self.members and self.extent(flat)[2] == capacity, "VM_IMPORT_DISK")
            key = flat
        return dict(file=key, size=capacity, format=fmt)

    def materialize(self, disk, work, index, progress):
        temp = work / f"source-{index}"
        if self.vma:
            return temp
        key = disk["file"]
        path, offset, length = self.extent(key)
        if not self.members:
            return path
        import_space(work, length)
        hashes = [(hashlib.new(algorithm), value) for algorithm, value in self.checksums.get(key, [])]
        copied = 0
        with path.open("rb") as file, temp.open("xb") as target:
            file.seek(offset)
            while copied < length:
                progress.send("unpacking", copied * 100 // length)
                if copied % (64 * 1024**2) == 0:
                    import_space(work, length - copied)
                data = file.read(min(1024**2, length - copied))
                require(data, "VM_IMPORT_ARCHIVE")
                for check, _ in hashes:
                    check.update(data)
                target.write(data)
                copied += len(data)
        require(all(check.hexdigest() == value for check, value in hashes), "VM_IMPORT_CHECKSUM")
        return temp


class ImportProgress(DiskProgress):
    index = 0

    def send(self, stage, percent=0):
        if not self.streaming:
            return
        if self.cancelled or select.select([sys.stdin.buffer], [], [], 0)[0]:
            raise ValueError("VM_DISK_CANCELLED")
        if (stage, percent, self.index) != self.last:
            print(json.dumps(dict(stage=stage, percent=percent, index=self.index)), flush=True)
            self.last = (stage, percent, self.index)


def import_guest(conn, r, progress):
    progress.send("checking")
    export = ImportSource(conn, r["source"])
    require(export.info["stamp"] == r["stamp"], "VM_KVM_CHANGED")
    pool, root = get_pool(conn, r["target"])
    disks = export.info["disks"]
    label = name(r["name"])
    boot = number(r["boot"], 0, len(disks) - 1)
    bus = r["bus"]
    require(bus in ("virtio", "sata") and (bus == "virtio" or len(disks) <= 5))
    require(type(r["windows"]) is bool and type(r["efi"]) is bool)
    settings = dict(op="import", name=label, cpu=r["cpu"], memory=r["memory"], windows=r["windows"],
                    efi=r["efi"], graphics="vnc")
    order = [boot] + [n for n in range(len(disks)) if n != boot]
    outputs = [root / (label + (f"-{i}" if i else "") + ".qcow2") for i in range(len(disks))]
    prefix = "vd" if bus == "virtio" else "sd"
    drives = [(path, prefix + chr(97+i), bus) for i, path in enumerate(outputs)]

    def preflight():
        require(get_pool(conn, r["target"])[1] == root, "VM_KVM_CHANGED")
        require(not any(d.name() == label for d in conn.listAllDomains(0)), "VM_KVM_EXISTS")
        for path in outputs:
            require(not path.exists() and not path.is_symlink() and not in_use(conn, path), "VM_KVM_EXISTS")
        return domain_xml(settings, drives, selected_network(conn, r))

    preflight()
    import_space(root)
    with tempfile.TemporaryDirectory(dir=root, prefix=".vaultmonitor-import-") as directory:
        work = Path(directory)
        if export.vma:
            unpack_vma(export.path, disks, work, progress)
        for i, n in enumerate(order):
            progress.index = i + 1
            disk = disks[n]
            fmt = disk["format"]
            original = export.materialize(disk, work, n, progress)
            temp = work / outputs[i].name
            progress.send("checking")
            try:
                require(inspect_image(original, fmt) == disk["size"], "VM_IMPORT_DISK")
            except ValueError as error:
                raise ValueError("VM_IMPORT_DISK") from error
            progress.run("writing", "convert", "-p", "-f", fmt, "-O", "qcow2", "-S", "4096",
                         str(original), str(temp), directory=work)
            require(inspect_image(temp, "qcow2") == disk["size"], "VM_DISK_VERIFY")
            progress.run("validating", "check", "-q", "-f", "qcow2", str(temp))
            progress.run("comparing", "compare", "-p", "-f", fmt, "-F", "qcow2", str(original), str(temp))
            with temp.open("rb") as handle:
                os.fsync(handle.fileno())
            if original.parent == work:
                original.unlink()
        export.verify()
        definition = preflight()
        progress.send("publishing")
        published = []
        try:
            for path in outputs:
                os.link(work / path.name, path)
                published.append(path)
            pool.refresh(0)
            domain = conn.defineXML(definition)
        except Exception:
            for path in published:
                if path.exists() and path.samefile(work / path.name):
                    path.unlink()
            with contextlib.suppress(lv.libvirtError):
                pool.refresh(0)
            raise
        return dict(stage="complete", name=label, id=domain.UUIDString(), paths=[str(path) for path in outputs])


def import_main():
    os.umask(0o077)
    lv.registerErrorHandler(lambda *_: None, None)
    request = json.loads(sys.stdin.buffer.readline(65536))
    operation = request["op"]
    conn, writable = connected(operation == "import")
    try:
        if operation == "list":
            result = import_list(conn, request["source"])
        elif operation == "inspect":
            result = ImportSource(conn, request["source"]).info
        else:
            require(operation == "import" and writable, "VM_KVM_PERMISSION")
            progress = ImportProgress()
            for sig in (signal.SIGHUP, signal.SIGINT, signal.SIGTERM):
                signal.signal(sig, progress.interrupt)
            with contextlib.ExitStack() as stack:
                if os.geteuid() == 0:
                    lock = stack.enter_context(open("/run/vaultmonitor-kvm.lock", "a"))
                    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                result = import_guest(conn, request, progress)
        print(json.dumps(result, allow_nan=False))
    finally:
        conn.close()


if __name__ == "__main__":
    try:
        import_main()
    except PermissionError:
        sys.exit("VM_KVM_PERMISSION")
    except FileExistsError:
        sys.exit("VM_KVM_EXISTS")
    except FileNotFoundError:
        sys.exit("VM_IMPORT_MISSING")
    except BlockingIOError:
        sys.exit("VM_KVM_BUSY")
    except (tarfile.TarError, gzip.BadGzipFile, EOFError, zlib.error):
        sys.exit("VM_IMPORT_ARCHIVE")
    except lv.libvirtError:
        sys.exit("VM_IMPORT_DEFINE")
    except OSError as error:
        sys.exit("VM_DISK_SPACE" if error.errno in (errno.ENOSPC, errno.EDQUOT) else "VM_IMPORT_DISK")
    except (ValueError, KeyError, TypeError, ET.ParseError, struct.error, subprocess.SubprocessError) as error:
        sys.exit(str(error) if re.fullmatch(r"VM_(?:KVM|DISK|IMPORT)_[A-Z_]+", str(error)) else "VM_IMPORT_CONFIG")
