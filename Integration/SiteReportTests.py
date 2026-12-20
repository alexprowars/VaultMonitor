"""Local-only fixtures for the Nginx parser, log attribution and targeted edits."""
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

scripts = Path(__file__).resolve().parents[1] / "VaultMonitor/Features"
worker = {"__name__": "offline"}
for name in ("ConfigStore", "ConfigFiles", "PHPRuntime", "SiteReport", "SiteDatabase", "WebTool"):
    source = next(scripts.glob("*/Scripts/" + name + ".py"))
    exec(compile(source.read_text(), str(source), "exec"), worker)


class SiteTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name).resolve()
        worker.update(NGINX=root, LOGS=root, VERSION_HOME=root/"versions", PHP_ROOT=root/"php")
        self.enabled = root / "sites-enabled"
        self.enabled.mkdir()
        self.site = root / "sites-available/shop.conf"
        self.site.parent.mkdir()
        self.log = root / "shop.access.log"
        self.text = """server {
    server_name shop.example.org;
    # fastcgi_pass unix:/run/php/old.sock;
    set $example 'fastcgi_pass unix:/ignored;';
    location ~ \\.php$ { fastcgi_pass unix:/run/php/php8.3.sock; }
}
"""
        self.site.write_text(self.text)

    def report(self):
        return worker["web_project"](dict(action="report", path=str(self.site)))

    def test_scoped_off_does_not_count_as_a_log(self):
        self.log.write_text('127.0.0.1 - - [10/Jun/2026:08:00:00 +0000] "GET / HTTP/1.1" 200 88 "-" "agent"\n')
        scoped = self.text.replace("server {", """server {
    location /images/ { access_log off; }
    location /files/ { location /files/cache/ { access_log off; } }
    # access_log /var/log/nginx/unrelated;
""")
        self.site.write_text(scoped)
        report = self.report()
        self.assertEqual(report["statistics"]["issue"], "inherited")
        self.assertTrue(report["canLog"])
        self.site.write_text(scoped.replace("server {", "server { access_log off;"))
        self.assertEqual(self.report()["statistics"]["issue"], "off")
        self.assertFalse(self.report()["canLog"])
        dedicated = scoped.replace("server {", f'server {{ access_log "{self.log}";')
        self.site.write_text(dedicated + f"server {{ access_log {self.log} combined buffer=4k; }}")
        stats = self.report()["statistics"]
        self.assertEqual(stats["counts"], [0, 1, 0, 0, 0])
        self.assertEqual(stats["bytes"], 88)
        self.assertTrue(stats["hasExclusions"])
        self.site.write_text(dedicated.replace("server {", "server { location /admin { access_log /var/log/nginx/admin.log; }"))
        self.assertEqual(self.report()["statistics"]["issue"], "multiple")

    def deletion(self, link=None):
        req = dict(path=str(self.site), enabled=link is not None, link=str(link) if link else None)
        versions = set(worker["VERSION_HOME"].glob("*.version"))
        preview = worker["web_project"](dict(req, action="prepareDelete"))
        self.assertEqual(preview["domains"], ["shop.example.org"])
        self.assertTrue(self.site.exists())
        self.assertEqual(set(worker["VERSION_HOME"].glob("*.version")), versions)
        return dict(req, action="delete", revision=preview["revision"])

    def test_delete_custom_link_preserves_content_and_history(self):
        folder = self.enabled / "legacy"
        folder.mkdir()
        link = folder / "alias"
        link.symlink_to("../../sites-available/shop.conf")
        other = self.enabled / "shop.conf"
        other.write_text("unchanged")
        req = self.deletion(link)
        with patch.dict(worker, checked=Mock(), reload_web=Mock()):
            worker["web_project"](req)
            worker["checked"].assert_called_once_with(["/usr/sbin/nginx", "-t"], "NGINX")
            worker["reload_web"].assert_called_once_with()
        self.assertFalse(os.path.lexists(link))
        self.assertFalse(self.site.exists())
        self.assertEqual(other.read_text(), "unchanged")
        [version] = worker["VERSION_HOME"].glob("*.version")
        record, data = worker["read_record"](version, True)
        self.assertEqual((record["kind"], record["path"], data), ("nginx", str(self.site), self.text.encode()))

    def test_disabled_delete_skips_reload(self):
        with patch.dict(worker, checked=Mock(), reload_web=Mock()):
            worker["web_project"](self.deletion())
            worker["checked"].assert_called_once()
            worker["reload_web"].assert_not_called()
        self.assertFalse(self.site.exists())

    def test_delete_rejects_stale_and_ambiguous_targets(self):
        link = self.enabled / "alias"
        disabled = self.deletion()
        link.symlink_to(self.site)
        with self.assertRaisesRegex(SystemExit, "SITE_CHANGED"):
            worker["web_project"](disabled)
        req = self.deletion(link)
        alias = self.enabled / "second"
        alias.symlink_to(link)
        with self.assertRaisesRegex(SystemExit, "SITE_CHANGED"):
            worker["web_project"](req)
        alias.unlink()
        link.unlink()
        link.symlink_to("../sites-available/shop.conf")
        with self.assertRaisesRegex(SystemExit, "SITE_CHANGED"):
            worker["web_project"](req)
        req = self.deletion(link)
        self.site.write_text(self.text + "# concurrent change")
        with self.assertRaisesRegex(SystemExit, "SITE_CHANGED"):
            worker["web_project"](req)
        self.assertTrue(link.read_text().endswith("concurrent change"))
        self.assertFalse(worker["VERSION_HOME"].exists())

    def test_failed_delete_restores_original_inodes_and_relative_link(self):
        target = "../sites-available/shop.conf"
        link = self.enabled / "shop"
        link.symlink_to(target)
        original = self.site.stat()
        for error in ["NGINX", "RELOAD"]:
            req = self.deletion(link)
            failure = SystemExit("VM_CONFIG_" + error)
            with patch.dict(worker, checked=Mock(side_effect=failure if error == "NGINX" else None),
                            reload_web=Mock(side_effect=[failure, None])):
                with self.assertRaisesRegex(SystemExit, "VM_CONFIG_" + error):
                    worker["web_project"](req)
                self.assertEqual(worker["reload_web"].call_count, 0 if error == "NGINX" else 2)
            self.assertTrue(os.path.samestat(original, self.site.stat()))
            self.assertEqual(os.readlink(link), target)
            self.assertEqual(link.read_text(), self.text)
            self.assertFalse(list(worker["VERSION_HOME"].glob("*.version")))

    def test_delete_requires_a_private_backup_and_an_exact_link(self):
        link = self.enabled / "shop"
        link.symlink_to(self.site)
        req = self.deletion(link)
        other = self.enabled / "other"
        other.write_text("untouched")
        with patch.dict(worker, checked=Mock(), reload_web=Mock()):
            with self.assertRaisesRegex(SystemExit, "SITE_CHANGED"):
                worker["web_project"](dict(req, link=str(other)))
            with self.assertRaisesRegex(SystemExit, "SITE_CHANGED"):
                worker["web_project"](dict(req, revision=None))
            worker["VERSION_HOME"].mkdir()
            worker["VERSION_HOME"].chmod(0o755)
            with self.assertRaisesRegex(SystemExit, "PRIVATE"):
                worker["web_project"](req)
            worker["checked"].assert_not_called()
            worker["reload_web"].assert_not_called()
        self.assertTrue(link.is_symlink())
        self.assertEqual(link.read_text(), self.text)
        self.assertEqual(other.read_text(), "untouched")

    def test_rollback_preserves_concurrent_replacement_and_backup(self):
        req = self.deletion()

        def concurrent_edit(*_):
            self.site.write_text("new config")
            raise SystemExit("VM_CONFIG_NGINX")

        with patch.dict(worker, checked=concurrent_edit):
            with self.assertRaisesRegex(SystemExit, "ROLLBACK"):
                worker["web_project"](req)
        self.assertEqual(self.site.read_text(), "new config")
        [version] = worker["VERSION_HOME"].glob("*.version")
        self.assertEqual(worker["read_record"](version, True)[1], self.text.encode())

    def test_log_and_version_switch_touch_only_selected_directives(self):
        report = self.report()
        self.assertTrue(report["canLog"])
        self.assertEqual(report["statistics"]["issue"], "inherited")
        req = dict(path=str(self.site), revision=report["revision"], enabled=True)
        with patch.dict(worker, nginx_check=Mock(return_value=True), reload_web=Mock(),
                        verify_pool=lambda target: "unix:/run/php/php8.4.sock"):
            worker["web_project"](dict(req, action="log"))
            req.update(action="switch", target={})
            with self.assertRaisesRegex(SystemExit, "CHANGED"):
                worker["web_project"](req)
            req["revision"] = self.report()["revision"]
            before = self.site.read_text()
            worker["web_project"](req)
            self.assertEqual(self.site.read_text(), before.replace("php8.3.sock", "php8.4.sock"))
            self.assertEqual(len(list(worker["VERSION_HOME"].glob("*.version"))), 2)
            req["revision"] = self.report()["revision"]
            with patch.dict(worker, verify_pool=lambda _: "127.0.0.1:9065",
                            nginx_check=Mock(side_effect=SystemExit("VM_CONFIG_NGINX"))):
                with self.assertRaisesRegex(SystemExit, "NGINX"):
                    worker["web_project"](req)
            self.assertIn("php8.4.sock", self.site.read_text())
            self.assertEqual(len(list(worker["VERSION_HOME"].glob("*.version"))), 2)

    def test_ambiguous_mappings_are_not_rewritten(self):
        for content in [self.text * 2, self.text.replace("php8.3.sock", "$name.sock"),
                        self.text.replace("shop.example.org", "shop.example.org other.example.org")]:
            self.site.write_text(content)
            self.assertIsNone(self.report()["endpoint"])

    def test_shared_and_host_prefixed_logs(self):
        entry = '127.0.0.1 - - [10/Jun/2026:08:00:00 +0000] "GET / HTTP/1.1" 503 127 "-" "agent"\n'
        self.site.write_text(self.text.replace("server {", "server {\n  access_log " + str(self.log) + " combined;"))
        self.log.write_text(entry + "not a request\n")
        stats = self.report()["statistics"]
        self.assertEqual(stats["bytes"], 127)
        self.assertEqual(stats["counts"], [0, 0, 0, 0, 1])
        self.assertEqual(stats["skipped"], 1)
        (self.enabled/"other").write_text(self.site.read_text().replace("shop.example.org", "other.example.org"))
        self.assertEqual(self.report()["statistics"]["issue"], "shared")
        self.site.write_text(self.site.read_text().replace(" combined;", " vhost_combined;"))
        self.log.write_text("other.example.org:80 " + entry + "shop.example.org:443 " + entry)
        self.assertEqual(self.report()["statistics"]["bytes"], 127)

    def test_php_targets_are_local_and_unambiguous(self):
        for version in ["8.3", "8.4"]:
            pools = worker["PHP_ROOT"] / version / "fpm/pool.d"
            pools.mkdir(parents=True)
            (pools / "shop.conf").write_text("[shop]\nlisten=/run/php/$pool" + version + ".sock\n"
                                             "[tcp]\nlisten=127.0.0.1:9070\n[remote]\nlisten=example.org:9000\n"
                                             "[duplicate]\nlisten=9000\nlisten=9010\n")
        targets = worker["php_targets"]()
        self.assertEqual(len(targets), 4)
        self.assertEqual({row["version"] for row in targets}, {"8.3", "8.4"})
        self.assertIn("unix:/run/php/shop8.4.sock", {row["endpoint"] for row in targets})


if __name__ == "__main__":
    unittest.main()
