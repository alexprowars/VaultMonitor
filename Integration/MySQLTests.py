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
os.umask(0o077)
with tempfile.TemporaryDirectory(prefix='vm-mysql-',dir='/private/tmp') as folder:
    sock = folder+'/test.sock'
    os.environ.clear()
    os.environ.update(PATH=str(base/'bin')+':/usr/bin:/bin',HOME=folder,TMPDIR=folder)
    os.chdir(folder)
    daemon = [base/'bin/mysqld','--no-defaults','--basedir='+str(base),'--datadir='+folder+'/db',
              '--skip-networking','--mysqlx=OFF','--skip-log-bin','--socket='+sock,'--pid-file='+folder+'/pid',
              '--tmpdir='+folder,'--secure-file-priv=NULL','--log-error='+folder+'/test.log']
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
