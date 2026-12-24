#!/bin/sh
# ForceCommand for the offline UI integration test. Never evaluate client input.
# An opt-in request counter for dashboard tests. Never record the command itself.
if [ -f "$1/.dashboard-requests" ]; then printf . >> "$1/.dashboard-requests"; fi
# Consume the script as opaque bytes, then match the JSON body.
case "$SSH_ORIGINAL_COMMAND" in
  'exec /bin/sh -c '*' vaultmonitor diagnose 017fd297-0ae9-450d-bdeb-12481d869ce1')
    # Never evaluate an SSH command in this fixture. Only the guest endpoint
    # should receive the service script with a terminal and a validated UUID.
    test -t 0 && test "${2:-0}" = 0 || exit 126
    printf 'Guest Agent diagnostics received\n'
    exit 0 ;;
  'python3 -I -c '*' VMImport '*)
    exec python3 -I -c '
import json, select, sys, time
stream = sys.stdin.buffer
size = int(sys.argv[1])
assert 0 < size < 262144 and len(stream.read(size)) == size
request = json.loads(stream.readline(65536))
source = request["source"]
assert source["pool"] == "pool" and source["poolStamp"] == "p"
assert source["directory"] == "/mnt/Hole/VirtualMachines/images"
if request["op"] == "list":
    print(json.dumps([dict(name=x, stamp="export", directory=x=="Archive", bytes=5720195072)
                      for x in ["Archive", "debian-12.ova", "vm.vmx", "vzdump-qemu-107.vma.zst"]]))
    sys.exit(0)
assert source["file"] == "debian-12.ova" and source["stamp"] == "export"
if request["op"] == "inspect":
    print(json.dumps(dict(kind="VMware / VirtualBox · OVA", name="debian-12", stamp="verified",
                          cpu=2, memory=4096, efi=True, windows=False,
                          disks=[dict(file="debian-disk1.vmdk", size=42949672960, format="vmdk"),
                                 dict(file="data.vmdk", size=17179869184, format="vmdk")])))
    sys.exit(0)
assert request["op"] == "import" and request["stamp"] == "verified" and request["boot"] == 1
assert request["bus"] == "sata" and not request["network"] and request["name"] == "debian-12"
assert not select.select([stream], [], [], 0)[0]
print(json.dumps(dict(stage="writing", percent=41, index=2)), flush=True)
time.sleep(0.35)
print(json.dumps(dict(stage="complete", name=request["name"], id="a83039c2-106c-4aae-b56e-3cce8015cb1b",
                      paths=[source["directory"] + "/debian-12" + n + ".qcow2" for n in ["", "-1"]])))
' "${SSH_ORIGINAL_COMMAND##* }"
    ;;
  'python3 -I -c '*' VMISO '*)
    exec python3 -I -c '
import json, select, sys, time
stream = sys.stdin.buffer
size = int(sys.argv[1])
assert 0 < size < 131072 and len(stream.read(size)) == size
request = json.loads(stream.readline(65536))
sha = "a0b1c2d3" * 8
if request["op"] == "catalog":
    distro = request["distro"]
    versions = {"debian":["13.8.0"], "ubuntu":["26.04.1", "24.04.4"], "fedora":["45"]}[distro]
    images = []
    for version in versions:
        for variant in ["Server LTS", "Desktop LTS"]:
            name = distro + "-" + version + "-" + variant.split()[0].lower() + "-amd64.iso"
            images.append(dict(version=version, edition=variant, name=name,
                              url="https://releases.example.org/" + version + "/" + name, sha256=sha, size=3456789123))
    print(json.dumps(dict(images=images, partial=False)))
    sys.exit(0)
assert request["op"] == "download" and request["poolStamp"] == "p" and request["pool"] == "pool"
assert request["poolPath"] == "/mnt/Hole/VirtualMachines/images" and request["sha256"] == sha
assert not select.select([stream], [], [], 0)[0]
print(json.dumps(dict(bytes=20000000, total=3456789123, rate=14000000)), flush=True)
if request["name"] == "cancel.iso":
    select.select([stream], [], [], 8)
    sys.exit(1)
if request["name"] == "wrong.iso":
    sys.exit("VM_ISO_SHA")
time.sleep(0.1)
print(json.dumps(dict(bytes=3456789123, total=3456789123, rate=0, sha256=sha)))
' "${SSH_ORIGINAL_COMMAND##* }"
    ;;
  'python3 -I -c '*' AgentTool '*)
    # Keep the compressed Linux executable out of shell variables. This
    # fixture only checks framing and never runs the received bytes.
    exec python3 -I -c '
import json, sys
stream = sys.stdin.buffer
size = int(sys.argv[1])
assert 0 < size < 65536 and len(stream.read(size)) == size
header = json.loads(stream.readline(16384))
image = stream.read(16777217)
if header["action"] == "history":
    import math
    hours, series = header["hours"], header["series"]
    assert not image and series in ("host", "017fd297-0ae9-450d-bdeb-12481d869ce1", "34cea679-a858-4171-937d-032b4d70d4d8")
    step = {1:60000, 24:300000, 168:1800000, 720:7200000}[hours]
    now = 1797953400000
    count = hours*3600000//step
    samples = []
    for i in range(count):
        x = i / 3
        samples.append(dict(time=now-(count-1-i)*step, segment=1 if i<count//2 else 2,
            values=[30+18*math.sin(x)+12*math.sin(3*x), 4e9+i*1000000+1e9*math.sin(x/4), 8e9,
                    2e6+1e6*math.cos(x), 2e5+i*50, 3e6+1e6*math.sin(x*2), 5e5+2e5*math.cos(x), i*3, i]))
    history = dict(now=now, step=step, points=samples)
    if series == "host":
        history.update(traffic=dict(rx=12345678, tx=9876543, observed=hours*3600000),
                       sensors=[dict(name="CPU", values=[55 + i%3 for i in range(count)]),
                                dict(name="W package-0", values=[24 + i%7 for i in range(count)])])
    print(json.dumps(dict(state="active", series=series, hours=hours, retention=30, vmStatus="ready",
                          history=history)))
    sys.exit(0)
installed = header["action"] == "install"
if installed:
    assert header["arch"] == "amd64" and header["stamp"] == "empty"
    assert len(image) == header["size"] and image.startswith(b"\x1f\x8b")
else:
    assert header == {"action":"status"} and not image
health = dict(pid=77, started=600, lastSample=995, lastFlush=900, buffered=19, vmStatus="ready", vmCount=1,
              databaseBytes=65536, writeBytes=131072, dropped=0, fault="", version=header.get("version",""))
print(json.dumps(dict(arch="amd64", installed=installed, enabled=installed, healthy=installed,
                      root=True, canSudo=False, state="active" if installed else "absent",
                      stamp="running" if installed else "empty", now=1000, version=header.get("version",""),
                      digest=header.get("sha256",""), health=health if installed else None,
                      config=dict(format="vaultmonitor-agent-v1", sampleSeconds=5, flushSeconds=300, retentionDays=30))))
' "${SSH_ORIGINAL_COMMAND##* }"
    ;;
  'python3 -I -c '*' VMTool '*)
    bytes=${SSH_ORIGINAL_COMMAND##* }
    case "$bytes" in ''|*[!0-9]*) exit 126 ;; esac
    request=$(python3 -I -c 'import sys; s=sys.stdin.buffer; s.read(int(sys.argv[1])); print(s.readline().decode())' "$bytes") || exit 126
    ;;
  'python3 -I -c '*)
    bytes=${SSH_ORIGINAL_COMMAND##* }
    case "$bytes" in ''|*[!0-9]*) exit 126 ;; esac
    request=$(tail -c "+$((bytes + 1))") || exit 126
    ;;
esac
case "$SSH_ORIGINAL_COMMAND" in
  'python3 -I -c '*' HardwareTool '*)
    case "$request" in
      *'"action":"inventory"'*)
        cat <<'JSON'
[
  {"title":"CPU","value":"Test host","detail":"x86_64","depth":0},
  {"title":"cores","value":"8","detail":"","depth":0},
  {"title":"threads","value":"16","detail":"","depth":0}
]
JSON
        ;;
      *) exit 126 ;;
    esac ;;
  'python3 -I -c '*' VMTool '*)
    display=${2:-0}
    if [ "$display" = 0 ]; then display=5900; fi
    case "$request" in
      *'"op":"guestInfo"'*) printf '%s\n' '{"addresses":["192.168.122.5"],"os":"Debian GNU/Linux 13","uptime":7680}' ;;
      *'"op":"agentInfo"'*) printf '%s\n' '{"version":"10.0.2","commands":["guest-get-osinfo","guest-exec","guest-exec-status","guest-network-get-interfaces","guest-fstrim"]}' ;;
      *'"op":"sshInfo"'*)
        case "$request" in
          *'"name":"windows-lab"'*) echo VM_SSH_STOPPED >&2; exit 1 ;;
          *'"detect":false'*) printf '%s\n' '[]' ;;
          *) printf '%s\n' '["192.168.122.5","fd00::1234"]' ;;
        esac ;;
      *'"op":"display"'*) printf '{"kind":"vnc","port":%s}\n' "$display" ;;
      *'"op":"diskInfo"'*)
        printf '%s\n' '{"stamp":"disk-token","format":"qcow2","virtual":34359738368,"allocated":2000000000,"available":4000000000,"estimate":2200000000,"suggestion":"lab.raw"}' ;;
      *'"op":"diskRun"'*)
        printf '%s\n' '{"stage":"checking","percent":0}' '{"stage":"writing","percent":53}' '{"stage":"comparing","percent":100}'
        printf '%s\n' '{"stage":"complete","path":"/mnt/Hole/VirtualMachines/images/lab.qcow2","before":2000000000,"after":900000000,"changed":true,"switched":false}' ;;
      *'"op":"inventory"'*)
        cpu=2 memory=2048 editable=true
        case "$request" in
          *'"id":"34cea679-a858-4171-937d-032b4d70d4d8"'*) cpu=4 memory=8192 ;;
          *'"id":"017fd297-0ae9-450d-bdeb-12481d869ce1"'*) editable=false ;;
        esac
        tuning='{"model":"host-passthrough","pins":[[0,12],[1,13]],"shares":200,"percent":150,"softMiB":1024,"weight":400,"disks":[{"read":80,"write":40,"readIOPS":3000,"writeIOPS":2000}],"nics":[]}'
        cat <<JSON
{
  "resourceInfo":{"host":{"stamp":"caps","models":["host-passthrough","host-model","EPYC","default"],"hostModel":"EPYC",
    "cores":[{"socket":0,"core":0,"threads":[0,12]},{"socket":0,"core":1,"threads":[1,13]},{"socket":0,"core":2,"threads":[2,14]},{"socket":0,"core":3,"threads":[3,15]},{"socket":0,"core":4,"threads":[4,16]},{"socket":0,"core":5,"threads":[5,17]},{"socket":0,"core":6,"threads":[6,18]},{"socket":0,"core":7,"threads":[7,19]},{"socket":0,"core":8,"threads":[8,20]},{"socket":0,"core":9,"threads":[9,21]},{"socket":0,"core":10,"threads":[10,22]},{"socket":0,"core":11,"threads":[11,23]}],"maximum":256,"unified":true,"tc":true,"controllers":["io","memory","cpu"]},
    "editable":$editable,"locked":[],"disks":["vda","vdb"],"nics":["default"],"cpu":$cpu,"memory":$memory,"tuning":$tuning},
  "shareSupport":{"virtiofs":true,"nineP":true,"virtioReadonly":true},
  "pci":{"status":"","groups":[
    {"id":"111111111111111111111111","number":16,"token":"pci0","owner":"","ownerName":"","live":false,"managed":false,"reason":"","members":[{"name":"NVIDIA Corporation GeForce RTX 4060 Ti","code":"10de:2803","kind":"gpu","driver":"nvidia","reason":"","slot":"0000:01:00.0"},{"name":"NVIDIA Corporation High Definition Audio","code":"10de:22bd","kind":"media","driver":"snd_hda_intel","reason":"","slot":"0000:01:00.1"}]},
    {"id":"222222222222222222222222","number":24,"token":"pci1","owner":"017fd297-0ae9-450d-bdeb-12481d869ce1","ownerName":"debian-build","live":true,"managed":true,"reason":"","members":[{"name":"Intel Corporation Ethernet Controller I225-V","code":"8086:15f3","kind":"network","driver":"vfio-pci","reason":"","slot":"0000:02:00.0"}]},
    {"id":"333333333333333333333333","number":8,"token":"pci2","owner":"","ownerName":"","live":false,"managed":false,"reason":"storage","members":[{"name":"Samsung Electronics NVMe SSD Controller","code":"144d:a80a","kind":"storage","driver":"nvme","reason":"storage","slot":"0000:03:00.0"}]},
    {"id":"444444444444444444444444","number":12,"token":"pci3","owner":"","ownerName":"","live":false,"managed":false,"reason":"network","members":[{"name":"Realtek RTL8125 2.5GbE Controller","code":"10ec:8125","kind":"network","driver":"r8169","reason":"network","slot":"0000:04:00.0"}]},
    {"id":"555555555555555555555555","number":21,"token":"pci4","owner":"","ownerName":"","live":false,"managed":false,"reason":"boot","members":[{"name":"Advanced Micro Devices, Inc. [AMD/ATI] Raphael","code":"1002:164e","kind":"gpu","driver":"amdgpu","reason":"boot","slot":"0000:05:00.0"}]},
    {"id":"666666666666666666666666","number":2,"token":"pci5","owner":"","ownerName":"","live":false,"managed":false,"reason":"system","members":[{"name":"Advanced Micro Devices, Inc. PCI Express Root Port","code":"1022:14da","kind":"bridge","driver":"pcieport","reason":"system","slot":"0000:06:00.0"}]}
  ]},
  "usb":[
    {"id":"11111111111111111111111111111111","token":"t0","name":"Zigbee USB Coordinator","port":"1-1","code":"10c4:ea60","family":"other","speed":"12","owner":"017fd297-0ae9-450d-bdeb-12481d869ce1","ownerName":"debian-build","reason":"","live":true,"saved":true,"managed":true,"input":false,"hasSerial":true},
    {"id":"22222222222222222222222222222222","token":"t1","name":"SanDisk Extreme Portable SSD","port":"1-2","code":"0781:5591","family":"storage","speed":"5000","owner":"","ownerName":"","reason":"storage","live":false,"saved":false,"managed":true,"input":false,"hasSerial":true},
    {"id":"33333333333333333333333333333333","token":"t2","name":"Logitech USB Receiver","port":"1-3","code":"046d:c534","family":"input","speed":"12","owner":"","ownerName":"","reason":"","live":false,"saved":false,"managed":true,"input":true,"hasSerial":false},
    {"id":"44444444444444444444444444444444","token":"t3","name":"USB Serial Converter","port":"1-4","code":"0403:6001","family":"other","speed":"","owner":"34cea679-a858-4171-937d-032b4d70d4d8","ownerName":"windows-lab","reason":"missing","live":false,"saved":true,"managed":true,"input":false,"hasSerial":true},
    {"id":"55555555555555555555555555555555","token":"t4","name":"USB Camera","port":"1-5","code":"05a9:2640","family":"video","speed":"12","owner":"","ownerName":"","reason":"","live":false,"saved":false,"managed":true,"input":false,"hasSerial":true},
    {"id":"66666666666666666666666666666666","token":"t5","name":"USB 10/100/1000 LAN","port":"1-6","code":"0bda:8153","family":"network","speed":"5000","owner":"","ownerName":"","reason":"network","live":false,"saved":false,"managed":true,"input":false,"hasSerial":true}
  ],
  "machines": [
    {"id":"017fd297-0ae9-450d-bdeb-12481d869ce1","stamp":"token","name":"debian-build","state":"running","boot":1,"videoModel":"virtio",
     "firmware":"BIOS","adapters":[{"name":"default","model":"virtio","mac":"52:54:00:11:12:ab"}],
     "usbReady":true,"usbAssigned":true,"usbSaved":1,
     "pciAssigned":true,"pciManaged":true,"pciGuest":true,
     "guestAgent":true,"agentConfig":"ready","agentChannel":"ready","windowsHint":false,"shares":[
       {"id":"docs","path":"/mnt/Hole/Projects/Документация","tag":"docs","method":"virtiofs","readonly":true,"managed":true,"live":true},
       {"id":"exchange","path":"/mnt/Hole/Exchange","tag":"exchange","method":"9p","readonly":false,"managed":true,"live":true}],
     "active":true,"persistent":true,"auto":true,"serial":true,"cpu":2,"memory":2048,"rss":870400,"cpuTime":1500000000,
     "disk":256,"net":32,"disks":[{"device":"vda","kind":"disk","path":"/mnt/Hole/VirtualMachines/images/debian.qcow2"}],
     "networks":["default"],"vncClipboard":true,"display":{"kind":"vnc","port":$display}},
    {"id":"34cea679-a858-4171-937d-032b4d70d4d8","stamp":"token2","name":"windows-lab","state":"off","boot":-1,"videoModel":"vga",
     "firmware":"UEFI","adapters":[],
     "usbReady":true,"usbAssigned":false,"usbSaved":1,
     "pciAssigned":false,"pciManaged":false,"pciGuest":true,
     "agentChannel":"ready","agentConfig":"ready","windowsHint":true,
     "active":false,"persistent":true,"auto":false,"serial":true,"cpu":4,"memory":8192,"disks":[],"networks":[]}
  ],
  "networks":[{"id":"net","stamp":"n","name":"default","mode":"nat","bridge":"virbr0","address":"192.168.122.1","dhcp":"192.168.122.2 – 192.168.122.254","active":true,"auto":true}],
  "pools":[{"id":"pool","stamp":"p","name":"VM","path":"/mnt/Hole/VirtualMachines/images","active":true,"auto":true,"usable":true,"capacity":8000000000,"available":4000000000}],
  "files":[{"id":"/mnt/Hole/VirtualMachines/images/debian.iso","pool":"pool","stamp":"s","bytes":1095400000,"iso":true}],
  "templates":[
    {"id":"base","pool":"pool","stamp":"v1","name":"Debian Web","mode":"template","cpu":4,"memory":8192,"size":0,"windows":false,"efi":true,"network":"","graphics":"vnc","vncClipboard":false,"user":"","image":"","imageStamp":"","sourcePool":"","date":1797953400,"driveCount":2,"bytes":15272000000,"targets":["vda","vdb"],"tuning":$tuning},
    {"id":"preset","pool":"pool","stamp":"v2","name":"Linux Server","mode":"iso","cpu":2,"memory":4096,"size":48,"windows":false,"efi":false,"network":"net","graphics":"vnc","vncClipboard":true,"user":"","image":"/mnt/Hole/VirtualMachines/images/debian.iso","imageStamp":"s","sourcePool":"pool","date":1797953400,"driveCount":0,"bytes":0,"targets":[],"tuning":$tuning}
  ],
  "mounts":[{"id":"/mnt/Hole","device":"8:17","available":4000000000}],"bridges":[],"snapshots":[],"backups":[],"jobs":[],
  "writable":true,"root":false,"kvm":true,"timestamp":1
}
JSON
        ;;
      *) exit 126 ;;
    esac ;;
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
  'redis-cli -e --raw INFO memory'|'LC_ALL=C.UTF-8 redis-cli -e --raw INFO memory') printf 'used_memory:31899100\r\nused_memory_rss:40000241\r\nused_memory_peak:51000100\r\nmem_fragmentation_ratio:1.26\r\n' ;;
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
  'export LC_ALL=C'*'for name in mysql mysqld mariadb; do'*)
    printf '%s\n' 'systemd mariadb.service loaded inactive yes' ;;
  'export LC_ALL=C'*'for name in redis-server redis; do'*)
    printf '%s\n' 'systemd redis-server.service loaded inactive yes' ;;
  'current=$('*'for name in mysql mysqld mariadb; do'*'systemctl --no-ask-password start -- mariadb.service')
    : > "$1/.mysql-running" ;;
  'current=$('*'for name in redis-server redis; do'*'systemctl --no-ask-password start -- redis-server.service')
    : > "$1/.redis-running" ;;
  'LC_ALL=C pg_lsclusters --no-header --start-conf')
    printf '%s\n' '16 archive 5433 online,auto postgres /data/16' '17 main 5432 down,auto postgres /data/17' ;;
  *'systemctl show --no-pager -p Id -p LoadState '*' -- postgresql@17-main.service'*)
    printf '%s\n' 'Id=postgresql@17-main.service' 'LoadState=loaded' 'ActiveState=inactive' 'SubState=dead' 'CanStart=yes' ;;
  'export LC_ALL=C'*'pg_lsclusters --no-header --start-conf'*'systemctl --no-ask-password start -- postgresql@17-main.service')
    : > "$1/.pg-running" ;;
  'psql -X '*|'LC_ALL=C.UTF-8 psql -X '*)
    input=$(cat)
    case "$SSH_ORIGINAL_COMMAND" in
      'LC_ALL=C.UTF-8 psql -X '*)
        if ! test -f "$1/.pg-running"; then
            echo 'psql: error: connection to server on socket "/var/run/postgresql/.s.PGSQL.5432" failed: No such file or directory' >&2
            exit 2
        fi ;;
    esac
    case "$input" in
      *'aclexplode'*) printf 'DATABASE\tCONNECT\nTABLE projects\tSELECT\n' ;;
      *'FROM pg_roles'*) printf 'ops\tLOGIN\t0\t1\nreader\tNOLOGIN\t0\t0\n' ;;
      *'FROM pg_database'*) printf 'projects\tops\t2097152\t0\npostgres\tpostgres\t1048576\t1\n' ;;
      *'FROM pg_stat_user_tables'*) printf 'public.projects\t20\t16384\t1\n' ;;
      *) exit 126 ;;
    esac
    ;;
  'redis-cli -e --raw INFO keyspace') printf '# Keyspace\r\ndb0:keys=3,expires=2,avg_ttl=1320\r\ndb2:keys=1,expires=0,avg_ttl=0\r\n' ;;
  'redis-cli -e -n 0 --json SCAN 0 '*|'LC_ALL=C.UTF-8 redis-cli -e -n 0 --json SCAN 0 '*)
    case "$SSH_ORIGINAL_COMMAND" in
      'LC_ALL=C.UTF-8 '*)
        if ! test -f "$1/.redis-running"; then
            echo 'Could not connect to Redis at 127.0.0.1:6379: Connection refused' >&2
            exit 1
        fi ;;
    esac
    printf '["0",["app:settings","cache:categories","cache:articles"]]\n' ;;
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
    case "$SSH_ORIGINAL_COMMAND" in
      'export LC_ALL=C.UTF-8'*)
        if ! test -f "$1/.mysql-running"; then
            echo "ERROR 2002 (HY000): Can't connect to local server through socket '/run/mysqld/mysqld.sock' (2)" >&2
            exit 1
        fi ;;
    esac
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
  *'NR==1 {for(i=2;i<=9;i++) total+=$i;'*'/proc/stat'*)
    printf 'cpu 1100 525\nMemTotal 8388608\nMemAvailable 3145728\nuptime 153248\n'
    case "$SSH_ORIGINAL_COMMAND" in
      *'/proc/net/dev'*'df -Pk /'*) printf 'SwapTotal 2097152\nSwapFree 2097152\nnet 1300 2600\ndisk 102400000 30000000\n' ;;
    esac
    ;;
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
