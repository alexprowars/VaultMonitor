# VaultMonitor archive worker. Reads one JSON request from stdin.
import json, os, shutil, stat, sys, tarfile, tempfile, zipfile
from pathlib import PurePosixPath

def basename(s):
    if not s or s in ('.', '..') or '/' in s or '\0' in s:
        raise ValueError('Invalid name')
    return s

def members(path):
    kind = os.lstat(path).st_mode
    if not (stat.S_ISDIR(kind) or stat.S_ISREG(kind)):
        raise ValueError('Links and special files are not supported: ' + path)
    yield path
    if stat.S_ISDIR(kind):
        for entry in os.listdir(path):
            yield from members(os.path.join(path, entry))

def extract(stream, root, zipped):
    entries = stream.infolist() if zipped else stream
    for n, item in enumerate(entries):
        name = item.filename if zipped else item.name
        path = PurePosixPath(name)
        if path.is_absolute() or '..' in path.parts or n >= 250000:
            raise ValueError('Unsafe archive path or too many entries')
        directory = item.is_dir() if zipped else item.isdir()
        if zipped:
            typ = stat.S_IFMT(item.external_attr >> 16)
            if typ not in (0, stat.S_IFREG, stat.S_IFDIR):
                raise ValueError('Invalid ZIP entry')
        elif not (directory or item.isreg()):
            raise ValueError('Invalid TAR entry')
        dst = os.path.join(root, *path.parts)
        if directory:
            os.makedirs(dst, exist_ok=True)
            continue
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        with (stream.open(item) if zipped else stream.extractfile(item)) as source, open(dst, 'xb') as out:
            shutil.copyfileobj(source, out, length=262144)
        if not zipped and item.mode & 0o100:
            os.chmod(dst, 0o700)

def main(data):
    os.umask(0o077)
    os.chdir(data['folder'])
    names = [basename(n) for n in data['names']]
    output = basename(data['output'])
    if data['mode'] == 'extract':
        if len(names) != 1 or not stat.S_ISREG(os.lstat(names[0]).st_mode):
            raise ValueError('Not a regular archive')
        os.mkdir(output, 0o700)
        try:
            zipped = zipfile.is_zipfile(names[0])
            with (zipfile.ZipFile(names[0]) if zipped else tarfile.open(names[0], 'r:*')) as archive:
                extract(archive, output, zipped)
        except BaseException:
            shutil.rmtree(output)
            raise
        return
    with tempfile.TemporaryDirectory(dir='.') as tmp:
        target = os.path.join(tmp, 'package')
        zipped = data['mode'] == 'zip'
        with (zipfile.ZipFile(target,'x',zipfile.ZIP_DEFLATED) if zipped else tarfile.open(target,'x:gz')) as archive:
            for name in names:
                for path in members(name):
                    if zipped:
                        archive.write(path)
                    else:
                        archive.add(path, recursive=False)
        os.link(target, output)

try:
    main(json.load(sys.stdin))
except Exception as error:
    sys.exit(str(error))
