"""Exercise actual Samba only in a disposable Debian container. See README."""
import hashlib
import json
import os
from pathlib import Path
import secrets
import subprocess
import sys
import tempfile
import time

if (not Path("/.dockerenv").is_file() or os.getuid() != 0
        or os.environ.get("VM_DISPOSABLE_SAMBA") != "1"):
    sys.exit("This integration test requires an isolated disposable test container.")

work = Path(tempfile.mkdtemp(dir="/srv"))
work.chmod(0o755)
user = "test" + secrets.token_hex(4)
password = secrets.token_urlsafe(24)
media = "Media-" + user
machine = "Time Machine " + user
share = work / "My Files"
share.mkdir(mode=0o755)
auth = work / ".auth"
auth.touch(mode=0o600)
revision = None

def request(action, expect=None, **kw):
    global revision
    p = subprocess.run(["python3", "-I", "/tmp/SambaTool.py"], text=True, capture_output=True,
                       input=json.dumps(dict(action=action,revision=revision,**kw)))
    if expect:
        assert p.returncode and expect in p.stderr, (action, p.stdout, p.stderr)
        return
    if p.returncode != 0:
        raise AssertionError((action, p.stderr))
    if action in ("create","update","remove","machine","protocols","settings"):
        assert Path(p.stdout.strip()).stat().st_mode & 0o777 == 0o600
        time.sleep(0.15)
    elif p.stdout:
        data = json.loads(p.stdout)
        if action == "inventory":
            revision = data["revision"]
        return data

def smb(cmd, name=media, deny=False):
    p = subprocess.run(["smbclient","//127.0.0.1/"+name,"-A",str(auth),"-c",cmd], capture_output=True,text=True,timeout=10)
    if deny:
        assert p.returncode or "NT_STATUS_" in p.stdout, p.stdout
    elif p.returncode or "NT_STATUS_" in p.stdout:
        raise AssertionError((cmd,p.stdout,p.stderr))

def state(name=media):
    return next(s for s in request("inventory")["shares"] if s["name"] == name)

subprocess.run(["useradd","-M","-G","users",user],check=True)
request("add",user=user,password=secrets.token_urlsafe(24))
request("password",user=user,password=password)
auth.write_text("username = " + user + "\npassword = " + password + "\n")
request("lock",user=user)
assert any(u["name"] == user and u["locked"] for u in request("inventory")["users"])
request("unlock",user=user)
assert any(u["name"] == user and not u["locked"] for u in request("inventory")["users"])
print("PASS Samba user creation, new password, lock, unlock",flush=True)
original = Path("/etc/samba/smb.conf").read_bytes()
request("create",name=media,fields={"path":str(share),"read only":"no","guest ok":"no","browseable":"yes",
    "valid users":"@users","read list":"","write list":"","invalid users":"","fruit:metadata":"stream"},
    fruit=True,recycle=True,days=10)
info = state()
assert info["days"] == 10 and info["editable"] and info["options"]["valid users"] == "@users", info
assert request("inventory")["running"]
request("create",name=media,fields={"path":str(share)},expect="VM_SMB_EXISTS")
request("update",name=media,fields={"path":"/tmp\n[bad]"},expect="VM_SMB_PATH")
request("update",name=media,fields={"valid users":"invalid\nwrite list = intruder"},expect="VM_SMB_INVALID")
print("PASS testparm, private backup, cron, reload and input validation",flush=True)
data = work/"one"
data.write_bytes(b"first")
probe = request("check",name=media,user=user)
assert probe["modes"] == 5 and "users" in probe["groups"], probe
smb("put " + str(data) + " denied.txt",deny=True)
acl = request("acl",name=media)
request("setacl",name=media,user=user,mode="rwx",stamp=acl["revision"])
request("setacl",name=media,user=user,mode="---",stamp=acl["revision"],expect="VM_SMB_CHANGED")
assert request("check",name=media,user=user)["modes"] == 7
assert user in request("acl",name=media)["text"]
print("PASS real filesystem denial, POSIX ACL, identity check",flush=True)
smb("mkdir Docs")
for value in (b"first",b"second"):
    data.write_bytes(value)
    smb("cd Docs; put " + str(data) + " existing.txt; del existing.txt")
items = request("bin",name=media)
assert len(items) == 2 and all(r["original"] == "Docs/existing.txt" for r in items), items
version = next(r for r in items if "Copy #1" in r["file"])
destination = share/"Docs/existing.txt"
destination.write_bytes(b"keep")
request("restore",name=media,file=version["file"],stamp=version["stamp"],expect="VM_SMB_EXISTS")
assert destination.read_bytes() == b"keep"
destination.unlink()
request("restore",name=media,file=version["file"],stamp=version["stamp"])
assert destination.read_bytes() == b"second"
request("restore",name=media,file=user+"/../hidden",stamp="x",expect="VM_SMB_PATH")
# The common parent must not become the first SMB user's private directory.
second = user + "b"
subprocess.run(["useradd","-M","-G","users",second],check=True)
request("add",user=second,password=password)
request("setacl",name=media,user=second,mode="rwx",stamp=request("acl",name=media)["revision"])
auth.write_text("username = " + second + "\npassword = " + password + "\n")
smb("put " + str(data) + " other.txt; del other.txt")
assert (share/".recycle"/second/"other.txt").exists()
assert (share/".recycle"/user).stat().st_mode & 0o777 == 0o700
auth.write_text("username = " + user + "\npassword = " + password + "\n")
print("PASS second user can recycle independently",flush=True)
job = "vaultmonitor-smb-" + hashlib.sha256(media.casefold().encode()).hexdigest()[:20]
cleaner, cron = Path("/etc/samba/"+job+".py"), Path("/etc/cron.d/"+job)
assert cron.is_file()
subprocess.run(["python3","-I",str(cleaner)],check=True)
assert len(request("bin",name=media)) == 2
link = share/".recycle"/user/"escape"
link.symlink_to(work)
# Move just the Python cleaner's clock forward. Never touch the system clock.
subprocess.run(["python3","-I","-c","import time,runpy; future=time.time()+12*86400; time.time=lambda:future; runpy.run_path("+repr(str(cleaner))+")"],check=True)
assert not request("bin",name=media) and link.is_symlink() and data.exists()
print("PASS cleanup keeps new files and skips links, removes expired versions",flush=True)
print("PASS SMB upload, deletion, two versions, conflict protection and restore",flush=True)
request("update",name=media,fields={"available":"no"})
request("update",name=media,fields={"available":"yes"},expect="VM_SMB_CHANGED")
assert state()["options"]["available"] == "no"
smb("ls",deny=True)
request("update",name=media,fields={"available":"yes","browseable":"no","read only":"yes"})
assert state()["options"]["browseable"] == "no"
smb("put " + str(data) + " denied.txt",deny=True)
smb("ls")
print("PASS disable/enable, stale request rejection, hidden, read-only",flush=True)
dest = work/"TimeMachine"
request("machine",name=machine,user=user,fruit=True,fields={"path":str(dest),"fruit:metadata":"stream","fruit:time machine max size":"500G"})
assert dest.stat().st_mode & 0o777 == 0o700
assert state(machine)["options"]["fruit:time machine"] == "yes"
smb("put " + str(data) + " test.txt",name=machine)
assert request("usage",name=machine) > 0
for suffix in ("Studio.sparsebundle","Laptop.backupbundle"):
    bands = dest/suffix/"bands"
    bands.mkdir(parents=True)
    (bands/"0").write_bytes(b"x"*16384)
(dest/"link.sparsebundle").symlink_to(work)
backups = request("backups",name=machine)
assert [r["name"] for r in backups] == ["Laptop.backupbundle","Studio.sparsebundle"]
assert all(r["bytes"]>=16384 and r["modified"]>0 for r in backups)
print("PASS Time Machine bundle sizes and modification times",flush=True)
request("remove",name=machine)
request("inventory")
request("remove",name=media)
assert not cron.exists() and not cleaner.exists()
assert (dest/"test.txt").read_bytes() == b"second" and destination.read_bytes() == b"second"
assert original.strip() == Path("/etc/samba/smb.conf").read_bytes().strip()
print("PASS Time Machine, usage, unshare keeps files and preserves original configuration")


# Verify unrelated directives and alias spelling on a standalone section,
# followed by a simulated reload failure with the actual testparm binary.
scope = {"__name__":"testworker"}
exec(compile(Path("/tmp/SambaTool.py").read_text(), "SambaTool.py", "exec"), scope)
before = """[global]
    workgroup = WORKGROUP
[Media]
    ; keep service notes
    writable = yes
    public = no
    vfs objects = full_audit
    full_audit:prefix = %u
[Shared]
    include = /etc/samba/extra.conf
"""
updated = scope["render"](before,"Media",{"read only":"yes","guest ok":"yes"})
assert "writable" not in updated and "public =" not in updated
assert "read only = yes" in updated and "guest ok = yes" in updated
assert "full_audit:prefix = %u" in updated and "; keep service notes" in updated
assert not scope["plain"](before,"Shared",{"printable":"no"})
assert not scope["plain"](before,"homes",{"printable":"no"})
assert not scope["plain"](before+"\n[Media]\n","Media",{"printable":"no"})
request("inventory")
before = scope["CONF"].read_bytes()
real_run = scope["run"]
def failed_reload(*args, **kwargs):
    if args[0] == "smbcontrol" and not kwargs.get("optional"):
        raise SystemExit("test reload failure")
    return real_run(*args,**kwargs)
scope["run"] = failed_reload
fresh = work/"Fresh"
fresh.mkdir()
try:
    scope["main"](dict(action="create",revision=revision,name=media,recycle=True,days=2,
                       fields={"path":str(fresh),"valid users":user}))
    raise AssertionError("reload failure ignored")
except SystemExit as error:
    assert str(error) == "test reload failure", error
assert scope["CONF"].read_bytes() == before and not (fresh/".recycle").exists()
assert not cron.exists() and not cleaner.exists()
print("PASS rollback after reload failure, unrelated settings, protected sections",flush=True)

# Controlled guest access and a switch back to authenticated-only access.
request("inventory")
request("create",name=media,fields={"path":str(fresh),"guest ok":"yes","read only":"yes","valid users":""})
assert state()["options"]["guest ok"] == "yes"
assert request("check",name=media,user="")["identity"] == "nobody"
guest = ["smbclient","//127.0.0.1/"+media,"-N","-U","guest","-c","ls"]
assert subprocess.run(guest,capture_output=True,timeout=10).returncode == 0
request("update",name=media,fields={"guest ok":"no","valid users":user})
assert subprocess.run(guest,capture_output=True,timeout=10).returncode != 0
request("inventory")
request("remove",name=media)
print("PASS real guest access and revocation",flush=True)
request("inventory")
request("protocols",fields={"server min protocol":"SMB3_11","server max protocol":"SMB2_10"},expect="VM_SMB_INVALID")
request("protocols",fields={"server min protocol":"SMB2_10","server max protocol":"SMB3_11"})
assert request("inventory")["minimum"]=="SMB2_10"
print("PASS SMB dialects on live smbd")

# Exercise existing short aliases and server defaults without touching other directives.
config = Path("/etc/samba/smb.conf")
text = config.read_text().replace("server min protocol =", "min protocol =")
config.write_text(text.replace("[global]", """[global]
    smb encrypt = if_required
    ea support = yes
    vfs objects = catia fruit streams_xattr
    fruit:aapl = yes
    fruit:resource = file
    fruit:veto_appledouble = no
    fruit:model = Xserve
    veto files = /._*/.DS_Store/
    delete veto files = yes""", 1))
current = request("inventory")
opts = current["serverOptions"]
assert current["settingsEditable"] and opts["fruit:veto_appledouble"] == "no"
assert opts["veto files"] == "/._*/.DS_Store/" and opts["server smb encrypt"] == "if_required"
request("settings", fields={"veto files":"/bad\n[foo]/"}, expect="VM_SMB_INVALID")
request("settings", fields={"valid users":"@vm_missing_group"}, expect="VM_SMB_USER")
request("settings", fields={"server smb encrypt":"required","server max protocol":"SMB2_10"}, expect="VM_SMB_CONFIG")
request("settings", fields={"server signing":"no"}, expect="VM_SMB_INVALID")
request("settings", fields={"server min protocol":"SMB2_02","server smb encrypt":"desired",
                            "ea support":"no","fruit:aapl":"no","fruit:veto_appledouble":"yes",
                            "veto files":"/Thumbs.db/*.tmp/","delete veto files":"no"})
opts = request("inventory")["serverOptions"]
assert opts["ea support"] == opts["fruit:aapl"] == opts["delete veto files"] == "no"
assert opts["fruit:veto_appledouble"] == "yes" and opts["server smb encrypt"] == "desired"
assert opts["veto files"] == "/Thumbs.db/*.tmp/"
assert "fruit:model = Xserve" in config.read_text()
assert config.read_text().count("smb encrypt =") == config.read_text().count("min protocol =") == 1
print("PASS server defaults, aliases, Apple options, veto patterns and SMB encryption", flush=True)

subprocess.run(["groupadd","-f","smbgroup"], check=True)
subprocess.run(["usermod","-aG","smbgroup",user], check=True)
owner = "owner" + secrets.token_hex(4)
subprocess.run(["useradd","-M","-G","smbgroup",owner], check=True)
subprocess.run(["chown",owner+":smbgroup",str(fresh)], check=True)
request("settings", fields={"valid users":"@smbgroup", "server smb encrypt":"if_required",
                            "ea support":"yes","fruit:aapl":"yes","veto files":""})
opts = request("inventory")["serverOptions"]
assert opts["valid users"] == "@smbgroup" and not opts["veto files"]
request("create",name=media,fruit=True,fields={"path":str(fresh),"read only":"no","guest ok":"no",
                                              "fruit:metadata":"stream","force user":owner,"force group":"+smbgroup"})
info = state()
assert info["options"]["valid users"] == "@smbgroup" and "valid users" not in info["overrides"]
assert "vfs objects" not in config.read_text().split("["+media+"]")[1]
assert info["options"]["vfs objects"] == "catia fruit streams_xattr"
request("update",name=media,fields={"force user":"root"},expect="VM_SMB_USER")
request("update",name=media,fields={"force group":"+root"},expect="VM_SMB_USER")
probe = request("check",name=media,user=user)
assert probe["identity"] == owner and probe["primaryGroup"] == "smbgroup" and probe["user"]["name"] == user
smb("put " + str(data) + " current.txt")
assert (fresh/"current.txt").owner() == owner and (fresh/"current.txt").group() == "smbgroup"
request("update",name=media,fields={"valid users":owner})
assert "valid users" in state()["overrides"]
smb("ls",deny=True)
request("update",name=media,fields={"valid users":""})
assert state()["options"]["valid users"] == ""
smb("ls")
request("update",name=media,inherit=["valid users"],fields={})
assert "valid users" not in state()["overrides"]
request("settings",fields={"valid users":"@smbgroup, " + owner})
assert state()["options"]["valid users"] == "@smbgroup " + owner
print("PASS inherited valid users, local override, force user and +group with real file ownership",flush=True)

def status(action="connections", expect=None, **kw):
    p = subprocess.run(["python3","-I","/tmp/SambaStatus.py"],capture_output=True, text=True, timeout=25,
                       input=json.dumps(dict(action=action,paths={media:str(fresh)},**kw)))
    if expect:
        assert p.returncode and expect in p.stderr, (p.stdout, p.stderr)
        return
    assert not p.returncode, p.stderr
    if p.stdout:
        return json.loads(p.stdout)

def connected():
    return [s for s in status() if s["share"] == media and s["user"] == user]

with subprocess.Popen(["smbclient","//127.0.0.1/"+media,"-A",str(auth)],stdin=subprocess.PIPE,
                      stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True) as client:
    try:
        client.stdin.write("open current.txt\n")
        client.stdin.flush()
        for _ in range(25):
            time.sleep(.1)
            rows = connected()
            if rows and rows[0]["files"]:
                break
        assert len(rows) == 1 and rows[0]["canDisconnect"], rows
        row = rows[0]
        assert row["address"] == "127.0.0.1" and row["dialect"].startswith("SMB3"), row
        assert any("current.txt" in f for f in row["files"]), row
        status("disconnect",id=row["id"]+"stale",expect="VM_SMB_CHANGED")
        assert connected()
        # A second client under the same username must remain connected.
        with subprocess.Popen(client.args, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE, text=True) as second:
            try:
                second.stdin.write("ls\n")
                second.stdin.flush()
                for _ in range(25):
                    time.sleep(.1)
                    others = [s for s in connected() if s["id"] != row["id"]]
                    if others:
                        break
                assert len(others) == 1
                status("disconnect",id=row["id"])
                for _ in range(20):
                    remaining = [s["id"] for s in connected()]
                    if len(remaining) == 1:
                        break
                    time.sleep(.1)
                assert remaining == [others[0]["id"]], remaining
                status("disconnect",id=row["id"],expect="VM_SMB_CHANGED")
            finally:
                second.communicate("quit\n",timeout=8)
    finally:
        client.communicate("quit\n",timeout=8)
print("PASS live sessions, open file, stale target rejection and targeted disconnect with a second client",flush=True)
request("update",name=media,inherit=["force user","force group"],fields={})
assert state()["overrides"] == []
request("settings",fields={"valid users":""})
assert not state()["options"]["valid users"]
print("PASS restoring inherited identity and clearing server valid users",flush=True)
request("update",name=media,fields={},fruit=False)
assert state()["options"]["vfs objects"] == "catia streams_xattr"
request("settings",fields={"server smb encrypt":"required"})
assert request("inventory")["serverOptions"]["server smb encrypt"] == "required"
print("PASS disabling inherited fruit for one share and requiring SMB encryption",flush=True)
