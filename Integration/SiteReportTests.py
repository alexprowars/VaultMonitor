"""Local-only fixtures for the Nginx parser, log attribution and targeted edits."""
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

scripts = Path(__file__).resolve().parents[1] / "VaultMonitor/Features"
worker = {"__name__": "offline"}
for name in ("ConfigStore", "ConfigFiles", "PHPRuntime", "SiteReport", "SiteDashboard", "SiteReleases", "SiteMetadata", "SiteDatabase", "TemplateRenderer", "SiteTemplate", "SiteLaravel", "SupervisorRuntime", "SiteServices", "SiteProvision", "Certbot", "SiteResources", "SiteLogin", "SiteRemoval", "SiteBackup", "WebTool"):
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

    def test_selective_site_archives(self):
        import json
        import sqlite3
        import tarfile
        from itertools import combinations
        base = self.site.parent.parent / "www"
        project = base / "shop"
        (project / "public").mkdir(parents=True)
        (project / "database").mkdir()
        (project / "artisan").touch()
        (project / "public/index.php").write_text("home")
        (project / ".env").write_text("SECRET=private")
        (project / "public/external").symlink_to(self.site)
        (project / "public/local").symlink_to("index.php")
        db = sqlite3.connect(project / "database/database.sqlite")
        db.execute("create table working (v)")
        db.close()
        self.site.write_text("server { server_name shop.example.org; root " + str(project / "public") + "; }\n")
        with patch.dict(worker, WWW=(base,), contains_mount=lambda *_args, **_kw: False):
            request = dict(action="backupPlan", path=str(self.site), revision=self.report()["revision"])
            run = worker["web_project"]
            plan = run(request)
            folder = Path(plan["archives"]["path"])
            self.assertFalse(folder.exists())
            self.assertEqual(plan["root"], str(project))
            for i in [1, 2, 3]:
                for parts in combinations(["files", "config", "database"], i):
                    params = dict(request, action="backup", parts=list(parts), backupStamp=plan["stamp"])
                    result = run(params)
                    file = folder / result["name"]
                    self.assertEqual(file.stat().st_mode & 0o777, 0o600)
                    self.assertEqual(folder.stat().st_mode & 0o777, 0o700)
                    with tarfile.open(file) as archive:
                        manifest = json.load(archive.extractfile("manifest.json"))
                        self.assertEqual(manifest["components"], list(parts))
                        names = archive.getnames()
                        self.assertEqual("files/public/index.php" in names, "files" in parts)
                        self.assertEqual("files/public/local" in names, "files" in parts)
                        self.assertEqual(manifest["skipped"], int("files" in parts))
                        self.assertNotIn("files/public/external", names)
                        self.assertNotIn("files/database/database.sqlite", names)
                        self.assertNotIn("files/.env", names)
                        self.assertEqual("config" + str(project / ".env") in names, "config" in parts)
                        self.assertEqual("config" + str(self.site) in names, "config" in parts)
                        self.assertEqual("database/database.sqlite" in names, "database" in parts)
                        if "database" in parts:
                            self.assertTrue(archive.extractfile("database/database.sqlite").read().startswith(b"SQLite format 3"))
            self.assertEqual(len(run(request)["archives"]["files"]), 7)
            with self.assertRaises(SystemExit):
                run(dict(params, parts=[]))
            with patch.dict(worker, backup_sql=Mock(side_effect=OSError("database failure"))):
                with self.assertRaisesRegex(SystemExit, "BACKUP_DB"):
                    run(params)
            with patch.dict(worker, contains_mount=lambda *_args, **_kw: True):
                with self.assertRaisesRegex(SystemExit, "BACKUP_MOUNT"):
                    run(params)
            (project / ".env").write_text("changed")
            with self.assertRaisesRegex(SystemExit, "SITE_CHANGED"):
                run(params)
            self.assertEqual(len(list(folder.iterdir())), 7)

    def test_archive_uses_linked_database_and_detected_fpm_configuration(self):
        import tarfile
        pool = worker["PHP_ROOT"] / "8.3/fpm/pool.d/shop.conf"
        pool.parent.mkdir(parents=True)
        pool.write_text("[shop]\nlisten = /run/php/php8.3.sock\n")
        domains = ["shop.example.org"]
        previous = None
        for engine, client, suffix in (("mysql", "mysqldump", "sql"), ("postgres", "pg_dump", "dump")):
            worker["save_link"](self.site, domains, dict(engine=engine, name="store"), previous)
            previous = worker["linked_database"](self.site, domains)["revision"]
            req = dict(action="backupPlan", path=str(self.site), revision=self.report()["revision"])
            run = worker["web_project"]
            plan = run(req)
            self.assertEqual(plan["database"], engine + " · store")
            self.assertIn(str(pool), plan["configs"])

            def export(args, **kw):
                self.assertEqual(args[0], client)
                self.assertEqual(args[-1], "store")
                kw["stdout"].write(b"dump")
                return Mock(returncode=0)

            with patch.object(worker["subprocess"], "run", side_effect=export) as call, \
                 patch.object(worker["shutil"], "which", return_value=None):
                out = run(dict(req, action="backup", parts=["config"], backupStamp=plan["stamp"]))
                call.assert_not_called()
                with tarfile.open(Path(plan["archives"]["path"]) / out["name"]) as file:
                    self.assertIn("config" + str(pool), file.getnames())
                    self.assertFalse(any(i.startswith("database/") for i in file.getnames()))
                out = run(dict(req, action="backup", parts=["database"], backupStamp=plan["stamp"]))
                call.assert_called_once()
            with tarfile.open(Path(plan["archives"]["path"]) / out["name"]) as file:
                self.assertEqual(file.extractfile("database/store." + suffix).read(), b"dump")
                self.assertFalse(any(i.startswith("config/") for i in file.getnames()))

    def test_archive_uses_the_discovered_document_root_outside_wizard_folders(self):
        import json
        import tarfile
        base = self.site.parent.parent
        homes = base / "home"
        run = worker["web_project"]
        with patch.dict(worker, HOMES=homes, contains_mount=lambda *_args, **_kw: False):
            for root in (homes / "dev/web/shop.dev.example.org", homes / "dev/custom-project",
                         base / "volume/sites/Мой проект"):
                with self.subTest(root=root):
                    root.mkdir(parents=True)
                    (root / "index.php").write_text("home")
                    (root / ".env").write_text("SECRET=private")
                    (root.parent / "other-project").touch()
                    self.site.write_text(f'server {{ server_name shop.example.org; set $base "{root}"; '
                                         'root $base; location /assets/ { root /srv/assets; } }')
                    report = self.report()
                    self.assertEqual(report["summary"]["root"], str(root))
                    self.assertFalse(worker["web_directory"](root))
                    self.assertEqual(worker["folder_restriction"](root), "folder")
                    req = dict(action="backupPlan", path=str(self.site), revision=report["revision"])
                    plan = run(req)
                    self.assertEqual(plan["root"], report["summary"]["root"])
                    self.assertIsNone(plan["rootIssue"])
                    result = run(dict(req, action="backup", parts=["files"], backupStamp=plan["stamp"],
                                      root=str(root.parent)))
                    with tarfile.open(Path(plan["archives"]["path"]) / result["name"]) as archive:
                        self.assertEqual(archive.getnames(), ["files/index.php", "manifest.json"])
                        self.assertEqual(json.load(archive.extractfile("manifest.json"))["root"], str(root))

    def test_archive_checks_the_active_release_for_a_custom_document_root(self):
        base = self.site.parent.parent / "apps/shop"
        for name in ("v1", "v2"):
            (base / "releases" / name / "public").mkdir(parents=True)
        current = base / "current"
        current.symlink_to("releases/v1")
        self.site.write_text(f"server {{ server_name shop.example.org; root {current}/public; }}")
        report = self.report()
        run = worker["web_project"]
        req = dict(action="backupPlan", path=str(self.site), revision=report["revision"])
        plan = run(req)
        self.assertEqual(plan["root"], str(base / "releases/v1"))
        self.assertIsNone(worker["release_inventory"](worker["site_layout"](self.site.read_text())))
        current.unlink()
        current.symlink_to("releases/v2")
        with self.assertRaisesRegex(SystemExit, "SITE_CHANGED"):
            run(dict(req, action="backup", parts=["files"], backupStamp=plan["stamp"]))

    def test_backup_rejects_broad_or_aliased_root(self):
        base = self.site.parent.parent / "www"
        base.mkdir()
        (base / "link").symlink_to(self.site.parent)
        homes = self.site.parent.parent / "home"
        (homes / "dev/.ssh").mkdir(parents=True)
        with patch.dict(worker, WWW=(base,), HOMES=homes):
            for folder, issue in ((base, "protected"), (base / "link", "linkedRoot"), (Path("/"), "protected"),
                                  (homes / "dev", "protected"), (homes / "dev/.ssh", "protected"),
                                  (Path("/etc"), "protected"), (base / "missing", "missingRoot"),
                                  (base / "../www", "protected"), (worker["VERSION_HOME"].parent, "protected")):
                self.site.write_text("server { server_name shop.example.org; root " + str(folder) + "; }\n")
                req = dict(action="backupPlan", path=str(self.site), revision=self.report()["revision"])
                plan = worker["web_project"](req)
                self.assertIsNone(plan["root"])
                self.assertEqual(plan["rootIssue"], issue)
                self.assertIn(str(self.site), plan["configs"])
                with self.assertRaises(SystemExit):
                    worker["web_project"](dict(req, action="backup", backupStamp=plan["stamp"], parts=["files"]))

    def test_backup_explains_unresolved_and_unreadable_roots(self):
        def plan(text):
            self.site.write_text("server { server_name shop.example.org; " + text + " }")
            return worker["web_project"](dict(action="backupPlan", path=str(self.site), revision=self.report()["revision"]))

        for text in ("root /apps/$host;", "root /first; root /other;"):
            self.assertEqual(plan(text)["rootIssue"], "noRoot")
        project = self.site.parent.parent / "custom"
        project.mkdir()
        with patch.object(os, "access", return_value=False):
            result = plan(f"root {project};")
            self.assertIsNone(result["root"])
            self.assertEqual(result["rootIssue"], "access")
            self.assertEqual(result["configs"], [str(self.site)])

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

    def test_folder_requires_exact_preview_and_excludes_shared_roots_and_mounts(self):
        base = self.site.parent.parent
        home = base / "home/dev/www"
        project = home / "app"
        project.mkdir(parents=True)
        other = self.site.with_name("disabled.conf")
        args = dict(path=str(self.site), enabled=False)
        def plan():
            return worker["web_project"](dict(args, action="prepareDelete"))
        def point_to(root):
            self.site.write_text("server { server_name shop.example.org; root " + str(root) + "; }")
        with patch.dict(worker, HOMES=base/"home", contains_mount=lambda p: False):
            point_to(home)
            self.assertEqual(plan()["items"][0]["reason"], "folder")
            point_to(project)
            with patch.dict(worker, contains_mount=lambda p: True):
                self.assertEqual(plan()["items"][0]["reason"], "mount")
            other.write_text("server { server_name other.example.org; root /srv/$server_name/public; "
                             "location /assets { alias /usr/share/assets/$1; } }")
            self.assertIn("revision", plan()["items"][0])
            other.write_text("server { server_name other.example.org; root " + str(home) + "/${server_name}/public; }")
            self.assertIn("revision", plan()["items"][0])
            other.write_text("server { server_name other.example.org; root " + str(home) + "/${host}/public; }")
            self.assertEqual(plan()["items"][0]["reason"], "dynamicRoot")
            other.write_bytes(b"bad\0config")
            blocked = plan()["items"][0]
            self.assertEqual((blocked["reason"], blocked["source"]), ("configScan", str(other)))
            other.write_text("server { server_name other.example.org; root " + str(home) + "/$host; }")
            blocked = plan()["items"][0]
            self.assertEqual((blocked["reason"], blocked["source"]), ("dynamicRoot", str(other)))
            other.write_text("server { server_name another.example.org; alias " + str(project / "uploads") + "; }")
            self.assertEqual(plan()["items"][0]["reason"], "shared")
            other.unlink()
            result = plan()
            remove = dict(args, action="delete", revision=result["revision"],
                          cleanup={"files":result["items"][0]["revision"]})
            for bad in [remove, dict(remove, confirmation="another.example.org"),
                        dict(remove, cleanup={"files":str(home)}, confirmation="shop.example.org"),
                        dict(remove, cleanup={"user":"dev"})]:
                with self.assertRaisesRegex(SystemExit, "DELETE_CHANGED"):
                    worker["web_project"](bad)
            project.rename(home/"old")
            project.mkdir()
            with self.assertRaisesRegex(SystemExit, "DELETE_CHANGED"):
                worker["web_project"](dict(remove, confirmation="shop.example.org"))
            project.rmdir()
            project.symlink_to(home/"old")
            self.assertEqual(plan()["items"][0]["reason"], "linkedRoot")
            self.assertTrue(self.site.exists() and (home/"old").exists())

    def test_folder_checks_every_server_local_set_and_reports_the_reference_line(self):
        project = Path("/var/www/shop.example.org")
        src = self.site.with_name("admin.conf")
        text = """server {
    set $base /usr/share/admin;
    root $base;
    if ($host = "staff.example.org") { set $base /srv/staff; }
}
server {
    set $base '/srv/assets';
    location /static/ { alias "${base}/images/"; }
}"""
        def conflict(config):
            return worker["References"]([(src, config)]).folder_conflict(project)
        self.assertIsNone(conflict(text))
        for path, line in (("/usr/share/admin", 3), ("/srv/staff", 3), ("/srv/assets", 8)):
            self.assertEqual(conflict(text.replace(path, str(project))),
                             dict(reason="shared", source=src, line=line))
        self.assertEqual(conflict(text.replace("set $base /usr/share/admin;", ""))["reason"], "dynamicRoot")
        self.assertEqual(conflict(text.replace("/srv/staff", "$unknown"))["reason"], "dynamicRoot")
        # A newly included vhost in nginx -T must also block the final removal check.
        resources = worker["SimpleNamespace"](root=project, workers=set())
        with patch.dict(worker, checked=Mock(return_value=Mock(stdout=text.replace("/srv/staff", str(project)).encode()))):
            with self.assertRaisesRegex(SystemExit, "DELETE_CHANGED"):
                worker["validate_remaining"](resources, {"files"})

    def test_database_link_shared_or_changed_and_partial_cleanup(self):
        domains = ["shop.example.org"]
        db = dict(engine="mysql", name="shop_db")
        second = self.site.with_name("second.conf")
        worker["save_link"](self.site, domains, db, None)
        worker["save_link"](second, ["other.example.org"], db, None)
        args = dict(path=str(self.site), enabled=False)
        def plan():
            return worker["web_project"](dict(args, action="prepareDelete"))
        with patch.dict(worker, database_identity=lambda row: 1, db_run=Mock(side_effect=SystemExit("VM_CONFIG_DB")),
                        checked=Mock()):
            self.assertEqual(plan()["items"][0]["reason"], "shared")
            self.assertNotIn("dbUser", {r["id"] for r in plan()["items"]})
            worker["site_record"](second, ["other.example.org"]).unlink()
            preview = plan()
            remove = dict(args, action="delete", revision=preview["revision"], confirmation=domains[0],
                          cleanup={"database": preview["items"][0]["revision"]})
            with patch.dict(worker, database_identity=lambda row: 2):
                with self.assertRaisesRegex(SystemExit, "DELETE_CHANGED"):
                    worker["web_project"](remove)
            self.assertTrue(self.site.exists())
            worker["db_run"].assert_not_called()
            with patch.dict(worker, database_command=lambda row: ["mysql"]):
                self.assertEqual(worker["web_project"](remove), {"incomplete":["database"]})
            self.assertFalse(self.site.exists())
            self.assertIsNone(worker["linked_database"](self.site, domains))
            self.assertEqual(len(list(worker["VERSION_HOME"].glob("*.version"))), 1)

    def test_database_user_rechecked_even_when_the_second_site_is_disabled_or_uses_a_different_database(self):
        domain, other_domain = ["shop.example.org"], ["other.example.org"]
        second = self.site.with_name("disabled.conf")
        db = dict(engine="mysql", name="shop_db", user="shop_user")
        worker["save_link"](self.site, domain, db, None)
        args = dict(path=str(self.site), enabled=False)
        def plan():
            return worker["web_project"](dict(args, action="prepareDelete"))
        def login():
            return next(item for item in plan()["items"] if item["id"] == "dbUser")
        def other(row):
            file = worker["site_record"](second, other_domain)
            file.unlink(missing_ok=True)
            worker["save_link"](second, other_domain, row, None)
        identity = dict(identity=12, needsDatabase=False)
        with patch.dict(worker, database_identity=lambda row: 1, mysql_login=lambda row: (None, identity),
                        drop_site_database=Mock(side_effect=SystemExit("VM_CONFIG_DB")), drop_site_login=Mock(),
                        checked=Mock()):
            preview = plan()
            keys = {r["id"]:r["revision"] for r in preview["items"] if r["id"] in ("database", "dbUser")}
            remove = dict(args, action="delete", revision=preview["revision"], confirmation=domain[0], cleanup=keys)
            other(dict(db, name="other_database"))
            self.assertEqual(login()["reason"], "sharedLogin")
            with self.assertRaisesRegex(SystemExit, "DELETE_CHANGED"):
                worker["web_project"](remove)
            self.assertTrue(self.site.exists())
            other(dict(db, user=None))
            self.assertEqual(login()["reason"], "unknownLogin")
            other(dict(db, engine="postgres"))
            self.assertEqual(login()["revision"], keys["dbUser"])
            with patch.dict(worker, mysql_login=lambda row: (None, dict(identity=13, needsDatabase=False))):
                with self.assertRaisesRegex(SystemExit, "DELETE_CHANGED"):
                    worker["web_project"](remove)
            self.assertEqual(worker["web_project"](remove), {"incomplete":["database", "dbUser"]})
            worker["drop_site_login"].assert_not_called()

    def test_protected_database_users_cannot_be_selected(self):
        for check, user in [("mysql_login", "root"), ("mysql_login", "mysql.sys"),
                            ("postgres_login", "postgres"), ("postgres_login", "pg_monitor")]:
            self.assertEqual(worker[check](dict(user=user, name="shop_db")), ("protectedLogin", None))

    def test_wildcard_and_unrelated_certificate_names_are_protected(self):
        self.site.write_text("server { server_name shop.example.org; "
                             "ssl_certificate /etc/letsencrypt/live/example.org/fullchain.pem; "
                             "ssl_certificate_key /etc/letsencrypt/live/example.org/privkey.pem; }")
        for names in ["*.example.org", "shop.example.org other.example.org"]:
            with patch.dict(worker, certificate_identity=lambda _: dict(domains=names)):
                plan = worker["web_project"](dict(path=str(self.site), action="prepareDelete", enabled=False))
                self.assertEqual(plan["items"], [dict(id="certificate", target="/etc/letsencrypt/live/example.org/fullchain.pem",
                                                       reason="shared")])

    def test_systemd_timer_and_queue_are_independent_and_rollback_restores_units(self):
        base = self.site.parent.parent
        units = base / "units"
        units.mkdir()
        root = base / "project"
        (root / "public").mkdir(parents=True)
        self.site.write_text(self.text.replace("server {", "server { root " + str(root / "public") + ";"))
        plan = worker["SimpleNamespace"](domain="shop.example.org", root=root, user="www-data", version="8.3",
                                         pool_identity=None, kind="laravel", opt={})
        def checked(command, reason, **kwargs):
            if "show" in command:
                path = units / command[4]
                flags = "inactive", "static"
                if "scheduler.service" not in path.name:
                    flags = "active", "enabled"
                return Mock(stdout=f"FragmentPath={path}\nDropInPaths=\nActiveState={flags[0]}\nUnitFileState={flags[1]}\n".encode())
            return Mock(stdout=b"")
        with patch.dict(worker, UNIT_DIR=units, WWW=(base,), SUPERVISOR_DIR=base/"sup", contains_mount=lambda p: False,
                        checked=checked, systemctl=Mock()):
            for path, contents in worker["SiteServices"](plan).files.items():
                path.write_text(contents)
            args = dict(path=str(self.site), enabled=False)
            def selection():
                preview = worker["web_project"](dict(args, action="prepareDelete"))
                items = {item["id"]:item for item in preview["items"]}
                self.assertTrue(items["queue"].get("revision"))
                return dict(args, action="delete", revision=preview["revision"],
                            cleanup={"scheduler":items["scheduler"]["revision"]})
            remove = selection()
            worker["systemctl"].side_effect = [None, None, SystemExit("VM_CONFIG_SERVICE"), None, None, None]
            with self.assertRaisesRegex(SystemExit, "VM_CONFIG_SERVICE"):
                worker["web_project"](remove)
            self.assertTrue(self.site.exists())
            self.assertEqual(len(list(units.iterdir())), 3)
            worker["systemctl"].assert_any_call("enable", "vaultmonitor-shop.example.org-scheduler.timer")
            worker["systemctl"].side_effect = None
            worker["web_project"](selection())
            self.assertEqual([p.name for p in units.iterdir()], ["vaultmonitor-shop.example.org-queue.service"])
            self.assertTrue(root.exists())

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


    def test_dashboard_detects_aliases_but_does_not_make_switching_ambiguous_routes_editable(self):
        self.site.write_text(self.text.replace("shop.example.org", "shop.example.org alias.example.org"))
        req = dict(action="sites", paths=[str(self.site)])
        target = dict(endpoint="unix:/run/php/php8.3.sock", name="shop", version="8.3")
        with patch.dict(worker, php_targets=lambda: [target], check_site=Mock()):
            summary = worker["web_project"](req)[str(self.site)]["summary"]
            self.assertEqual(summary["pool"], target)
            self.assertEqual(summary["domains"], ["shop.example.org", "alias.example.org"])
            self.assertIsNone(self.report()["endpoint"])
            worker["web_project"](dict(req, probe=True))
            worker["check_site"].assert_not_called()
            (self.enabled/"shop.conf").symlink_to(self.site)
            worker["web_project"](req)
            worker["check_site"].assert_not_called()
            worker["web_project"](dict(req, probe=True))
            worker["check_site"].assert_called_once()
            self.assertEqual(worker["check_site"].call_args[0][0]["port"], 80)
        self.assertFalse((self.site.parent.parent/"sites").exists())

    def test_site_discovery_resolves_set_paths_and_repeated_pool_references_for_display_only(self):
        text = """server {
    server_name shop.example.org;
    set $base "/home/example/web/site";
    root ${base}/public;
    set $php_sock unix:/run/php/app.sock;
    location /static/ { root /srv/assets; }
    location /first { fastcgi_pass $php_sock; }
    location /second { fastcgi_pass ${php_sock}; }
}
server { server_name shop.example.org; set $php_sock unix:/run/php/other.sock; return 301 https://$host; }"""
        self.site.write_text(text)
        pool = dict(name="app", version="8.5", endpoint="unix:/run/php/app.sock")
        with patch.dict(worker, php_targets=lambda: [pool]):
            report = self.report()
            summary = worker["web_project"](dict(action="sites", paths=[str(self.site)]))[str(self.site)]["summary"]
            self.assertEqual(summary, report["summary"])
            self.assertEqual(summary["pool"], pool)
            self.assertEqual(summary["root"], "/home/example/web/site/public")
            self.assertEqual(report["root"], summary["root"])
            self.assertIsNone(report["endpoint"])
            with self.assertRaisesRegex(SystemExit, "VM_CONFIG_SITE"):
                worker["web_project"](dict(action="switch", path=str(self.site), revision=report["revision"]))
            self.assertEqual(self.site.read_text(), text)
            altered = text.replace("root /srv/assets;", "set $base /srv/staff; set $php_sock unix:/run/php/other.sock;")
            self.site.write_text(altered)
            report = self.report()
            self.assertIsNone(report["summary"]["pool"])
            self.assertIsNone(report["root"])
            self.site.write_text(text.replace("set $php_sock unix:/run/php/app.sock;", ""))
            self.assertIsNone(self.report()["summary"]["pool"])

    def test_dashboard_uses_only_regular_files_and_fixed_loopback_ports(self):
        link = self.site.with_name("link")
        link.symlink_to(self.site)
        binary = self.site.with_name("invalid")
        binary.write_bytes(b"\xff")
        self.site.write_text("server { listen 192.0.2.14:8080; server_name shop.example.org; "
                             "location / { proxy_pass http://name:secret@upstream:8000; } }")
        req = dict(action="sites", paths=[str(self.site), str(link), str(binary), "/etc/passwd"], probe=True)
        (self.enabled/"shop").symlink_to(self.site)
        with patch.dict(worker, check_site=Mock()):
            rows = worker["web_project"](req)
            self.assertEqual(list(rows), [str(self.site)])
            self.assertEqual(rows[str(self.site)]["summary"]["runtime"], "proxy")
            self.assertNotIn("secret", str(rows))
            worker["check_site"].assert_not_called()

    def test_only_unique_local_proxy_port_matches_a_container(self):
        body = "server { server_name api.example.org; location / { proxy_pass http://127.0.0.1:8080; } }"
        self.site.write_text(body)
        bindings = ("app\t0.0.0.0:8080->80/tcp, [::]:8080->80/tcp, 127.0.0.1:8123->9000/tcp\n"
                    "other\t192.0.2.10:8111->8080/tcp, 127.0.0.1:8082->53/udp, 80/tcp\n"
                    "duplicate\t127.0.0.1:8123->8000/tcp\n")
        worker["local_containers"].cache_clear()
        self.addCleanup(worker["local_containers"].cache_clear)
        with patch.object(Path, "is_socket", return_value=True), patch.dict(worker, nginx_features=lambda: {},
                CERTS=self.enabled, NODE_BINARY=self.enabled), patch.object(worker["subprocess"], "run",
                return_value=Mock(returncode=0, stdout=bindings)):
            self.assertEqual(worker["wizard_catalog"]()["ports"], [dict(name="app", port=8080)])
            self.assertEqual(self.report()["summary"]["container"], "app")
            self.site.write_text(body.replace("127.0.0.1", "192.0.2.10"))
            self.assertNotIn("container", self.report()["summary"])
        self.site.write_text(body)
        with patch.dict(worker, local_containers=lambda: {8080: {"one", "two"}}):
            self.assertEqual(self.report()["summary"]["runtime"], "proxy")
            self.assertNotIn("container", self.report()["summary"])
        routes = body.replace("location /", "location /api { proxy_pass http://127.0.0.1:8080/api/; } location /")
        with patch.dict(worker, local_containers=lambda: {8080: {"app"}}):
            self.site.write_text(routes)
            self.assertEqual(self.report()["summary"]["container"], "app")
            self.assertIsNone(worker["site_layout"](routes)["proxyPort"])
            for other in ("127.0.0.1:8081", "upstream", "$backend"):
                self.site.write_text(routes.replace("127.0.0.1:8080", other, 1))
                self.assertNotIn("container", self.report()["summary"])

    def test_dashboard_counts_last_minute_and_redacts_query_strings(self):
        self.site.write_text(self.text.replace("server {", f"server {{ access_log {self.log} combined;"))
        def entry(second, code=200, request="GET /checkout?token=hidden", ua="agent"):
            return f'127.0.0.1 - - [10/Jun/2026:08:{second} +0300] "{request} HTTP/1.1" {code} 123 "-" "{ua}"\n'
        self.log.write_text(entry("00:00") + entry("00:01", 404) + entry("00:55", 503) +
                            entry("00:56", request="HEAD /", ua="VaultMonitor/Health"))
        now = worker["request_time"](b"10/Jun/2026:05:01:00 +0000")
        with patch.object(worker["time"], "time", return_value=now):
            rows = worker["web_project"](dict(action="sites", paths=[str(self.site)]))
            stats = rows[str(self.site)]["statistics"]
            self.assertEqual(stats["minutes"][-2:], [1, 2])
            self.assertEqual(stats["counts"], [0, 1, 0, 1, 1])
            self.assertEqual(stats["bytes"], 369)
            self.assertIsNone(stats["events"])
            report = worker["web_project"](dict(action="report", path=str(self.site), events=True))
            self.assertNotIn("hidden", str(report))
            self.assertNotIn("127.0.0.1", str(report))
            self.assertEqual(report["statistics"]["events"][0]["request"], "GET /checkout")
            self.log.write_text(entry("00:55") * 2010)
            rows = worker["web_project"](dict(action="sites", paths=[str(self.site)]))
            stats = rows[str(self.site)]["statistics"]
            self.assertEqual(stats["minutes"][-1], 2000)
            self.assertTrue(stats["partialMinute"])
            (self.enabled / "another").write_text(self.site.read_text())
            rows = worker["web_project"](dict(action="sites", paths=[str(self.site)]))
            self.assertEqual(rows[str(self.site)]["statistics"]["issue"], "shared")

    def test_optional_private_database_link_is_revision_checked(self):
        req = dict(action="database", path=str(self.site), revision=self.report()["revision"])
        db = dict(engine="mysql", name="shop", user="store", password="never-store-this")
        worker["web_project"](dict(req, binding=db))
        [file] = (self.site.parent.parent/"sites").glob("*.json")
        self.assertNotIn(db["password"], file.read_text())
        self.assertFalse(file.stat().st_mode & 0o077)
        self.assertFalse(file.parent.stat().st_mode & 0o077)
        self.assertEqual(self.site.read_text(), self.text)
        report = self.report()
        self.assertEqual(report["database"]["name"], "shop")
        with self.assertRaisesRegex(SystemExit, "CHANGED"):
            worker["web_project"](req)
        req.update(linkRevision=report["database"]["revision"])
        self.site.write_text(self.text.replace("shop.example.org", "other.example.org"))
        self.assertIsNone(self.report()["database"])
        with self.assertRaisesRegex(SystemExit, "CHANGED"):
            worker["web_project"](req)
        self.site.write_text(self.text)
        req.update(revision=self.report()["revision"])
        worker["web_project"](req)
        self.assertFalse(file.exists())
        self.assertIsNone(self.report()["database"])
        file.symlink_to(self.site)
        self.assertTrue(self.report()["metadataError"])
        self.assertEqual(self.site.read_text(), self.text)

    def test_untrusted_or_unreadable_metadata_never_hides_the_site(self):
        req = dict(action="database", path=str(self.site), revision=self.report()["revision"])
        with self.assertRaisesRegex(SystemExit, "DB"):
            worker["web_project"](dict(req, binding=dict(engine="postgres", name="name; unsafe")))
        file = worker["site_record"](self.site, ["shop.example.org"])
        file.write_text("broken")
        file.chmod(0o600)
        report = self.report()
        self.assertTrue(report["metadataError"])
        self.assertEqual(report["domains"], ["shop.example.org"])

    def test_custom_template_resource_selection_and_preview_revision(self):
        root = self.site.parent.parent
        directory = root / "demo"
        (worker["PHP_ROOT"] / "8.4/fpm/pool.d").mkdir(parents=True)
        config = self.site.with_name("demo.example.org.conf")
        text = """# {{domain}} {{php_version}}
server {
    server_name {{server_names}};
    root {{root}}/public;
    ssl_certificate {{ssl_certificate}};
    ssl_certificate_key {{ssl_certificate_key}};
    ssl_trusted_certificate {{ssl_trusted_certificate}};
    auth_basic_user_file {{auth_file}};
    location ^~ /.well-known/acme-challenge/ { root {{acme_root}}; }
    location / { try_files $uri $uri/ /index.php?$query_string; }
    location = /index.php { fastcgi_pass {{php_endpoint}}; fastcgi_read_timeout {{seconds}}s; }
}
"""
        metadata = dict(schemaVersion=1, parameters=[dict(key="seconds", type="integer", min=1, max=900)])
        template = dict(metadata=metadata, source=text, values=dict(seconds="90"))
        opts = dict(kind="customTemplate", template=template, basicUser="demo", poolVersion="8.4",
                    poolName="demo", aliases=["www.demo.example.org"])
        req = dict(action="preview", domain="demo.example.org", path=str(config), root=str(directory),
                   options=opts, tls=True, terms=True, email="dev@example.org")
        with patch.dict(worker, WWW=(root,), AUTH_DIR=root/"auth", CERTS=root/"certs"), patch("shutil.which", return_value="certbot"):
            review = worker["web_project"](req)
            self.assertEqual(len(review["files"]), 2)
            result = review["files"][0]["text"]
            for value in ["# demo.example.org 8.4", "server_name demo.example.org www.demo.example.org;",
                          f"root {directory}/public;", "fastcgi_pass unix:/run/php/vm-8.4-demo.sock;",
                          f"ssl_certificate {root}/certs/demo.example.org/fullchain.pem;",
                          f"ssl_trusted_certificate {root}/certs/demo.example.org/chain.pem;",
                          f"auth_basic_user_file {root}/auth/demo.example.org;", "fastcgi_read_timeout 90s;",
                          "try_files $uri $uri/ /index.php?$query_string;", "root /var/www/vm-acme-demo.example.org;"]:
                self.assertIn(value, result)
            self.assertNotIn("{{", result)
            self.assertNotIn("listen", result)
            self.assertFalse(directory.exists() or config.exists())
            temporary = worker["render_site"](worker["SitePlan"](req, config), challenge_only=True)
            self.assertIn("location ^~ /.well-known/acme-challenge/", temporary)
            self.assertNotIn("fastcgi", temporary)
            metadata["parameters"][0]["min"] = 2
            with self.assertRaisesRegex(SystemExit, "SITE_CHANGED"):
                worker["web_project"](dict(req, action="create", previewRevision=review["revision"]))
            template["source"] = text.replace("{{acme_root}}", "/srv/acme")
            with self.assertRaisesRegex(SystemExit, "TEMPLATE"):
                worker["web_project"](req)
            opts["certificate"] = "production"
            with patch.dict(worker, check_certificate=Mock()):
                selected = worker["web_project"](req)["files"][0]["text"]
                self.assertIn("production/privkey.pem", selected)
                self.assertIn("production/chain.pem", selected)

    def test_custom_template_rejects_bad_inputs_and_unrequested_resources(self):
        source = "server { server_name {{domain}}; # {{option}}\n}"
        field = dict(key="option", type="string")
        template = dict(metadata=dict(schemaVersion=1, parameters=[field]), source=source, values=dict(option="ok"))
        opts = dict(kind="customTemplate", template=template)
        req = dict(action="preview", domain="demo.example.org", path=str(self.site.with_name("demo.example.org.conf")),
                   options=opts, tls=False)
        run = worker["web_project"]
        for kind, good, bad in [("port", "1", "65536"), ("string", "ok", "a;return"),
                                ("list", "on", "other"), ("integer", "-42", "1.2"), ("ip", "::1", "127.1"),
                                ("path", "/srv/demo", "/srv/../etc"), ("domain", "foo.local", "foo"),
                                ("url", "http://localhost:3000/api", "https://a:b@host")]:
            field.update(type=kind, choices=["on", "off"])
            template["values"]["option"] = good
            self.assertIn("# " + good, run(req)["files"][0]["text"])
            for invalid in [bad, "", "a\nb", "{{domain}}", "$host", "a b", None]:
                template["values"]["option"] = invalid
                with self.subTest(kind=kind, invalid=invalid), self.assertRaises(SystemExit):
                    run(req)
        field.update(type="string")
        template["values"]["option"] = "ok"
        for extra in [dict(aliases=["alias.local"]), dict(basicUser="demo"), dict(poolVersion="8.4"),
                      dict(systemUser="demo")]:
            with self.assertRaises(SystemExit):
                run(dict(req, options=dict(opts, **extra)))
        for suffix in ["{{undeclared}}", "{{bad key}}", "{{incomplete", "{{{domain}}}", "{{root}}",
                       "{{ssl_certificate_key}}", "{{ssl_trusted_certificate}}"]:
            template["source"] = source + suffix
            with self.assertRaisesRegex(SystemExit, "TEMPLATE"):
                run(req)
        template["source"] = source.replace("{{domain}}", "another.example.org")
        with self.assertRaisesRegex(SystemExit, "TEMPLATE_NAMES"):
            run(req)

    def test_service_previews_and_docker_binding_are_read_only(self):
        root = self.site.parent.parent
        project = root / "app"
        (project / "public").mkdir(parents=True)
        (project / "public/index.php").touch()
        (project / "artisan").touch()
        (project / "server.js").touch()
        (root / "php8.4").touch()
        (worker["PHP_ROOT"] / "8.4/fpm/pool.d").mkdir(parents=True)
        config = self.site.with_name("demo.example.org.conf")
        args = dict(action="preview", domain="demo.example.org", path=str(config), root=str(project), tls=False)
        def preview(**options):
            return worker["web_project"](dict(args, options=options))["files"]
        with patch.dict(worker, WWW=(root,), NODE_BINARY=root/"php8.4", PHP_BIN=root,
                        UNIT_DIR=root, SUPERVISOR_DIR=root, local_containers=lambda: {8123: {"running"}}):
            laravel = preview(kind="laravel", poolVersion="8.4", poolName="demo")
            self.assertIn(f"root {project}/public;", laravel[0]["text"])
            self.assertIn("artisan queue:work", laravel[2]["text"])
            self.assertIn("artisan schedule:run", laravel[3]["text"])
            self.assertIn("OnCalendar=", laravel[4]["text"])
            node = preview(kind="node", port=3500, entry="server.js")
            self.assertIn("proxy_pass http://127.0.0.1:3500;", node[0]["text"])
            self.assertIn("PORT=3500", node[1]["text"])
            self.assertIn("User=www-data", node[1]["text"])
            with patch("shutil.which", return_value=None):
                disabled = preview(kind="laravel", poolVersion="8.4", poolName="demo",
                                   queue=False, scheduler=False, processManager="supervisor")
                self.assertEqual(len(disabled), 2)
                with self.assertRaisesRegex(SystemExit, "VM_CONFIG_SUPERVISOR"):
                    preview(kind="node", port=3500, entry="server.js", processManager="supervisor")
            with self.assertRaisesRegex(SystemExit, "VM_CONFIG_SERVICE"):
                preview(kind="node", port=3500, entry="server.js", processManager="other")
            with patch.dict(worker, supervisor_running=lambda: True), patch("shutil.which", return_value="supervisorctl"):
                scheduler = preview(kind="laravel", poolVersion="8.4", poolName="demo",
                                    queue=False, scheduler=True, processManager="supervisor")
                self.assertEqual(len(scheduler), 3)
                self.assertIn("artisan schedule:work", scheduler[-1]["text"])
                self.assertNotIn("queue:work", scheduler[-1]["text"])
                self.assertFalse(Path(scheduler[-1]["path"]).exists())
                # Leaving a systemd timer in place would run both schedulers.
                Path(laravel[4]["path"]).touch()
                with self.assertRaisesRegex(SystemExit, "VM_CONFIG_SERVICE"):
                    preview(kind="laravel", poolVersion="8.4", poolName="demo", processManager="supervisor")
                Path(laravel[4]["path"]).unlink()
            docker = preview(kind="docker", container="running", port=8123)
            self.assertIn("proxy_pass http://127.0.0.1:8123;", docker[0]["text"])
            with self.assertRaisesRegex(SystemExit, "VM_CONFIG_UPSTREAM"):
                preview(kind="docker", container="stale", port=8123)
            self.assertFalse(any(Path(f["path"]).exists() for f in laravel + node))

    def test_new_laravel_preview_requires_an_empty_folder_and_never_installs(self):
        root = self.site.parent.parent
        folder = root / "blank"
        (root / "php8.2").touch()
        (worker["PHP_ROOT"] / "8.2/fpm/pool.d").mkdir(parents=True)
        config = self.site.with_name("blank.example.org.conf")
        options = dict(kind="laravel", poolVersion="8.2", poolName="blank")
        args = dict(action="preview", domain="blank.example.org", path=str(config),
                    root=str(folder), tls=False, options=options)
        modules = b"ctype\ncurl\ndom\nfileinfo\nfilter\nhash\nmbstring\nopenssl\npcre\npdo\nsession\ntokenizer\nxml\nzip\n"
        check = Mock(return_value=Mock(stdout=modules))
        with patch.dict(worker, WWW=(root,), PHP_BIN=root, UNIT_DIR=root, checked=check), \
                patch("shutil.which", return_value=None) as which:
            with self.assertRaisesRegex(SystemExit, "VM_CONFIG_LARAVEL_INDEX"):
                worker["web_project"](args)
            options["installLaravel"] = True
            with self.assertRaisesRegex(SystemExit, "VM_CONFIG_COMPOSER"):
                worker["web_project"](args)
            which.return_value = "/usr/bin/composer"
            with self.assertRaisesRegex(SystemExit, "VM_CONFIG_LARAVEL_MODULES:pdo_sqlite"):
                worker["web_project"](args)
            check.return_value.stdout += b"pdo_sqlite\n"
            preview = worker["web_project"](args)
            self.assertEqual(preview["laravelVersion"], 12)
            self.assertIn("artisan queue:work", preview["files"][2]["text"])
            self.assertTrue(all(call.args[0][-1] == "-m" for call in check.call_args_list))
            self.assertFalse(folder.exists() or config.exists())
            with self.assertRaisesRegex(SystemExit, "VM_CONFIG_LARAVEL_DB"):
                worker["web_project"](dict(args, database="mysql", dbName="app"))
            folder.mkdir()
            (folder / ".env").write_text("keep")
            with self.assertRaisesRegex(SystemExit, "VM_CONFIG_LARAVEL_FOLDER"):
                worker["web_project"](args)
            self.assertEqual((folder / ".env").read_text(), "keep")
            for kind in ("php", "symfony", "static"):
                with self.assertRaisesRegex(SystemExit, "VM_CONFIG_SITE"):
                    worker["web_project"](dict(args, options=dict(options, kind=kind)))

    def test_existing_laravel_pool_cannot_change_identity_after_preview(self):
        project = self.site.parent.parent / "app"
        (project / "public").mkdir(parents=True)
        (project / "public/index.php").touch()
        config = self.site.with_name("app.example.org.conf")
        target = dict(version="8.4", name="dev", endpoint="unix:/run/php/dev.sock", live=True)
        args = dict(domain="app.example.org", path=str(config), root=str(project), tls=False, target=target,
                    options=dict(kind="laravel", queue=False, scheduler=False))
        account = Mock(pw_name="dev", pw_uid=1001, pw_gid=1001)
        dump = Mock(stdout=b"", stderr=b"NOTICE: [dev]\nNOTICE: user = dev\nNOTICE: listen = /run/php/dev.sock\n")
        with patch.dict(worker, WWW=(project.parent,), php_targets=lambda _: [target],
                        checked=Mock(return_value=dump), pwd=Mock(getpwnam=Mock(return_value=account))):
            preview = worker["web_project"](dict(args, action="preview"))
            self.assertEqual(preview["poolUser"], "dev")
            account.pw_uid = 1002
            with self.assertRaisesRegex(SystemExit, "VM_CONFIG_SITE_CHANGED"):
                worker["web_project"](dict(args, action="create", previewRevision=preview["revision"]))
            account.pw_uid = 0
            with self.assertRaisesRegex(SystemExit, "VM_CONFIG_POOL_ACCOUNT"):
                worker["web_project"](dict(args, action="preview"))
        self.assertFalse(config.exists() or (project / "storage").exists())

    def test_host_options_reject_invalid_addresses_names_and_directives(self):
        validate = worker["validate_options"]
        for options in [dict(aliases=["example.org;"]), dict(aliases=["shop.example.org"]),
                        dict(kind="proxy", destination="http://upstream;"), dict(kind="proxy", destination="http://u:p@server"),
                        dict(kind="redirect", destination="https://shop.example.org"), dict(allow=["192.0.2.1/24"]),
                        dict(kind="node", port=8080, entry="../app.js"), dict(basicUser="bad:name"),
                        dict(systemUser="root"), dict(uploadMB=0), dict(timeout=3601)]:
            with self.subTest(options=options), self.assertRaises(SystemExit):
                validate(dict(domain="shop.example.org", options=options, tls=False))

    def test_home_site_is_limited_to_www_and_preserves_existing_files(self):
        homes = self.site.parent.parent / "home"
        www = homes / "dev/www"
        www.mkdir(parents=True)
        index = www / "index.html"
        index.write_text("existing site")
        (www / "link").symlink_to(self.site.parent)
        config = self.site.with_name("dev.example.org.conf")
        args = dict(action="create", domain="dev.example.org", path=str(config), tls=False)
        with patch.dict(worker, HOMES=homes, checked=Mock(return_value=Mock(stdout=b"")), nginx_check=lambda _: True):
            for path in ["dev", "dev/.ssh", "missing/www", "dev/www-old", "dev/www/.git", "dev/www/../private", "dev/www/link/sub"]:
                with self.subTest(path=path), self.assertRaisesRegex(SystemExit, "VM_CONFIG_(ROOT|INVALID)"):
                    worker["web_project"](dict(args, root=str(homes / path)))
            self.assertFalse((homes / "missing").exists())
            self.assertFalse((self.site.parent / "sub").exists())
            worker["web_project"](dict(args, root=str(www)))
            self.assertIn(f"root {www};", config.read_text())
            self.assertEqual(index.read_text(), "existing site")

    def test_release_switch_requires_prepared_directories_and_live_link(self):
        homes = self.site.parent.parent / "home"
        project = homes / "dev/www/shop"
        releases = project / "releases"
        current = project / "current"
        for name in ("v1", "v2"):
            (releases / name / "public").mkdir(parents=True)
        (releases / "private").mkdir()
        (releases / "other").symlink_to(releases / "v1")
        current.symlink_to("releases/v1")
        self.site.write_text(self.text.replace("server {", f"server {{ root {current}/public;"))
        with patch.dict(worker, HOMES=homes):
            report = worker["web_project"](dict(action="report", path=str(self.site), releases=True))
            versions = report["releases"]
            self.assertEqual([item["name"] for item in versions["choices"]], ["v2", "v1"])
            req = dict(action="release", revision=report["revision"], path=str(self.site),
                       linkRevision=versions["revision"], release=versions["choices"][0])
            with self.assertRaisesRegex(SystemExit, "SITE_CHANGED"):
                worker["web_project"](dict(req, release=dict(name="../private", revision="unknown")))
            worker["web_project"](req)
            self.assertEqual(current.resolve(), releases / "v2")
            with self.assertRaisesRegex(SystemExit, "SITE_CHANGED"):
                worker["web_project"](req)
            report = worker["web_project"](dict(action="report", path=str(self.site), releases=True))
            versions = report["releases"]
            self.assertEqual(versions["active"], "v2")
            (releases / "v1" / "public" / "changed").touch()
            with self.assertRaisesRegex(SystemExit, "SITE_CHANGED"):
                worker["web_project"](dict(req, linkRevision=versions["revision"], release=versions["choices"][1]))
            self.assertEqual(current.resolve(), releases / "v2")


if __name__ == "__main__":
    unittest.main()
