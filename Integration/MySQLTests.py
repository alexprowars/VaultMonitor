"""Pass the absolute path to the MySQL distribution. No network or existing database."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

base = Path(sys.argv[1]).resolve()
root = Path(__file__).resolve().parents[1]
worker = {'__name__':'offline'}
exec(compile((root/'VaultMonitor/Features/Databases/Scripts/DatabaseTool.py').read_text(),'DatabaseTool.py','exec'),worker)
site = {'__name__':'offline'}
for source in ['History/Scripts/ConfigStore.py', 'WebServers/Scripts/SiteDatabase.py']:
    exec(compile((root/'VaultMonitor/Features'/source).read_text(), source, 'exec'), site)
os.umask(0o077)
with tempfile.TemporaryDirectory(prefix='vm-mysql-',dir='/private/tmp') as folder:
    sock = folder+'/test.sock'
    os.environ.clear()
    os.environ.update(PATH=str(base/'bin')+':/usr/bin:/bin',HOME=folder,TMPDIR=folder)
    os.chdir(folder)
    daemon = [base/'bin/mysqld','--no-defaults','--basedir='+str(base),'--datadir='+folder+'/db',
              '--skip-networking','--mysqlx=OFF','--skip-log-bin','--socket='+sock,'--pid-file='+folder+'/pid',
              '--tmpdir='+folder,'--secure-file-priv=NULL','--log-error='+folder+'/test.log',
              '--character-set-server=latin1','--collation-server=latin1_bin']
    options = ['--no-defaults','--no-login-paths','--protocol=SOCKET','--socket='+sock,'--user=root']
    get_args = worker['sql_args']
    def local_args(*args):
        tool, *params = get_args(*args)
        return [tool,*options,*params]
    worker['sql_args'] = local_args
    def sql(text):
        return subprocess.run(['mysql',*options,'--batch','--skip-column-names','--raw','--binary-mode'],
                              check=True,input=text.encode(),stdout=subprocess.PIPE,timeout=10).stdout.decode().strip()
    try:
        subprocess.run(daemon+['--initialize-insecure'],timeout=60,check=True)
        with subprocess.Popen(daemon) as proc:
            try:
                for i in range(250):
                    if proc.poll() is not None:
                        raise RuntimeError('Test server did not start')
                    if Path(sock).exists():
                        try:
                            if sql('SELECT 1;')=='1':
                                break
                        except subprocess.CalledProcessError:
                            pass
                    time.sleep(.04)
                sql("CREATE DATABASE app_db; CREATE TABLE app_db.example(i INT); INSERT INTO app_db.example VALUES (73);")
                settings = {"__name__": "offline"}
                for source in ("History/Scripts/ConfigStore", "History/Scripts/ConfigFiles",
                               "Databases/Scripts/MySQLSettings", "History/Scripts/ConfigTool"):
                    exec(compile((root / "VaultMonitor/Features" / (source + ".py")).read_text(), source, "exec"), settings)
                config = Path(folder) / "mysql"
                includes = config / "mysql.conf.d"
                includes.mkdir(parents=True)
                (config / "my.cnf").write_text(f"[mysqld]\nbasedir={base}\ndatadir={folder}/db\ntmpdir={folder}\n"
                                               f"secure-file-priv=NULL\n!includedir {includes}\n")
                settings.update(MYSQL_ROOT=config, VERSION_HOME=Path(folder) / "versions",
                                mysql_client=lambda: ["mysql", *options], mysql_daemon=lambda maria: base / "bin/mysqld")
                request = settings["configuration_request"]
                snapshot = request(dict(action="mysqlSettings"))
                assert snapshot["values"]["collation_server"] == "latin1_bin"
                assert "utf8mb4_unicode_ci" in snapshot["collations"]["utf8mb4"]
                request(dict(action="mysqlSave", revision=snapshot["revision"],
                             changes=dict(character_set_server="utf8mb4", collation_server="utf8mb4_unicode_ci",
                                          sql_mode="", slow_query_log="OFF", tmp_table_size="67108864")))
                after = request(dict(action="mysqlSettings"))
                assert after["explicitMode"] and after["values"]["sql_mode"] == ""
                assert after["values"]["tmp_table_size"] == "67108864"
                request(dict(action="mysqlSave", revision=after["revision"],
                             changes=dict(sql_mode="STRICT_TRANS_TABLES", max_connections="200")))
                assert len(request(dict(action="list"))) == 1
                assert sql("SELECT @@global.collation_server") == "latin1_bin"
                print("MySQL settings, validation, history and deferred application passed")
                sql("CREATE USER 'reader'@'localhost' ACCOUNT LOCK;")
                pattern = 'app_db' if sql("SHOW GLOBAL VARIABLES LIKE 'partial_revokes';").endswith('\tON') else 'app\\_db'
                tick = chr(96)
                target = tick+pattern+tick+'.*'
                sql("GRANT SELECT ON "+target+" TO 'reader'@'localhost';")
                rights = """SELECT TABLE_SCHEMA, PRIVILEGE_TYPE FROM information_schema.SCHEMA_PRIVILEGES
                            WHERE GRANTEE=CONCAT(QUOTE('reader'),'@',QUOTE('localhost')) ORDER BY 1,2;"""
                assert sql(rights).replace('\\_','_')=='app_db\tSELECT',sql(rights)
                sql("REVOKE SELECT ON "+target+" FROM 'reader'@'localhost';")
                assert not sql(rights)

                def check_site_account(name, username):
                    password = "Test7'\\;_$!проект"
                    # Every worker command is pinned to this temporary socket.
                    plan = site["SiteDatabase"](dict(database="mysql", dbName=name,
                                                      dbLogin=dict(name=username, password=password)))
                    plan.client[1:1] = options
                    plan.create()
                    assert sql(f"SELECT DEFAULT_CHARACTER_SET_NAME, DEFAULT_COLLATION_NAME FROM "
                               f"information_schema.SCHEMATA WHERE SCHEMA_NAME='{name}'") == "latin1\tlatin1_bin"
                    other = name.replace("_", "x")
                    sql("CREATE DATABASE " + other + ";")
                    user = ['mysql', *options[:-1], '--user='+username, '--batch', '--skip-column-names']
                    env = dict(os.environ, MYSQL_PWD=password)
                    result = subprocess.run(user + [name], input=b"CREATE TABLE demo(i INT); INSERT INTO demo VALUES (5); SELECT i FROM demo;",
                                            env=env, capture_output=True, timeout=10)
                    assert not result.returncode and result.stdout.strip()==b"5", result.returncode
                    forbidden = subprocess.run(user + [other], input=b"SELECT 1;", env=env, capture_output=True, timeout=10)
                    assert forbidden.returncode
                    print("MySQL site login, DDL and database-specific privileges passed", name)

                check_site_account("site_first", "first_app")
                if sql("SHOW GLOBAL VARIABLES LIKE 'partial_revokes';").endswith('\tOFF'):
                    sql("SET GLOBAL partial_revokes=ON;")
                    check_site_account("site_second", "second_app")
                # This provisioning account can create a database and a user
                # but deliberately cannot grant the application's privileges.
                sql("CREATE USER 'provisioner'@'localhost'; GRANT CREATE, CREATE USER ON *.* TO 'provisioner'@'localhost';")
                denied = site["SiteDatabase"](dict(database="mysql", dbName="ungranted",
                                                   dbLogin=dict(name="denied_user", password="Disposable9!")))
                denied.client[1:1] = options[:-1] + ['--user=provisioner']
                try:
                    denied.create()
                    raise AssertionError("Unexpected grant success")
                except SystemExit as error:
                    assert error.code == "VM_CONFIG_DB_GRANT", error.code
                assert sql("SELECT COUNT(*) FROM mysql.user WHERE User='denied_user';") == "0"
                assert sql("SHOW DATABASES LIKE 'ungranted';") == "ungranted"
                print("MySQL rolled back the new login and retained the database on grant failure")
                def run(action,**extra):
                    return worker['main'](dict(engine='mysql',target='app_db',action=action,**extra))
                run('dump')
                item = json.loads(run('list'))['files'][0]
                sql('UPDATE app_db.example SET i=11;')
                recovery = run('restore',file=item)
                assert sql('SELECT * FROM app_db.example;')=='73'
                assert Path(recovery).is_file()
                print('MySQL grant, revoke, dump, restore and recovery copy passed')
            finally:
                proc.terminate()
                proc.wait(timeout=30)
    except Exception:
        log=Path(folder+'/test.log')
        if log.exists():
            print(log.read_text()[-1200:])
        raise
