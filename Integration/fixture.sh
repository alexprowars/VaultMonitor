#!/bin/sh
# ForceCommand for the offline UI integration test. Never evaluate client input.
# Consume the script as opaque bytes, then match the JSON body.
case "$SSH_ORIGINAL_COMMAND" in
  'python3 -I -c '*)
    bytes=${SSH_ORIGINAL_COMMAND##* }
    case "$bytes" in ''|*[!0-9]*) exit 126 ;; esac
    request=$(tail -c "+$((bytes + 1))") || exit 126
    ;;
esac
case "$SSH_ORIGINAL_COMMAND" in
  *'VM_SOFTWARE_V1'*)
    printf '%s\n' 'ID=ubuntu' 'VERSION_ID="24.04"' 'pkg=nginx' 'pkg=certbot' 'pkg=python3-certbot-nginx' 'pkg=docker.io' 'pkg=docker-compose-v2' 'pkg=samba' 'pkg=samba-common-bin' 'pkg=samba-vfs-modules' 'pkg=acl' 'pkg=fail2ban' 'pkg=ufw' 'pkg=smartmontools' 'pkg=mariadb-server' 'pkg=redis-server' 'pkg=postgresql' 'pkg=cron' 'pkg=iperf3' 'pkg=python3' 'pkg=php8.4-fpm' 'pkg=libfcgi-bin' 'pkg=iproute2' 'pkg=dmidecode' 'VM_SOFTWARE_END' ;;
  'python3 -I -c '*' SupervisorTool '*)
    case "$request" in
      *'"action":"list"'*) printf '%s\n' '[{"id":"vaultmonitor-shop.example.org:vaultmonitor-shop.example.org-queue","state":"RUNNING","pid":2351,"detail":"0:02:45"},{"id":"vaultmonitor-shop.example.org:vaultmonitor-shop.example.org-scheduler","state":"RUNNING","pid":2352,"detail":"0:02:46"},{"id":"mailer","state":"STOPPED","detail":"Dec 22 09:14 AM"},{"id":"reports:worker_01","state":"FATAL","detail":"Exited too quickly"}]' ;;
      *'"action":"logs"'*) printf '%s\n' '"Queue ready"' ;;
      *) exit 126 ;;
    esac ;;
  'python3 -I -c '*' WebTool '*)
    targets='[{"version":"8.4","name":"shop","endpoint":"unix:/run/php/shop.sock","live":true},{"version":"8.3","name":"www","endpoint":"unix:/run/php/php8.3-fpm.sock","live":true}]'
    case "$request" in
        *'"action":"catalog"'*) printf '{"targets":%s,"versions":["8.4","8.3"],"certificates":["example.org"],"ports":[{"name":"api","port":8080}],"http2":true,"http3":false,"wordpress":false,"node":true,"composer":false,"supervisor":false}\n' "$targets" ;;
        *'"action":"certificate"'*'www.shop.example.org'*|*'www.shop.example.org'*'"action":"certificate"'*)
            printf '%s\n' '{"names":["*.example.org"],"uncovered":["www.shop.example.org"]}' ;;
        *'"action":"certificate"'*) printf '%s\n' '{"names":["*.example.org"],"uncovered":[]}' ;;
        *'"action":"preview"'*) printf '%s\n' '{"revision":"preview-v1","files":[{"path":"/etc/nginx/sites-available/shop.example.org.conf","text":"server { server_name shop.example.org; }"}]}' ;;
        *'"action":"targets"'*) printf '%s\n' "$targets" ;;
        *'"action":"prepareDelete"'*) printf '%s\n' '{"revision":"file/link","domains":["shop.example.org"],"unlink":true,"items":[{"id":"database","target":"MySQL · shop","revision":"mysql1"},{"id":"dbUser","target":"MySQL · shop_user@localhost","revision":"login1"},{"id":"certificate","target":"/etc/letsencrypt/live/example.org/fullchain.pem","reason":"shared"},{"id":"pool","target":"PHP 8.5 · shop","revision":"fpm1"},{"id":"supervisor","target":"vaultmonitor-shop.example.org · queue, scheduler","revision":"sup1"},{"id":"files","target":"/home/dev/www/shop","revision":"folder1"}]}' ;;
        *'"action":"sites"'*) cat <<'JSON'
{
"/etc/nginx/sites-available/default":{"summary":{"domains":[],"runtime":"static","root":"/var/www/html","tls":false},"statistics":{"issue":"shared"}},
"/etc/nginx/sites-available/dev/shop/api.conf":{"summary":{"domains":["api.example.org"],"runtime":"proxy","port":80,"tls":false},"statistics":{"issue":"off"}},
"/etc/nginx/sites-available/dev/site.conf":{"summary":{"domains":["dev.example.org"],"runtime":"php","tls":false,"port":80,"status":502,"milliseconds":12},"statistics":{"counts":[0,301,4,0,10],"bytes":943212,"minutes":[16]}},
"/etc/nginx/sites-available/example.org":{"summary":{"domains":["example.org"],"runtime":"static","tls":false},"statistics":{"issue":"inherited"}},
"/etc/nginx/sites-available/prod/site.conf":{"summary":{"domains":["shop.example.org","www.shop.example.org"],"runtime":"php","pool":{"version":"8.4","name":"shop","endpoint":"unix:/run/php/shop.sock","live":true},"tls":true,"certificate":"shop.example.org","expires":1811113661,"status":200,"milliseconds":42,"port":443},"statistics":{"counts":[0,8321,170,60,8],"minutes":[211],"bytes":141563002}}
}
JSON
            ;;
        *'"action":"report"'*)
            events=null
            releases=null
            case "$request" in *'"events":true'*) events='[{"time":1797713661,"status":200,"request":"GET /shop"}]' ;; esac
            case "$request" in *'"releases":true'*) releases='{"link":"/srv/shop/current","active":"v2","revision":"release","choices":[{"name":"v2","revision":"second"},{"name":"v1","revision":"first"}]}' ;; esac
            printf '{"revision":"v1","domains":["shop.example.org"],"root":"/srv/shop/current/public","endpoint":"unix:/run/php/shop.sock","canLog":false,"summary":{"domains":["shop.example.org"],"root":"/srv/shop/current/public","runtime":"php","pool":{"version":"8.4","name":"shop","endpoint":"unix:/run/php/shop.sock","live":true},"port":443,"tls":true,"status":200,"milliseconds":42,"certificate":"shop.example.org","expires":1811113661},"database":{"engine":"mysql","name":"shop","user":"shop_user","revision":"r1"},"releases":%s,"statistics":{"path":"/var/log/nginx/shop.access.log","counts":[0,8321,170,60,8],"minutes":[90,110,98,118,180,210,160,119,145,111,131,145,185,170,211],"bytes":141563002,"skipped":0,"limited":false,"hasExclusions":true,"events":%s},"targets":%s}\n' "$releases" "$events" "$targets" ;;
        *) exit 1 ;;
    esac ;;
  'python3 -I -c '*' OPcacheTool '*)
    case "$request" in
        *'"action":"targets"'*) printf '%s\n' '[{"version":"8.4","name":"www","endpoint":"unix:/run/php/php8.4-fpm.sock","live":true}]' ;;
        *'"action":"status"'*) printf '%s\n' '{"enabled":true,"used":30000000,"free":77000000,"wasted":41000,"scripts":823,"keys":901,"capacity":16229,"hits":72111,"misses":882,"ratio":98.79,"full":false,"pending":false}' ;;
        *) exit 1 ;;
    esac ;;
  'python3 -I -c '*' ConfigTool '*)
    case "$request" in
        *'"action":"list"'*) printf '%s\n' '[{"id":"abc","path":"/etc/nginx/sites-available/dev/shop.example.org.conf","kind":"nginx","size":941,"time":1797713661},{"id":"def","path":"/srv/demo/compose.yaml","kind":"compose","size":390,"time":1797713234}]' ;;
        *'"action":"projects"'*) printf '%s\n' '[{"name":"demo","directory":"/srv/demo","files":["/srv/demo/compose.yaml"]}]' ;;
        *) exit 1 ;;
    esac ;;
  'vault-test-read-counter')
    printf . >> "$1/.read-count"
    cat "$1/.read-count" ;;
  '/usr/libexec/sftp-server') exec /usr/libexec/sftp-server -d "$1" ;;
  # These simulate a boot transition solely in the fixture's temporary directory.
  'cat /proc/sys/kernel/random/boot_id')
    if test -f "$1/.new-boot"; then
      printf '0b158c05-4283-4ad3-985d-11e76ef891f0\n'
    else
      printf '0b158c05-4283-4ad3-985d-11e76ef891f1\n'
    fi ;;
  'systemctl --no-ask-password --no-block reboot') : > "$1/.new-boot" ;;
  'systemctl --no-ask-password --no-block poweroff') exit 0 ;;
  *'VM_HARDWARE'*)
    printf '%s\n' '{"board":"ASRock Rack · X570D4U","bios":"AMI · 3.40 · 04/12/2026","cpu":"AMD Ryzen 7 5700G","cpus":16,"architecture":"x86_64","memory":"33554432000","modules":["DIMM_A2 · 16 GB · DDR4 · 3200 MT/s · Micron","DIMM_B2 · 16 GB · DDR4 · 3200 MT/s · Micron"]}' ;;
  'python3 -I -c '*' PartitionTool '*)
    printf '%s\n' '[{"name":"mnt-media.mount","what":"/dev/disk/by-uuid/2f74-9a65","device":"/dev/sdb1","where":"/mnt/media","boot":"enabled","loaded":true,"status":"active","file":"/etc/systemd/system/mnt-media.mount"},{"name":"srv-archive.automount","what":"","where":"/srv/archive","device":"","boot":"enabled","loaded":true,"status":"active","file":"/etc/systemd/system/srv-archive.automount"},{"name":"srv-archive.mount","what":"/dev/disk/by-uuid/be22-59c4","device":"/dev/sdc1","where":"/srv/archive","boot":"disabled","loaded":true,"status":"inactive","file":"/etc/systemd/system/srv-archive.mount"}]' ;;
  'python3 -I -c '*' RepositoryTool '*)
    printf '%s\n' '[{"path":"/etc/apt/sources.list.d/debian.sources","revision":"r1","text":"Types: deb\nURIs: https://deb.debian.org/debian\nSuites: trixie trixie-updates\nComponents: main non-free-firmware","line":0,"enabled":true},{"path":"/etc/apt/sources.list.d/debian.sources","revision":"r1","text":"Types: deb\nURIs: https://deb.debian.org/debian-security\nSuites: trixie-security\nComponents: main","line":6,"enabled":true},{"path":"/etc/apt/sources.list.d/docker.list","revision":"r2","text":"# deb https://download.docker.com/linux/debian trixie stable","line":0,"enabled":false}]' ;;
  'redis-cli -e --raw INFO memory') printf 'used_memory:31899100\r\nused_memory_rss:40000241\r\nused_memory_peak:51000100\r\nmem_fragmentation_ratio:1.26\r\n' ;;
  'python3 -I -c '*' FPMTool '*)
    case "$request" in
      *'"version":"8.3"'*) printf '%s\n' '{"version":"8.3","pools":[],"users":["www-data"],"groups":["www-data"]}'; exit 0 ;;
    esac
    printf '%s\n' '{"version":"8.4","pools":[{"file":"www.conf","line":4,"name":"www","revision":"r1","editable":true,"shared":false,"fields":{"user":"www-data","group":"www-data","listen":"/run/php/php8.4-fpm.sock","listen.owner":"www-data","listen.group":"www-data","pm":"dynamic","pm.max_children":"5","pm.min_spare_servers":"1","pm.start_servers":"2","pm.max_spare_servers":"3"}},{"file":"api.conf","name":"api","line":1,"revision":"r2","editable":true,"shared":false,"fields":{"user":"api","group":"web","listen":"127.0.0.1:9065","pm":"ondemand","pm.max_children":"12","pm.process_idle_timeout":"10s","php_admin_value[memory_limit]":"256M"}}],"users":["api","www-data"],"groups":["web","www-data"]}' ;;
  *'for dir in /etc/php/'*)
    printf 'version 8.3 1 0 1 0 0\nmodule pdo 1\nversion 8.4 1 1 1 1 1\npool www.conf\npool api.conf\nmodule curl 1\nmodule intl 0\nmodule mbstring 1\nmodule opcache 1\n'
    ;;
  'python3 -I -c '*' SambaStatus '*)
    printf '%s\n' '[{"id":"a","session":"317","tree":"415","pid":"3028","client":"MacBook-Pro","address":"192.0.2.17","user":"alex","group":"staff","share":"Media","since":"2026-12-19T13:07:00.123456+00:00","dialect":"SMB3_11","encryption":{"degree":"full","cipher":"AES-128-GCM"},"signing":{"degree":"full","cipher":"AES-128-GMAC"},"files":["Photos/IMG_0421.heic · R"],"locks":[],"incomplete":false,"canDisconnect":true},{"id":"b","session":"533","tree":"942","pid":"3075","client":"Mac-mini","address":"192.0.2.21","user":"anna","group":"design","share":"Design","since":"2026-12-19T13:07:00.123456+00:00","dialect":"SMB3_11","encryption":{"degree":"none","cipher":"-"},"signing":{"degree":"full","cipher":"AES-128-GMAC"},"files":["Vault.sketch · RW"],"locks":["Vault.sketch · W · 0 + 1"],"incomplete":false,"canDisconnect":true}]' ;;
  'python3 -I -c '*' SambaTool '*)
    case "$request" in
      *'"action":"inventory"'*) printf '%s\n' '{"revision":"v1","serverOptions":{"ea support":"yes","server smb encrypt":"if_required","fruit:aapl":"yes","fruit:resource":"file","fruit:veto_appledouble":"no","vfs objects":"catia fruit streams_xattr","delete veto files":"yes","veto files":"/.AppleDB/.AppleDouble/.AppleDesktop/._*/.DS_Store/Thumbs.db/.@__thumb/","valid users":"@smbgroup"},"settingsEditable":true,"admin":true,"guest":"nobody","mdns":true,"running":true,"system":["anna","alex","build"],"groups":["staff","media","design","smbgroup"],"users":[{"name":"alex","uid":1000,"locked":false,"groups":["media","design"]},{"name":"anna","uid":1001,"locked":false,"groups":["media"]},{"name":"build","uid":1002,"locked":true,"groups":[]}],"shares":[{"name":"Media","editable":true,"days":30,"overrides":["valid users","force user","force group"],"options":{"force user":"alex","force group":"+media","path":"/srv/media","available":"yes","browseable":"yes","guest ok":"no","read only":"no","vfs objects":"fruit streams_xattr recycle","valid users":"@media","fruit:time machine":"no","fruit:time machine max size":"","fruit:metadata":"stream","recycle:repository":".recycle/%U","recycle:keeptree":"yes","recycle:touch_mtime":"yes"}},{"name":"Design","editable":true,"days":0,"options":{"path":"/srv/design","available":"yes","browseable":"yes","guest ok":"no","read only":"no","vfs objects":"fruit streams_xattr","valid users":"@design","fruit:time machine":"no","fruit:time machine max size":"","fruit:metadata":"stream","recycle:repository":"","recycle:keeptree":"no","recycle:touch_mtime":"no"}},{"name":"Time Machine","editable":true,"days":0,"options":{"path":"/srv/time-machine","available":"yes","browseable":"yes","guest ok":"no","read only":"no","vfs objects":"fruit streams_xattr","valid users":"alex","fruit:time machine":"yes","fruit:time machine max size":"500G","fruit:metadata":"stream","recycle:repository":"","recycle:keeptree":"no","recycle:touch_mtime":"no"}},{"name":"Public","editable":true,"days":0,"options":{"path":"/srv/public","available":"yes","browseable":"yes","guest ok":"yes","read only":"yes","vfs objects":"","valid users":"","fruit:time machine":"no","fruit:time machine max size":"","fruit:metadata":"stream","recycle:repository":"","recycle:keeptree":"no","recycle:touch_mtime":"no"}},{"name":"Archive","editable":true,"days":0,"overrides":[],"options":{"path":"/mnt/archive","available":"no","browseable":"no","guest ok":"no","read only":"yes","vfs objects":"","valid users":"@smbgroup","fruit:time machine":"no","fruit:time machine max size":"","fruit:metadata":"stream","recycle:repository":"","recycle:keeptree":"no","recycle:touch_mtime":"no"}}]}' ;;
      *'"action":"check"'*) printf '%s\n' '{"user":{"name":"alex","uid":1000,"locked":false,"groups":["media","design"]},"identity":"alex","primaryGroup":"media","modes":5,"directory":true,"groups":["media","design"]}' ;;
      *'"action":"backups"'*) printf '%s\n' '[{"name":"MacBook Pro.sparsebundle","bytes":146022788000,"modified":1797539400},{"name":"Mac mini.backupbundle","bytes":61782301412,"modified":1797439422}]' ;;
      *'"action":"bin"'*) printf '%s\n' '[{"file":"alex/Photos/Copy #1 of IMG_2458.jpg","original":"Photos/IMG_2458.jpg","stamp":"2","size":7823940,"modified":1797539400}]' ;;
      *'"action":"acl"'*) printf '%s\n' '{"revision":"1","text":"user::rwx\nuser:alex:r-x\ngroup::r-x\nmask::r-x\nother::---"}' ;;
      *) exit 126 ;;
    esac
    ;;
  'python3 -I -c '*' DockerTools '*)
    case "$request" in
      *'"action":"resources"'*) printf '%s\n' '{"cpu":1500000000,"memory":1073741824,"swap":2147483648,"quota":0,"period":0,"health":"healthy","failures":0,"checks":[{"time":"2026-12-19T13:03:00.00123Z","exit":0},{"time":"2026-12-19T13:03:30.00123Z","exit":0}]}' ;;
      *'"action":"scan"'*) printf '%s\n' '[{"kind":"image","key":"sha256:0123","stamp":"7","name":"nginx:1.26","bytes":123410000},{"kind":"container","key":"a914","stamp":"6","name":"build-job","bytes":5222100},{"kind":"volume","key":"archive","stamp":"3","name":"archive","bytes":1687234567},{"kind":"network","key":"123","stamp":"1","name":"frontend-old","bytes":0}]' ;;
      *'"action":"list"'*) printf '%s\n' '[{"name":"etc","kind":"directory","mode":"755","size":4096},{"name":"bin","kind":"link","mode":"777","size":7},{"name":"usr","kind":"directory","mode":"755","size":4096},{"name":"docker-entrypoint.sh","kind":"file","mode":"755","size":12345}]' ;;
      *'"action":"read"'*) printf '%s\n' '"test document"' ;;
      *) exit 126 ;;
    esac
    ;;
  'python3 -I -c '*' DatabaseTool '*)
    case "$request" in
      *'"action":"metadata"'*) printf '%s\n' '[{"name":"app:settings","kind":"hash","ttl":-1,"bytes":4100},{"name":"cache:categories","kind":"string","ttl":234,"bytes":8400},{"name":"cache:articles","kind":"list","ttl":80,"bytes":158143}]' ;;
      *'"action":"accounts"'*) printf '%s\n' '[{"name":"web-app","commands":"-@all +get +ttl +set","enabled":true}]' ;;
      *'"action":"list"'*) printf '%s\n' '{"path":"/home/ops/.local/share/vaultmonitor/dumps","files":[{"name":"mysql-app_db-20261217-152200Z-290ac8a7.sql","stamp":"1.0","size":1815622,"modified":1797539400}]}' ;;
      *) exit 126 ;;
    esac
    ;;
  'psql -X '*)
    input=$(cat)
    case "$input" in
      *'aclexplode'*) printf 'DATABASE\tCONNECT\nTABLE projects\tSELECT\n' ;;
      *'FROM pg_roles'*) printf 'ops\tLOGIN\t0\t1\nreader\tNOLOGIN\t0\t0\n' ;;
      *'FROM pg_database'*) printf 'projects\tops\t2097152\t0\npostgres\tpostgres\t1048576\t1\n' ;;
      *'FROM pg_stat_user_tables'*) printf 'public.projects\t20\t16384\t1\n' ;;
      *) exit 126 ;;
    esac
    ;;
  'redis-cli -e --raw INFO keyspace') printf '# Keyspace\r\ndb0:keys=3,expires=2,avg_ttl=1320\r\ndb2:keys=1,expires=0,avg_ttl=0\r\n' ;;
  'redis-cli -e -n 0 --json SCAN 0 '*) printf '["0",["app:settings","cache:categories","cache:articles"]]\n' ;;
  'docker compose ls --all --format json') printf '[{"Name":"vault","Status":"running(3)","ConfigFiles":"/srv/vault/compose.yaml"}]\n' ;;
  'cd '*' && docker compose '*' config --services') printf 'app\nredis\nmysql\n' ;;
  'docker inspect --type container '*'Config.Env'*) printf '["LANG=C.UTF-8","TZ=UTC","APP_ENV=production"]\n' ;;
  'docker inspect --type container '*'Config.Image'*) printf '"mysql:8.4"\n{}\n' ;;
  'LC_ALL=C ip -j -s address show')
    printf '%s\n' '[{"ifname":"enp1s0","operstate":"UP","mtu":1500,"address":"02:00:00:00:00:01","addr_info":[{"local":"192.0.2.1","prefixlen":24}],"stats64":{"rx":{"bytes":15000},"tx":{"bytes":9000}}}]'
    ;;
  *'VM_IPERF_BIND '*)
    printf 'VM_IPERF_BIND 192.0.2.1\n'
    case "$SSH_ORIGINAL_COMMAND" in
      *'sport = :5201'*) printf 'LISTEN 0 4096 *:5201 *:* users:(("iperf3",pid=147,fd=3))\n' ;;
      *'sport = :5203'*) printf 'LISTEN 0 4096 192.0.2.1:5203 0.0.0.0:*\n' ;;
    esac ;;
  'LC_ALL=C ss '*)
    printf 'tcp LISTEN 0 128 0.0.0.0:22 0.0.0.0:* users:(("sshd",pid=44,fd=3))\ntcp ESTAB 0 10 192.0.2.1:22 192.0.2.2:12999\n'
    ;;
  *'ufw status numbered'*'ufw show added'*)
    printf '192.0.2.2 12999 192.0.2.1 22\nStatus: active\n\n     To                         Action      From\n     --                         ------      ----\n[ 1] 22/tcp                     ALLOW IN    Anywhere\n[ 2] 443/tcp                    ALLOW IN    Anywhere\n'
    ;;
  'LC_ALL=C journalctl -u ssh.service '*)
    printf '%s\n' '{"__REALTIME_TIMESTAMP":"1797700000000000","MESSAGE":"Accepted publickey for ops from 192.0.2.2 port 12999 ssh2"}' '{"__REALTIME_TIMESTAMP":"1797700050000000","MESSAGE":"Failed password for invalid user guest from 192.0.2.3 port 34322 ssh2"}'
    ;;
  'LC_ALL=C fail2ban-client status') printf 'Status\nJail list:\tsshd\n' ;;
  'LC_ALL=C fail2ban-client status sshd') printf 'Currently failed: 1\nTotal banned: 5\nBanned IP list:\t192.0.2.3\n' ;;
  *'--batch --skip-column-names --raw --binary-mode'*)
    input=$(cat)
    case "$input" in
      *'SCHEMA_PRIVILEGES'*) printf 'app_db\tSELECT\n' ;;
      *'FROM mysql.user'*) printf 'ops\tlocalhost\tauth_socket\t1\n' ;;
      *'FROM information_schema.SCHEMATA'*) printf 'app_db\t6\t1048576\nmysql\t18\t524288\n' ;;
      *'FROM information_schema.TABLES'*) printf 'projects\tInnoDB\t1048576\n' ;;
      *) exit 1 ;;
    esac
    ;;
  'cd /etc/nginx/sites-available '*)
    printf 'fdefault\0fexample.org\0ddev\0ddev/shop\0dprod\0dempty\0fdev/shop/api.conf\0fdev/site.conf\0fprod/site.conf\0'
    printf 'ldefault\0/etc/nginx/sites-available/default\0ldev-site.conf\0/etc/nginx/sites-available/dev/site.conf\0'
    printf 'lproduction/web.conf\0/etc/nginx/sites-available/prod/site.conf\0' ;;
  *'LC_ALL=C certbot certificates '*)
    printf '  Certificate Name: example.org\n    Serial Number: 7234ac1\n    Key Type: ECDSA\n    Domains: example.org www.example.org\n    Expiry Date: 2027-01-03 14:32:45+00:00 (VALID: 14 days)\n    Certificate Path: /etc/letsencrypt/live/example.org/fullchain.pem\n    Private Key Path: /etc/letsencrypt/live/example.org/privkey.pem\n'
    ;;
  'docker image inspect '*)
    printf '["mysql@sha256:%064d"]\nName: docker.io/library/mysql:8.4\nDigest: sha256:%064d\n' 1 2
    ;;
  'exec cat >/dev/null') exec cat >/dev/null ;;
  *'/proc/stat'*)
    cat <<EOF
os Debian GNU/Linux 13 (trixie)
kernel 6.12.0-12-arm64
hostname test-host
cpu 1000 500
cores 4
cpu0 500 300
cpu1 500 340
cpu2 500 330
cpu3 500 310
temperature 48.5
gpu nvidia-0|NVIDIA RTX|38|2048|8192|45
io-sda 4000 3000
MemTotal 8388608
MemAvailable 3145728
SwapTotal 2097152
SwapFree 2097152
uptime 153245
load 0.6 0.8 1.0
tasks 79
net 1000 2000
disk 102400000 30000000
EOF
    ;;
  *'ps -eo ppid='*) printf ' 0 1 root 0.1 8800 S systemd\n 1 43 root 0.0 8600 S nginx\n 43 44 www-data 12.5 50000 S+ nginx\n' ;;
  *'ps -eo'*)
    printf ' 44 www-data 12.5 50000 S+ nginx\n 55 root 1.0 4000 R ps\n'
    ;;
  *'dpkg-query -W'*)
    printf 'installed\thtop\t3.1\tarm64\n---upgrades---\nhtop/stable 3.2 arm64 [upgradable from: 3.1]\n'
    ;;
  *'getent passwd'*)
    printf 'ops\nroot:0:0:root:/root:/bin/bash\nops:1000:1000:Operator:/home/ops:/bin/bash\napp:1001:1001:App:/home/app:/bin/bash\n---groups---\nroot:0:\nops:1000:\napp:1001:\ndocker:987:ops\n'
    ;;
  'LC_ALL=C crontab -l') printf '# weekly\n@weekly /opt/backup\n' ;;
  *'crontab - < "$tmp"') exec cat ;;
  *'NextElapseUSecRealtime'*)
    printf 'Id=backup.timer\nActiveState=active\nUnitFileState=enabled\nUnit=backup.service\nNextElapseUSecRealtime=Sun 2026-12-20 04:00:00 UTC\n\n'
    ;;
  *'MainPID'*)
    printf 'Id=mysql.service\nActiveState=active\nUnitFileState=enabled\nSubState=running\nStateChangeTimestampMonotonic=5000000000\nCanStart=yes\nCanStop=yes\nMainPID=3164\nMemoryCurrent=1460288880\nCPU=4.1\n'
    ;;
  'journalctl '*)
    printf '%s\n' '{"__REALTIME_TIMESTAMP":"1797700000000000","PRIORITY":"3","_SYSTEMD_UNIT":"mysql.service","MESSAGE":"Connection lost"}'
    case "$SSH_ORIGINAL_COMMAND" in *'--priority=err'*) exit 0 ;; esac
    printf '%s\n' '{"__REALTIME_TIMESTAMP":"1797700020000000","PRIORITY":"6","_SYSTEMD_UNIT":"mysql.service","MESSAGE":"Ready for connections"}'
    case "$SSH_ORIGINAL_COMMAND" in *'--follow'*) sleep 2; printf '%s\n' '{"PRIORITY":"6","_SYSTEMD_UNIT":"mysql.service","MESSAGE":"Next event"}' ;; esac
    ;;
  'docker logs '*)
    printf '2026-12-19T13:32:19.123456789Z Service started\n'
    ;;
  'docker stats '*)
    printf '%s\n' '{"ID":"0123456789ab","CPUPerc":"13.12%","MemPerc":"7.43%","MemUsage":"1.2GiB / 16GiB","NetIO":"4MB / 2MB","BlockIO":"4GB / 2GB"}'
    ;;
  'docker image ls '*) printf '%s\n' '{"ID":"sha256:0123456789ab","Repository":"mysql","Tag":"8.4","Size":"450MB","CreatedSince":"2 weeks ago"}' ;;
  'docker volume ls '*) printf '%s\n' '{"Name":"data","Driver":"local","Scope":"local"}' ;;
  'docker network ls '*) printf '%s\n' '{"ID":"0123456789ab","Name":"frontend","Driver":"bridge","Scope":"local"}' ;;
  'exec docker exec -it 0123456789ab /bin/sh')
    test -t 0 || exit 1
    printf 'container PTY\n'
    IFS= read -r line
    test "$line" = 'ping' && printf 'container pong\n'
    ;;
  *'lsblk --json'*)
    printf '%s\n' '{"blockdevices":[{"name":"sda","kname":"sda","type":"disk","size":250000000000,"model":"Fixture SSD","mountpoints":[null],"children":[{"name":"sda1","kname":"sda1","type":"part","size":249000000000,"fstype":"ext4","mountpoints":["/"]}]},{"name":"sdb","kname":"sdb","type":"disk","size":2000000000000,"model":"Media SSD","mountpoints":[null],"children":[{"name":"sdb1","kname":"sdb1","type":"part","size":1999500000000,"fstype":"ext4","uuid":"2f74-9a65","mountpoints":["/mnt/media"]}]},{"name":"sdc","kname":"sdc","type":"disk","size":4000000000000,"model":"Archive HDD","mountpoints":[null],"children":[{"name":"sdc1","kname":"sdc1","type":"part","size":3999500000000,"fstype":"ext4","uuid":"be22-59c4","mountpoints":[null]},{"name":"sdc2","kname":"sdc2","type":"part","size":400000000,"fstype":"ext4","uuid":"5996-da8b","mountpoints":["/srv/cache","/mnt/cache"]}]}]}'
    ;;
  *'findmnt --json'*)
    printf '%s\n' '{"filesystems":[{"target":"/","source":"/dev/sda1","fstype":"ext4","size":"249000000000","used":54321000000,"avail":"180000000000"}]}'
    ;;
  *'smartctl'*)
    printf '%s\n' '{"smart_status":{"passed":true},"temperature":{"current":33},"power_on_time":{"hours":1300}}'
    ;;
  *'systemctl show '*)
    for service in docker mysql nginx redis-server; do
      printf 'Id=%s.service\nUnitFileState=enabled\nActiveState=active\nSubState=running\nStateChangeTimestampMonotonic=5000000000\nCanStart=yes\nCanStop=yes\n\n' "$service"
    done
    ;;
  'docker container ls '*)
    cat <<EOF
{"ID":"0123456789ab","Names":"mysql","State":"running","Image":"mysql:8.4","Status":"Up 12 hours","Ports":"3306/tcp"}
{"ID":"0123456789ac","Names":"nginx","State":"running","Image":"nginx:1.28","Status":"Up 10 hours (healthy)","Ports":"0.0.0.0:8080->80/tcp"}
{"ID":"0123456789ad","Names":"redis","State":"running","Image":"redis:7.4","Status":"Up 2 hours","Ports":"6379/tcp"}
{"ID":"0123456789ae","Names":"vault-app","State":"running","Image":"vault-app:1.0","Status":"Up 2 hours","Ports":"443/tcp"}
EOF
    ;;
  '')
    test -t 0 || exit 1
    printf 'PTY attached\n'
    IFS= read -r line
    if [ "$line" = 'ping' ]; then printf 'pong from fixture\n'; else exit 2; fi
    ;;
  'printf connected') printf connected ;;
  'printf agent') printf agent ;;
  'test -t 0 && printf terminal') test -t 0 && printf terminal ;;
  *) exit 126 ;;
esac
