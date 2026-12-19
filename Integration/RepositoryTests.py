"""Run on Debian. Exercises the installed apt-cache against temporary sources only."""
import tempfile, unittest
from pathlib import Path

class RepositoryTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        base = Path(temp.name)
        self.root = base/"apt"
        (self.root/"sources.list.d").mkdir(parents=True)
        self.worker = {"__name__":"test"}
        script = Path(__file__).resolve().parents[1]/"VaultMonitor/Features/Packages/Scripts/RepositoryTool.py"
        exec(compile(script.read_text(),str(script),"exec"),self.worker)
        self.worker.update(ROOT=self.root, BACKUPS=base)
        self.apply = self.worker["apply"]
        self.list = lambda: list(self.worker["repositories"]())

    def test_multiple_stanzas(self):
        body = "Types: deb\nURIs: https://deb.debian.org/debian\nSuites: trixie\nComponents: main\n"
        data = "# comment\n"+body+"\n"+body.replace("trixie","trixie-updates")+"Enabled: no\n"
        path = self.root/"sources.list.d"/"a.sources"
        path.write_text(data)
        first, second = self.list()
        self.assertTrue(first["enabled"])
        self.assertFalse(second["enabled"])
        self.apply(dict(second,action="toggle"))
        self.assertTrue(self.list()[1]["enabled"])
        with self.assertRaisesRegex(SystemExit,"VM_APT_STALE"):
            self.apply(dict(first,action="delete"))
        self.apply(dict(self.list()[1],action="delete"))
        self.assertEqual(path.read_text(),"# comment\n"+body+"\n")
        self.assertIn(data,[b.read_text() for b in self.root.parent.glob("*.bak")])

    def test_list_and_create(self):
        body = "deb https://deb.debian.org/debian trixie main"
        self.apply(dict(action="create",path="test.list",text=body))
        self.apply(dict(self.list()[0],action="toggle"))
        self.assertFalse(self.list()[0]["enabled"])
        self.apply(dict(self.list()[0],action="edit",text=body+" contrib"))
        self.assertEqual(self.list()[0]["text"],body+" contrib")
        (self.root/"sources.list").write_text("# Test\n# "+body+"\n")
        self.apply(dict(self.list()[0],action="toggle"))
        self.assertTrue(self.list()[0]["enabled"])

    def test_other_sources_and_private_urls(self):
        path = self.root/"sources.list"
        path.write_text("deb [signed-by=/etc/apt/keyrings/a.gpg] https://example.test stable main\n")
        with self.assertRaisesRegex(SystemExit,"VM_APT_INVALID"):
            self.apply(dict(action="create", path="test.list",
                            text="deb [signed-by=/etc/apt/keyrings/b.gpg] https://example.test stable main"))
        self.assertEqual(len(self.list()),1)
        path.write_text("deb https://user:secret@example.test stable main\n")
        entry = self.list()[0]
        self.assertNotIn("secret",entry["text"])
        self.assertTrue(entry["locked"])
        with self.assertRaises(SystemExit):
            self.apply(dict(entry,action="delete"))

    def test_invalid(self):
        for name,body in [("../test.list","deb https://example.test stable main"),
                          ("a.list","deb [trusted=yes] https://example.test stable main"),
                          ("a.list","deb https://example.test stable"),
                          ("a.sources","Types: deb\nURIs: https://example.test\nSuites: stable\nAllow-Insecure: yes")]:
            with self.assertRaisesRegex(SystemExit,"VM_APT_INVALID"):
                self.apply(dict(action="create",path=name,text=body))
            self.assertFalse(self.list())

if __name__=="__main__":
    unittest.main()
