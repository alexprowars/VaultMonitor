"""Debian tests with a simulated system manager. No block device is used."""
import json, os, stat, tempfile, subprocess, unittest
from unittest.mock import Mock, patch
from pathlib import Path

class PartitionTests(unittest.TestCase):
    def setUp(self):
        self.tool = {"__name__":"test"}
        script = Path(__file__).resolve().parents[1]/"VaultMonitor/Features/Storage/Scripts/PartitionTool.py"
        exec(compile(script.read_text(),str(script),"exec"),self.tool)
        self.req = dict(method="automount",uuid="12ab-34cd",filesystem="ext4",path="/mnt/My drive-1")
        self.flags = "nosuid,nodev,ro"

    def unmount(self, expected, actual, *, path="/mnt/media", sources="8:17 ext4", still_mounted=False, uuid="2f74-9a65"):
        req = dict(unmount=True, device="sdb1", path=path, uuid="2f74-9a65", filesystem="ext4", units=expected)
        fake_os = Mock(wraps=os)
        fake_os.stat.return_value = Mock(st_mode=stat.S_IFBLK, st_rdev=os.makedev(8, 17))
        def read(*args):
            if args[0] == "lsblk":
                self.assertEqual(args[-1], "/dev/sdb1")
                mounted = [path] if not self.run_command.called or still_mounted else [None]
                row = dict(kname="sdb1", type="part", uuid=uuid, fstype="ext4", mountpoints=mounted)
                return json.dumps(dict(blockdevices=[row]))
            if args[0] == "findmnt":
                self.assertEqual(args[-2:], ("--mountpoint", path))
                return sources
            if args[0] == "systemd-escape":
                return "mnt-media." + args[2].split("=")[-1]
            self.fail(str(args))
        self.run_command = Mock()
        with patch.dict(self.tool, output=read, os=fake_os, mount_units=lambda: actual), \
             patch.object(Path, "is_dir", return_value=True), patch("subprocess.run", self.run_command):
            self.tool["mount_partition"](req)

    def test_direct_unmount_matches_path_and_stops_both_units(self):
        mount = dict(name="mnt-media.mount", where="/mnt/media", device="/dev/sdb1", status="active",
                     file="/etc/systemd/system/mnt-media.mount", loaded=True, boot="enabled")
        auto = dict(mount, name="mnt-media.automount", device="", file="/etc/systemd/system/mnt-media.automount")
        other = dict(mount, name="srv-archive.mount", where="/srv/archive")
        self.unmount([mount, auto], [other, auto, mount], sources="0:67 autofs\n8:17 ext4")
        self.run_command.assert_called_once_with(["systemctl", "--no-ask-password", "stop", "--",
                                                  "mnt-media.automount", "mnt-media.mount"],
                                                 stdin=subprocess.DEVNULL, check=True)
        self.unmount([mount], [mount, dict(auto, status="inactive")])
        self.run_command.assert_called_once_with(["systemctl", "--no-ask-password", "stop", "--", "mnt-media.mount"],
                                                 stdin=subprocess.DEVNULL, check=True)
        self.unmount([], [dict(mount, file=""), other])
        self.run_command.assert_called_once_with(["umount", "--", "/mnt/media"], stdin=subprocess.DEVNULL, check=True)
        with self.assertRaisesRegex(SystemExit, "VM_STILL_MOUNTED"):
            self.unmount([mount], [mount], still_mounted=True)
        self.run_command.assert_called_once()

    def test_direct_unmount_rejects_stale_units_and_devices(self):
        mount = dict(name="mnt-media.mount", where="/mnt/media", device="/dev/sdb1", status="active",
                     file="/etc/systemd/system/mnt-media.mount", loaded=True, boot="enabled")
        for expected, actual in [([], [mount]), ([mount], []), ([mount], [dict(mount, status="inactive")]),
                                 ([mount], [mount, dict(mount, name="mnt-media.automount", device="")])]:
            with self.assertRaisesRegex(SystemExit, "VM_MOUNT_CHANGED"):
                self.unmount(expected, actual)
            self.run_command.assert_not_called()
        for options in [dict(path="/"), dict(path="/var/log"), dict(uuid="different"), dict(sources="8:16 ext4"),
                        dict(sources="8:17 ext4\n8:18 ext4"), dict(sources="0:67 autofs")]:
            with self.assertRaisesRegex(SystemExit, "VM_PARTITION"):
                self.unmount([], [], **options)
            self.run_command.assert_not_called()
        for invalid in [dict(mount, name="wrong.mount"), dict(mount, device="/dev/sdc1"), dict(mount, loaded=False)]:
            with self.assertRaisesRegex(SystemExit, "VM_PARTITION"):
                self.unmount([invalid], [invalid])
            self.run_command.assert_not_called()

    def test_validate_units(self):
        files = self.tool["unit_files"](self.req,self.flags)
        self.assertEqual(list(files),[r"mnt-My\x20drive\x2d1.mount",r"mnt-My\x20drive\x2d1.automount"])
        with tempfile.TemporaryDirectory() as work:
            for name,text in files.items():
                (Path(work)/name).write_text(text)
            subprocess.run(["systemd-analyze","verify",*[work+"/"+n for n in files]],check=True)
        self.assertIn("What=/dev/disk/by-uuid/12ab-34cd",next(iter(files.values())))
        self.assertEqual(len(self.tool["unit_files"](dict(self.req,method="mount"),self.flags)),1)
        for path in ["/","/boot/efi","/var/log","/mnt/x/../y","/mnt/\nOther","/srv/%n"]:
            with self.assertRaises(SystemExit):
                self.tool["unit_files"](dict(self.req,path=path),self.flags)

    def test_state_check(self):
        def read(*args):
            if args[0]=="systemd-escape":
                return subprocess.check_output(args,text=True).strip()
            self.assertEqual(args[:2],("systemctl","show"))
            return "Id=mnt-data.mount\nWhere=/mnt/data\nWhat=/dev/sda2\nUnitFileState=enabled\nActiveState=active\nLoadState=loaded\nFragmentPath=/etc/systemd/system/mnt-data.mount"
        self.tool["output"] = read
        row = self.tool["unit_rows"](["mnt-data.mount"])[0]
        real_run = subprocess.run
        calls = []
        def execute(args,**kw):
            if args[0]=="systemd-escape":
                return real_run(args,**kw)
            calls.append(args)
        with patch("subprocess.run",side_effect=execute):
            self.tool["unit_action"](dict(unit=row,operation="stop"))
            self.tool["unit_action"](dict(unit=row,operation="disable"))
            for entry,op in [(dict(row,status="inactive"),"start"),(dict(row,name="other.mount"),"stop"),
                             (row,"enable"),(row,"restart")]:
                with self.assertRaises(SystemExit):
                    self.tool["unit_action"](dict(unit=entry,operation=op))
        self.assertEqual(calls,[["systemctl","--no-ask-password",op,"--","mnt-data.mount"] for op in ("stop","disable")])

    def test_install_rollback_and_collision(self):
        with tempfile.TemporaryDirectory() as work:
            self.tool["UNIT_DIR"] = Path(work)
            created = self.tool["unit_files"](self.req,self.flags)
            real_run = subprocess.run
            calls = []
            def execute(args,**kw):
                if args[0] in ("systemd-escape","systemd-analyze"):
                    return real_run(args,**kw)
                self.assertEqual(args[0],"systemctl")
                if args[1]=="show":
                    return subprocess.CompletedProcess(args,4,stdout="not-found\n")
                calls.append(args)
                if len(calls)==1:
                    raise subprocess.CalledProcessError(1,args)
            with patch("subprocess.run",side_effect=execute),patch.object(Path,"is_dir",return_value=True):
                with self.assertRaises(subprocess.CalledProcessError):
                    self.tool["install_units"](self.req,self.flags)
                self.assertFalse(list(Path(work).iterdir()))
                self.tool["install_units"](self.req,self.flags)
                self.assertEqual(calls[-1],["systemctl","--no-ask-password","start","--",list(created)[-1]])
                self.assertEqual({f.name:f.read_text() for f in Path(work).iterdir()},created)
                with self.assertRaises(SystemExit):
                    self.tool["install_units"](self.req,self.flags)
                self.assertEqual({f.name:f.read_text() for f in Path(work).iterdir()},created)

if __name__=="__main__":
    unittest.main()
