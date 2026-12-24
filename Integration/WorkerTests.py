"""Exercise the bundled SSH workers with temporary data and a fake Docker Engine."""
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import unittest
from unittest.mock import Mock, patch
import zipfile

ROOT = Path(__file__).resolve().parents[1] / 'VaultMonitor' / 'Features'
DOCKER = ROOT / 'Docker' / 'Scripts'
scope = {'__name__': 'offline'}
exec(compile((DOCKER / 'DockerEngine.py').read_text(), 'DockerEngine.py', 'exec'), scope)
exec(compile((DOCKER / 'ContainerTool.py').read_text(), 'ContainerTool.py', 'exec'), scope)
pulls = []
scope['cli'] = lambda *args: pulls.append(args)
Problem = scope['Problem']


class FakeEngine:
    def __init__(self, fail=False):
        self.fail = fail
        self.actions = []
        self.original = {
            'Name':'/sample', 'Id':'a'*64, 'Image':'sha256:abc',
            'Config':{'Image':'nginx:stable','Hostname':'a'*12,'Env':['FROM_IMAGE=a','KEEP=2'],'Cmd':['default']},
            'State':{'Running':True,'Status':'running'},
            'HostConfig':{'PortBindings':{'80/tcp':[{'HostPort':'8000'}]}, 'RestartPolicy':{'Name':'always'}},
            'Mounts':[{'Type':'volume','Name':'keep','Destination':'/srv','RW':True}],
            'NetworkSettings':{'Networks':{'private':{'Aliases':['web'], 'IPAddress':'192.0.2.3'}}}
        }

    def inspect(self, cid):
        return self.original

    def request(self, method, path, body=None):
        self.actions.append((method,path))
        if path.startswith('/images/'):
            return {'Config':{'Cmd':['default'], 'Env':['FROM_IMAGE=a']}, 'Id':'sha256:next'}
        if path.startswith('/containers/create'):
            self.new = body
            return {'Id':'new'}
        return {}

    def post(self, cid, operation, data=None):
        self.actions.append((cid,operation))

    def verify(self, cid):
        if self.fail:
            raise Problem('health check failed')


class WorkerTests(unittest.TestCase):
    def setUp(self):
        self.data = {'id':'a'*12,'image':'nginx:stable','name':'sample','pull':True}
        pulls.clear()

    def test_update(self):
        engine = FakeEngine()
        name = scope['replace'](engine, self.data)
        self.assertTrue(name.startswith('sample-vm-old-'))
        self.assertEqual(pulls, [('image','pull','--','nginx:stable')])
        self.assertEqual(engine.new['Env'], ['KEEP=2'])
        self.assertNotIn('Cmd', engine.new)
        self.assertEqual(engine.new['HostConfig']['Mounts'][0]['Source'], 'keep')
        self.assertEqual(engine.new['HostConfig']['PortBindings']['80/tcp'][0]['HostPort'], '8000')
        network = engine.new['NetworkingConfig']['EndpointsConfig']['private']
        self.assertEqual(network, {'Aliases':['web']})
        self.assertIn(('new','start'),engine.actions)

    def test_rollback(self):
        engine = FakeEngine(fail=True)
        with self.assertRaisesRegex(Problem, 'Original container retained'):
            scope['replace'](engine, self.data)
        self.assertIn(('DELETE','/containers/new?force=1&v=0'),engine.actions)
        self.assertIn(('a'*64, 'rename?name=sample'), engine.actions)
        self.assertEqual(engine.actions[-1],('a'*64, 'start'))

    def test_environment(self):
        engine = FakeEngine()
        scope['replace'](engine, dict(self.data,pull=False,env=['A=private=1']))
        self.assertEqual(engine.new['Env'],['A=private=1','FROM_IMAGE'])
        self.assertEqual(engine.new['Image'],'sha256:abc')
        self.assertFalse(pulls)

    def test_unsafe(self):
        engine = FakeEngine()
        engine.original['HostConfig']['AutoRemove'] = True
        with self.assertRaises(Problem):
            scope['replace'](engine,self.data)
        self.assertFalse(pulls)
        self.assertFalse(any(action[0] != 'GET' for action in engine.actions))

    def run_archive(self, folder, mode, names, name, success=True):
        data = dict(folder=str(folder), mode=mode, names=names, output=name)
        result = subprocess.run([sys.executable,'-I','-c',(ROOT/'Files/Scripts/ArchiveTool.py').read_text()],
                                input=json.dumps(data).encode(),capture_output=True,timeout=10)
        self.assertEqual(result.returncode == 0, success, result.stderr)

    def test_archive_roundtrip(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root/'files').mkdir()
            (root/'files'/"test '1'.txt").write_text('пример')
            for mode in ('zip','gzip'):
                self.run_archive(root,mode,['files'],mode)
                self.run_archive(root,'extract',[mode],mode+'-out')
                self.assertEqual((root/(mode+'-out')/'files'/"test '1'.txt").read_text(),'пример')
                self.run_archive(root,'extract',[mode],mode+'-out',False)

    def test_archive_safety(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            with zipfile.ZipFile(root/'zip','w') as archive:
                archive.writestr('../outside','test')
            self.run_archive(root,'extract',['zip'],'unpack',False)
            self.assertFalse((root/'outside').exists())
            with tarfile.open(root/'tar','w') as archive:
                item = tarfile.TarInfo('link')
                item.type = tarfile.SYMTYPE
                item.linkname = '../outside'
                archive.addfile(item)
            self.run_archive(root,'extract',['tar'],'unpack',False)
            self.assertFalse((root/'unpack').exists())


class UsageEngine:
    def __init__(self):
        self.used = False
        self.deletes = []
    def request(self, method, path):
        if method=='DELETE':
            self.deletes.append(path)
            return {}
        if path=='/networks':
            return [dict(Name='bridge',Id='a',Scope='local'),dict(Name='oldnet',Id='b',Scope='local')]
        if path.startswith('/networks/'):
            return dict(Containers={})
        if path.startswith('/system/df?'):
            container = dict(Id='a', Names=['/sample'], State='exited', ImageID='used', SizeRw=1024)
            return dict(ContainerUsage=dict(Items=[container,
                     dict(container, Id='b', Names=['/sample-vm-old-77']),
                     dict(container, Id='c', State='running'),
                     dict(container, Id='d', Labels={'com.docker.compose.project':'web'})]),
                VolumeUsage=dict(Items=[dict(Name='docs', CreatedAt='yesterday', Driver='local',
                                             UsageData=dict(RefCount=int(self.used),Size=100))]),
                ImageUsage=dict(Items=[dict(Id='old',Containers=0,Size=5048,SharedSize=2048),
                                      dict(Id='used',Containers=0,Size=2000,SharedSize=0)]))
        raise AssertionError(path)


class DockerToolTests(unittest.TestCase):
    def setUp(self):
        self.worker = {'__name__':'offline'}
        for name in ('DockerEngine','DockerTools'):
            exec(compile((DOCKER/(name+'.py')).read_text(), name, 'exec'), self.worker)
        self.engine = UsageEngine()
        self.rows = self.worker['candidates'](self.engine)

    def test_health_and_limits(self):
        engine = Mock()
        host = dict(NanoCpus=1000000000,Memory=2**28,MemorySwap=2**29)
        engine.inspect.return_value = dict(HostConfig=host,State={"Health":dict(Status="unhealthy",FailingStreak=2,
            Log=[dict(End=str(i),ExitCode=1,Output="private") for i in range(7)])})
        cid = "a"*12
        before = self.worker['resources'](engine,cid)
        self.assertEqual(before["health"],"unhealthy")
        self.assertEqual(before["failures"],2)
        self.assertEqual(before["checks"],[dict(time=str(i),exit=1) for i in range(2,7)])
        def execute(args,**kw):
            self.assertEqual(args,["docker","container","update","--cpus","1.500000000","--memory",str(2**30),
                                   "--memory-swap",str(2**30),cid])
            host.update(NanoCpus=1500000000,Memory=2**30,MemorySwap=2**30)
            return subprocess.CompletedProcess(args,0)
        data = dict(id=cid,before=before,cpu=1500000000,memory=2**30)
        with patch("subprocess.run",side_effect=execute) as run:
            with self.assertRaisesRegex(self.worker["Problem"],"VM_DOCKER_LIMITS"):
                self.worker["set_limits"](engine,dict(data,cpu=0))
            self.worker["set_limits"](engine,data)
            with self.assertRaisesRegex(self.worker["Problem"],"VM_DOCKER_CHANGED"):
                self.worker["set_limits"](engine,data)
            run.assert_called_once()

    def test_sizes_and_selection(self):
        self.assertEqual([(r['key'],r['bytes']) for r in self.rows],
                         [('a',1024),('old',3000),('docs',100),('b',0)])
        self.assertEqual(self.engine.deletes, [])
        self.worker['clean'](self.engine, self.rows[:2])
        self.assertEqual(self.engine.deletes,['/containers/a?force=0&v=0','/images/old?force=0&noprune=1'])

    def test_recheck_all_before_deleting(self):
        self.engine.used = True
        with self.assertRaises(self.worker['Problem']):
            self.worker['clean'](self.engine,self.rows)
        self.assertEqual(self.engine.deletes, [])
        with self.assertRaises(self.worker['Problem']):
            self.worker['clean'](self.engine,[dict(self.rows[0],key='c')])
        self.assertEqual(self.engine.deletes, [])

    def test_archive_file_browser(self):
        data = io.BytesIO()
        with tarfile.open(fileobj=data,mode='w') as archive:
            for name in ['etc/example.conf','etc/sub/other']:
                item = tarfile.TarInfo(name)
                item.size = 3
                archive.addfile(item,io.BytesIO(b'abc'))
        data.seek(0)
        rows=self.worker['archive_view'](data,'/etc',False)
        self.assertEqual([x['name'] for x in rows],['example.conf'])
        data.seek(0)
        self.assertEqual(self.worker['archive_view'](data,'/etc/example.conf',True),'abc')


class MySQLSettingsTests(unittest.TestCase):
    def setUp(self):
        self.worker = {"__name__": "offline"}
        for name in ("History/Scripts/ConfigStore", "History/Scripts/ConfigFiles",
                     "Databases/Scripts/MySQLSettings", "History/Scripts/ConfigTool"):
            exec(compile((ROOT / (name + ".py")).read_text(), name, "exec"), self.worker)
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name).resolve()
        self.file = root / "mysql.conf.d/custom.cnf"
        self.file.parent.mkdir()
        (root / "mysql.cnf").write_text(f"!includedir {root}/conf.d/\n!includedir {self.file.parent}/\n")
        (root / "my.cnf").symlink_to("mysql.cnf")
        self.old = (b"[mysqld]\r\ncharacter-set-server=utf8mb4\r\ncollation-server=utf8mb4_unicode_ci\r\n"
                    b"sql-mode = \r\ninnodb_file_per_table\r\ntmp-table-size = 64M # limit\r\n"
                    b"skip-log-bin\r\n[client]\r\npassword=private-value\r\nsocket=/run/mysql.sock")
        self.file.write_bytes(self.old)
        self.file.chmod(0o640)
        self.live = dict(version="8.4", character_set_server="utf8mb4", collation_server="utf8mb4_bin",
                         sql_mode="ONLY_FULL_GROUP_BY", innodb_file_per_table="OFF", slow_query_log="OFF",
                         innodb_buffer_pool_size="134217728", tmp_table_size="1000000", max_connections="151",
                         long_query_time="10.000000")
        self.worker.update(MYSQL_ROOT=root, VERSION_HOME=root / "history", mysql_validate=Mock(),
                           mysql_server=lambda: ("mysql", self.live, {"utf8mb4": ["utf8mb4_bin", "utf8mb4_unicode_ci"]}))
        self.request = self.worker["configuration_request"]
        self.info = self.request(dict(action="mysqlSettings"))

    def save(self, **changes):
        self.request(dict(action="mysqlSave", revision=self.info["revision"], changes=changes))

    def test_selective_edit_and_history(self):
        self.assertNotIn("private-value", json.dumps(self.info))
        self.assertEqual(self.info["values"]["innodb_file_per_table"], "ON")
        self.assertEqual(self.info["values"]["sql_mode"], "")
        self.assertEqual(self.info["values"]["tmp_table_size"], "67108864")
        self.assertEqual(self.info["values"]["max_connections"], "151")
        self.save(sql_mode=None, tmp_table_size="134217728", max_connections="300")
        expected = self.old.replace(b"sql-mode = \r\n", b"").replace(b"64M", b"128M")
        self.assertEqual(self.file.read_bytes(), expected.replace(b"[mysqld]\r\n", b"[mysqld]\r\nmax_connections = 300\r\n"))
        self.assertEqual(self.file.stat().st_mode & 0o777, 0o640)
        version, = self.request(dict(action="list"))
        preview = self.request(dict(action="preview", id=version["id"], path=str(self.file)))
        self.assertEqual(preview["text"].encode(), self.old)

    def test_reject_unsafe_stale_and_conflicting_settings(self):
        for changes in ({"datadir": "/other"}, {"max_connections": "12\nskip-log-bin"},
                        {"sql_mode": "STRICT_TRANS_TABLES';"}, {"slow_query_log": None},
                        {"collation_server": "latin1_bin"}, {"character_set_server": "fake"},
                        {"long_query_time": "-1"}, {"innodb_buffer_pool_size": "0"}):
            with self.assertRaisesRegex(SystemExit, "MYSQL_VALUE"):
                self.save(**changes)
        self.assertEqual(self.file.read_bytes(), self.old)
        self.live["max_connections"] = "212"
        with self.assertRaisesRegex(SystemExit, "CHANGED"):
            self.save(max_connections="333")
        self.live["max_connections"] = "151"
        self.file.write_bytes(self.old + b"\n# other edit")
        with self.assertRaisesRegex(SystemExit, "CHANGED"):
            self.save(max_connections="333")
        self.file.write_bytes(self.old + b"\n[mysqld]\nsql_mode=ANSI\n")
        with self.assertRaisesRegex(SystemExit, "MYSQL_CONFLICT"):
            self.request(dict(action="mysqlSettings"))
        self.worker["mysql_validate"].assert_not_called()

    def test_reject_link_and_rollback_on_validation_failure(self):
        self.worker["mysql_validate"].side_effect = SystemExit("VM_CONFIG_MYSQL_CHECK")
        with self.assertRaisesRegex(SystemExit, "MYSQL_CHECK"):
            self.save(innodb_file_per_table="OFF")
        self.assertEqual(self.file.read_bytes(), self.old)
        self.assertFalse(self.request(dict(action="list")))
        self.file.rename(self.file.with_suffix(".original"))
        self.file.symlink_to(self.file.with_suffix(".original"))
        with self.assertRaises(SystemExit):
            self.save(innodb_file_per_table="OFF")
        self.assertEqual(self.file.read_bytes(), self.old)


class DumpTests(unittest.TestCase):
    def setUp(self):
        self.worker = {'__name__':'offline'}
        exec(compile((ROOT/'Databases/Scripts/DatabaseTool.py').read_text(),'DatabaseTool.py','exec'),self.worker)
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.location = self.worker['location']
        self.worker['location'] = lambda create=True: self.root
        self.actions = []
        self.original_umask = os.umask(0o077)
        def transfer(engine,target,stream,restore):
            self.actions.append((target,restore))
            if restore:
                self.assertEqual(stream.read(),b'PGDMP_mock_data')
            else:
                stream.write(b'PGDMP_mock_data')
        self.worker['transfer']=transfer

    def tearDown(self):
        self.temp.cleanup()
        os.umask(self.original_umask)

    def run_action(self,action,**kw):
        return self.worker['main'](dict(action=action,engine='postgres',target='projects',**kw))

    def test_list_does_not_create_dump_folder(self):
        with patch.object(Path, 'home', return_value=self.root), patch.dict(self.worker, location=self.location):
            listing = json.loads(self.run_action('list'))
            self.assertEqual(listing['files'], [])
            self.assertFalse(Path(listing['path']).exists())
            self.assertFalse((self.root / '.local').exists())

    def test_backup_before_restore(self):
        file=Path(self.run_action('dump'))
        self.assertEqual(file.stat().st_mode & 0o777,0o600)
        row=json.loads(self.run_action('list'))['files'][0]
        self.assertNotEqual(self.run_action('restore',file=row),str(file))
        self.assertEqual(self.actions,[('projects',False),('projects',False),('projects',True)])
        self.assertEqual(len(list(self.root.iterdir())),2)

    def test_protect_files(self):
        file=Path(self.run_action('dump'))
        row=json.loads(self.run_action('list'))['files'][0]
        file.write_bytes(b'changed dump')
        for invalid in [row,dict(row,name='../other.dump')]:
            with self.assertRaises(self.worker['Problem']):
                self.run_action('restore',file=invalid)
        self.assertEqual(self.actions,[('projects',False)])

    def test_no_partial_backups(self):
        def fail(engine,target,stream,restore):
            stream.write(b'partial')
            raise self.worker['Problem']('dump failed')
        self.worker['transfer']=fail
        with self.assertRaises(self.worker['Problem']):
            self.run_action('dump')
        self.assertEqual(list(self.root.iterdir()),[])

    def test_reject_torn_redis_snapshot_before_restoring(self):
        class Fake:
            def call(self,op):
                self.last=op
                return 0
        client=Fake()
        stream=io.BytesIO(self.worker['magic']+self.worker['record'].pack(2,5,0)+b'kyvalue')
        with self.assertRaises(self.worker['Problem']):
            self.worker['restore_redis'](client,stream)
        self.assertEqual(client.last,'DBSIZE')


class SambaStatusTests(unittest.TestCase):
    def setUp(self):
        worker = {"__name__":"offline"}
        exec(compile((ROOT / "Samba/Scripts/SambaStatus.py").read_text(), "SambaStatus.py", "exec"), worker)
        self.worker = worker
        server = {"pid":"755", "unique_id":"3031"}
        session = {"session_id":"3", "username":"anna", "server_id":server, "creation_time":"now",
                   "hostname":"ipv6:[2001:db8::4]:4403", "signing":{"degree":"full","cipher":"AES-128-GMAC"}}
        tree = {"service":"Docs", "server_id":server, "session_id":"3", "tcon_id":"8", "connected_at":"now"}
        opened = {"filename":"a", "service_path":"/docs", "opens":{"1":{"server_id":server}}}
        locked = {"file_name":"a", "share_path":"/docs",
                  "locks":[{"server_id":server, "type":"W", "start":12, "size":8}]}
        self.snapshot = {"sessions":{"3":session}, "tcons":{"8":tree},
                         "open_files":{"a":opened}, "byte_range_locks":{"a":locked}}

    def rows(self):
        return self.worker["smb_connections"](self.snapshot, {"Docs":"/docs","Alias":"/docs"})

    def test_connections_match_files_and_locks(self):
        row, = self.rows()
        self.assertEqual(row["address"], "2001:db8::4")
        self.assertEqual(row["files"], ["a"])
        self.assertEqual(row["locks"], ["a · W · 12 + 8"])
        self.assertEqual(row["signing"]["degree"], "full")
        self.assertTrue(row["canDisconnect"])
        self.snapshot["tcons"]["9"] = dict(self.snapshot["tcons"]["8"], service="Alias", tcon_id="9")
        self.assertTrue(all(r["incomplete"] and not r["files"] and not r["locks"] for r in self.rows()))

    def test_guard_ambiguous_or_special_targets(self):
        tree = self.snapshot["tcons"]["8"]
        row, = self.rows()
        self.snapshot["tcons"]["9"] = dict(tree, service="docs", tcon_id="9")
        self.assertFalse(any(r["canDisconnect"] for r in self.rows()))
        command = Mock(return_value=json.dumps(self.snapshot))
        self.worker["command"] = command
        with self.assertRaisesRegex(SystemExit, "VM_SMB_CHANGED"):
            self.worker["main"]({"action":"disconnect", "id":row["id"]})
        command.assert_called_once_with("smbstatus","-j","-B")
        del self.snapshot["tcons"]["9"]
        for name in ("*", "IPC$", "-anything", ""):
            tree["service"] = name
            self.assertFalse(self.rows()[0]["canDisconnect"])
        self.snapshot["tcons"].clear()
        self.assertEqual(self.rows()[0]["user"], "anna")
        self.assertFalse(self.rows()[0]["canDisconnect"])


if __name__ == '__main__':
    unittest.main()
