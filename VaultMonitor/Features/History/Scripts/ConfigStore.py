"""Private, per-SSH-account configuration versions. Shared by the configuration workers."""
import contextlib
import json
import os
from pathlib import Path
import re
import stat
import tempfile
import time
import uuid

VERSION_HOME = Path.home() / ".local/share/vaultmonitor/versions"
CONFIG_LIMIT = 2 * 1024 * 1024


def config_require(ok, reason="INVALID"):
    if not ok:
        raise SystemExit("VM_CONFIG_" + reason)


def private_versions(create=False):
    if create:
        VERSION_HOME.mkdir(parents=True, mode=0o700, exist_ok=True)
    if not os.path.lexists(VERSION_HOME):
        return None
    st = VERSION_HOME.lstat()
    config_require(stat.S_ISDIR(st.st_mode) and st.st_uid == os.geteuid()
                   and not st.st_mode & 0o077 and VERSION_HOME.resolve() == VERSION_HOME, "PRIVATE")
    return VERSION_HOME


def private_record(file, metadata, data=b""):
    with tempfile.NamedTemporaryFile(dir=file.parent, prefix=".pending-", delete=False) as out:
        draft = Path(out.name)
        try:
            out.write(json.dumps(metadata, separators=(",", ":")).encode() + b"\n" + data)
            out.flush()
            os.fsync(out.fileno())
            os.replace(draft, file)
        finally:
            draft.unlink(missing_ok=True)


def read_record(file, content=False):
    with open(file, "rb", opener=lambda name, flags: os.open(name, flags | os.O_NOFOLLOW | os.O_NONBLOCK)) as src:
        st = os.fstat(src.fileno())
        config_require(stat.S_ISREG(st.st_mode) and st.st_uid == os.geteuid() and not st.st_mode & 0o077, "PRIVATE")
        header = src.readline(256 * 1024)
        config_require(header.endswith(b"\n"))
        metadata = json.loads(header)
        data = src.read(CONFIG_LIMIT + 1) if content else None
        if content:
            config_require(len(data) == metadata["size"] <= CONFIG_LIMIT)
        return metadata, data


@contextlib.contextmanager
def configuration_backup(path, kind, data, st, project=None):
    if data is None or path.name == ".env":
        yield
        return
    config_require(len(data) <= CONFIG_LIMIT and b"\0" not in data)
    key = uuid.uuid4().hex
    metadata = dict(id=key, path=str(path), kind=kind, size=len(data), project=project,
                    time=time.time(), mode=stat.S_IMODE(st.st_mode) & 0o777, uid=st.st_uid, gid=st.st_gid)
    record = private_versions(True) / (key + ".version")
    private_record(record, metadata, data)
    try:
        yield
    except BaseException as error:
        # Keep recovery data if restoring the live file itself failed.
        if isinstance(error, SystemExit) and not str(error).endswith("ROLLBACK"):
            record.unlink(missing_ok=True)
        raise
