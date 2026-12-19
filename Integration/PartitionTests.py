"""Debian tests with a simulated system manager. No block device is used."""
import tempfile, subprocess, unittest
from unittest.mock import patch
from pathlib import Path

class PartitionTests(unittest.TestCase):
    def setUp(self):
        self.tool = {"__name__":"test"}
        script = Path(__file__).resolve().parents[1]/"VaultMonitor/Features/Storage/Scripts/PartitionTool.py"
        exec(compile(script.read_text(),str(script),"exec"),self.tool)
        self.req = dict(method="automount",uuid="12ab-34cd",filesystem="ext4",path="/mnt/My drive-1")
        self.flags = "nosuid,nodev,ro"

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
