"""Use the real Compose CLI for validation only. Never pull, build or launch services."""
from pathlib import Path
import tempfile
import unittest

scripts = Path(__file__).resolve().parents[1] / "VaultMonitor/Features/History/Scripts"
scope = {"__name__": "offline"}
for file in ("ConfigStore", "ConfigFiles", "ConfigTool"):
    exec(compile((scripts / (file + ".py")).read_text(), file + ".py", "exec"), scope)
run = scope["configuration_request"]


class ProjectTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        scope["VERSION_HOME"] = self.root / "versions"
        self.path = self.root / "new project" / "compose.yaml"
        self.project = dict(name="myapp", directory=str(self.path.parent), files=[str(self.path)])
        self.base = dict(path=str(self.path), kind="compose", project=self.project)
        self.text = "services:\n  web:\n    image: nginx:stable-alpine\n"

    def test_creation_edit_and_restore(self):
        first = dict(self.base, createProject=True, text=self.text)
        run(dict(first, action="check"))
        self.assertFalse(self.path.parent.exists())
        with self.assertRaisesRegex(SystemExit, "VM_CONFIG_COMPOSE"):
            run(dict(first, action="save", text="services: []\n"))
        self.assertFalse(self.path.exists())
        run(dict(first, action="save"))
        self.assertEqual(self.path.read_text(), self.text)
        self.assertEqual(run(dict(action="projects")), [self.project])
        with self.assertRaisesRegex(SystemExit, "VM_CONFIG_CHANGED"):
            run(dict(first, action="save"))
        edited = self.text.replace("stable-alpine", "alpine")
        run(dict(self.base, action="save", previous=self.text, text=edited))
        self.assertEqual(self.path.read_text(), edited)
        with self.assertRaisesRegex(SystemExit, "VM_CONFIG_CHANGED"):
            run(dict(self.base, action="save", previous=self.text, text=self.text))
        versions = run(dict(action="list"))
        self.assertEqual(len(versions), 1)
        self.assertNotIn("text", versions[0])
        self.assertNotIn("project", versions[0])
        self.assertEqual((self.root / "versions").stat().st_mode & 0o777, 0o700)
        self.assertEqual(next((self.root / "versions").glob("*.version")).stat().st_mode & 0o777, 0o600)
        request = dict(path=str(self.path), id=versions[0]["id"])
        preview = run(dict(request, action="preview"))
        self.assertEqual(preview["text"], self.text)
        self.assertEqual(preview["previous"], edited)
        with self.assertRaisesRegex(SystemExit, "VM_CONFIG_CHANGED"):
            run(dict(request, action="restore", previous=edited, text="changed"))
        run(dict(request, action="restore", text=self.text, previous=edited))
        self.assertEqual(self.path.read_text(), self.text)
        self.assertEqual(len(run(dict(action="list"))), 2)

    def test_overrides_validation_and_private_env(self):
        self.path.parent.mkdir()
        self.path.write_text(self.text)
        override = self.path.with_name("override.yaml")
        override.write_text("services:\n  web:\n    ports: ['8080:80']\n")
        self.project["files"].append(str(override))
        args = dict(self.base, action="save", previous=self.text, text="services:\n  redis:\n    image: redis:alpine\n")
        with self.assertRaisesRegex(SystemExit, "VM_CONFIG_COMPOSE"):
            run(args)
        self.assertEqual(self.path.read_text(), self.text)
        run(dict(self.base, path=str(self.path.with_name(".env")), action="save", text="TAG=1\n"))
        run(dict(self.base, path=str(self.path.with_name(".env")), action="save", text="TAG=2\n", previous="TAG=1\n"))
        self.assertEqual(run(dict(action="list")), [])
        self.path.unlink()
        self.path.symlink_to(override)
        with self.assertRaisesRegex(SystemExit, "VM_CONFIG_INVALID"):
            run(args)

    def test_invalid_prior_version_is_never_restored(self):
        self.path.parent.mkdir()
        self.path.write_text("broken: [")
        run(dict(self.base, action="save", previous="broken: [", text=self.text))
        key = run(dict(action="list"))[0]["id"]
        with self.assertRaisesRegex(SystemExit, "VM_CONFIG_(COMPOSE|YAML_)"):
            run(dict(action="restore", id=key, path=str(self.path), previous=self.text, text="broken: ["))
        self.assertEqual(self.path.read_text(), self.text)


if __name__ == "__main__":
    unittest.main()
