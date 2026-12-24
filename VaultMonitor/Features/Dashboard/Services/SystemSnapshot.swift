import Foundation

extension Debian {
    // The menu needs only aggregate CPU ticks, uptime and memory. Do not probe
    // hardware, enumerate devices or start GPU tools while the window is closed.
    private static let aggregateCPU = #"""
    export LC_ALL=C
    awk 'NR==1 {for(i=2;i<=9;i++) total+=$i; printf "cpu %.0f %.0f\n",total,$5+$6; exit}' /proc/stat
    """#

    static let menuSnapshot = aggregateCPU + "\n" + #"""
    awk '/^(MemTotal|MemAvailable):/{print substr($1,1,length($1)-1),$2}' /proc/meminfo
    awk '{print "uptime",$1}' /proc/uptime
    """#

    private static let resources = #"""
    awk '/^(MemTotal|MemAvailable|SwapTotal|SwapFree):/{print substr($1,1,length($1)-1),$2}' /proc/meminfo
    awk '{print "uptime",$1}' /proc/uptime
    awk '$1~/:$/ && $1!="lo:"{rx+=$2; tx+=$10} END{printf "net %.0f %.0f\n",rx,tx}' /proc/net/dev
    df -Pk / | awk 'NR==2{print "disk",$2,$3}'
    """#

    static let widgetSnapshot = aggregateCPU + "\n" + resources

    static let snapshot = #"""
    export LC_ALL=C
    test -r /proc/stat && test -r /proc/meminfo || { echo 'VAULTMONITOR_PROC' >&2; exit 1; }
    release=/etc/os-release
    [ -r "$release" ] || release=/usr/lib/os-release
    printf 'os '; sed -n 's/^PRETTY_NAME=//p' "$release" | tr -d '"'
    printf 'kernel '; uname -r
    printf 'hostname '; hostname
    if [ -S /run/vaultmonitor-agent/history.sock ]; then printf 'agentHistory 1\n'; fi
    awk '/^cpu /{for(i=2;i<=9;i++) total+=$i; printf "cpu %.0f %.0f\n",total,$5+$6}
         /^cpu[0-9]/{cores++; t=0; for(i=2;i<=9;i++) t+=$i; printf "%s %.0f %.0f\n",$1,t,$5+$6}
         END{print "cores",cores+0}' /proc/stat
    awk '$3 ~ /^(sd[a-z]+|hd[a-z]+|x?vd[a-z]+|nvme[0-9]+n[0-9]+|mmcblk[0-9]+|dasd[a-z]+|pmem[0-9]+)$/ {
        printf "io-%s %.0f %.0f\n",$3,$6*512,$10*512
        printf "ops-%s %.0f %.0f\n",$3,$4,$8
    }' /proc/diskstats 2>/dev/null
    for hw in /sys/class/hwmon/hwmon* /sys/class/thermal/thermal_zone*; do
      if [ -r "$hw/name" ]; then read -r sensor < "$hw/name"
      elif [ -r "$hw/type" ]; then read -r sensor < "$hw/type"
      else continue; fi
      case "$sensor" in
        coretemp|k10temp|zenpower|x86_pkg_temp|cpu*|*cpu_thermal|soc_thermal)
          for f in "$hw"/temp*_input "$hw/temp"; do
            if [ -r "$f" ]; then read -r temp < "$f" && printf '%s\n' "$temp"; fi
          done ;;
      esac
    done | awk '$1 ~ /^[0-9]+$/ && $1>max && $1<160000 {max=$1} END{if(max>0)print "temperature",max/1000}'
    awk '{split($4,n,"/");print "load",$1,$2,$3; print "tasks",n[2]}' /proc/loadavg
    """# + "\n" + resources + "\n" + GraphicsSample.snapshot
}
