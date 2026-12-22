"""Read VMA v1 backups and plain OVA tar files without restoring paths from an archive."""
import gzip
import tarfile


def import_space(directory, needed=0):
    require(shutil.disk_usage(directory).free > needed + 16 * 1024**2, "VM_DISK_SPACE")


@contextlib.contextmanager
def vma_stream(path):
    extension = path.suffix.lower()
    with path.open("rb") as source:
        if extension == ".vma":
            yield source
        elif extension == ".gz":
            with gzip.GzipFile(fileobj=source) as stream:
                yield stream
        else:
            tool = "zstd" if extension == ".zst" else "lzop"
            binary = shutil.which(tool, path="/usr/bin:/bin")
            require(binary, "VM_IMPORT_ZSTD" if tool == "zstd" else "VM_IMPORT_LZO")
            with subprocess.Popen([binary, "-dc"], stdin=source, stdout=subprocess.PIPE,
                                  stderr=subprocess.DEVNULL, env={"LC_ALL": "C"}) as proc:
                try:
                    yield proc.stdout
                    if not proc.stdout.peek(1):
                        require(proc.wait(timeout=10) == 0, "VM_IMPORT_ARCHIVE")
                finally:
                    if proc.poll() is None:
                        proc.kill()


def vma_checksum(block, offset):
    # Proxmox VMA v1 checksums cover the header with its digest field zeroed.
    expected = block[offset:offset+16]
    data = block[:offset] + bytes(16) + block[offset+16:]
    require(hashlib.md5(data, usedforsecurity=False).digest() == expected, "VM_IMPORT_ARCHIVE")


def vma_header(stream):
    head = stream.read(12288)
    require(len(head) == 12288 and head[:8] == b"VMA\0\0\0\0\1", "VM_IMPORT_ARCHIVE")
    start, size, total = struct.unpack_from(">III", head, 48)
    require(start == len(head) and 0 < size <= total-start and total <= 32*1024**2 and total % 512 == 0,
            "VM_IMPORT_ARCHIVE")
    head += stream.read(total-start)
    require(len(head) == total, "VM_IMPORT_ARCHIVE")
    vma_checksum(head, 32)

    def blob(pos):
        require(0 < pos <= size-2, "VM_IMPORT_ARCHIVE")
        # Blob lengths are little-endian, unlike the big-endian header fields.
        n = struct.unpack_from("<H", head, start + pos)[0]
        require(0 < n <= size-pos-2, "VM_IMPORT_ARCHIVE")
        return head[start+pos+2:start+pos+2+n]

    config = None
    devices = {}
    for i in range(256):
        field = struct.unpack_from(">I", head, 2044+4*i)[0]
        if field and blob(field).rstrip(b"\0") == b"qemu-server.conf":
            require(config is None, "VM_IMPORT_ARCHIVE")
            config = blob(struct.unpack_from(">I", head, 3068+4*i)[0])
        key, length = struct.unpack_from(">I4xQ", head, 4096+i*32)
        if key:
            device = blob(key).rstrip(b"\0").decode("ascii")
            require(i > 0 and re.fullmatch(r"drive-(?:scsi|virtio|sata|ide|efidisk|tpmstate)\d+", device)
                    and device not in devices and 0 < length <= IMPORT_MAX, "VM_IMPORT_ARCHIVE")
            devices[device] = i, length
    require(config and devices and sum(x[1] for x in devices.values()) <= IMPORT_MAX, "VM_IMPORT_ARCHIVE")
    return head[8:24], config, devices


def unpack_vma(path, disks, work, progress):
    # Extents may arrive in any order. Keep a bit per 64 KiB cluster to check
    # every stream for duplicates and gaps, including ignored EFI/TPM state.
    with vma_stream(path) as stream, contextlib.ExitStack() as stack:
        archive_id, _, devices = vma_header(stream)
        outputs, sizes, seen = {}, {}, {}
        for dev, (key, size) in devices.items():
            sizes[key] = size
            seen[key] = bytearray((size + 524287) // 524288)
        for i, disk in enumerate(disks):
            key, size = devices[disk["file"]]
            require(size == disk["size"], "VM_KVM_CHANGED")
            handle = stack.enter_context((work / f"source-{i}").open("xb", buffering=0))
            handle.truncate(size)
            outputs[key] = handle
        total = sum((length + 65535) // 65536 for length in sizes.values())
        done = 0
        while True:
            progress.send("unpacking", done * 100 // total)
            head = stream.read(512)
            if not head:
                break
            require(len(head) == 512 and head[:4] == b"VMAE" and head[8:24] == archive_id, "VM_IMPORT_ARCHIVE")
            vma_checksum(head, 24)
            count = int.from_bytes(head[6:8], "big")
            require(count <= 59 * 16, "VM_IMPORT_ARCHIVE")
            if count:
                import_space(work, count * 4096)
            data = stream.read(count * 4096)
            require(len(data) == count * 4096, "VM_IMPORT_ARCHIVE")
            position = 0
            for mask, reserved, key, cluster in struct.iter_unpack(">HBBI", head[40:]):
                if not key:
                    require(not mask and not cluster and not reserved, "VM_IMPORT_ARCHIVE")
                    continue
                offset = cluster * 65536
                require(not reserved and key in sizes and offset < sizes[key], "VM_IMPORT_ARCHIVE")
                byte, bit = divmod(cluster, 8)
                require(not seen[key][byte] & (1 << bit), "VM_IMPORT_ARCHIVE")
                seen[key][byte] |= 1 << bit
                done += 1
                while mask:
                    first = (mask & -mask).bit_length() - 1
                    end = first + 1
                    while mask & (1 << end):
                        end += 1
                    mask &= ~((1 << end) - 1)
                    base = offset + first * 4096
                    n = (end - first) * 4096
                    require(base + n - 4096 < sizes[key] and position + n <= len(data), "VM_IMPORT_ARCHIVE")
                    if key in outputs:
                        nbytes = min(n, sizes[key] - base)
                        require(os.pwrite(outputs[key].fileno(), data[position:position+nbytes], base) == nbytes,
                                "VM_DISK_WRITE")
                    position += n
            require(position == len(data), "VM_IMPORT_ARCHIVE")
        require(done == total, "VM_IMPORT_ARCHIVE")


class ImportTarReader:
    def __init__(self, source):
        self.source = source
        self.tell = source.tell
        self.seek = source.seek

    def read(self, length):
        require(0 <= length <= IMPORT_LIMIT, "VM_IMPORT_ARCHIVE")
        return self.source.read(length)


def ova_files(path):
    members = {}
    with path.open("rb") as file, tarfile.open(fileobj=ImportTarReader(file), mode="r:") as archive:
        size = os.fstat(file.fileno()).st_size
        for member in archive:
            if member.isdir() and member.name == ".":
                continue
            require(member.type in (tarfile.REGTYPE, tarfile.AREGTYPE) and not member.issparse()
                    and len(members) < 512 and 0 <= member.size <= size-member.offset_data, "VM_IMPORT_ARCHIVE")
            filename = component(member.name.removeprefix("./"))
            require(filename not in members, "VM_IMPORT_ARCHIVE")
            members[filename] = (member.offset_data, member.size)
    ovf = [key for key in members if key.lower().endswith(".ovf")]
    require(len(ovf) == 1, "VM_IMPORT_ARCHIVE")
    return ovf[0], members
