#!/bin/bash
# Real systemd in a disposable emulated Debian machine. No host paths,
# devices, privileged container, SSH account or forwarded ports.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 Agent/build.py .build/agent/payload
case "${1:-$(uname -m)}" in
    amd64|x86_64) arch=amd64; pkg=x86; console=ttyS0 ;;
    arm64|aarch64) arch=arm64; pkg=arm; console=ttyAMA0 ;;
    *) exit 2 ;;
esac
# Build the guest for the selected CPU. Run QEMU itself natively, even
# when testing the x86-64 payload from an Apple silicon Mac.
COPYFILE_DISABLE=1 tar --no-xattrs -cf - VaultMonitor/Features/Agent/Scripts/AgentTool.py \
    Integration/AgentTests.py .build/agent/payload |
docker run --rm --init --platform "linux/$arch" -e console="$console" -i debian:trixie-slim sh -ec '
    mkdir /opt/probe
    cd /opt/probe
    tar -xf -
    export DEBIAN_FRONTEND=noninteractive
    arch=$(dpkg --print-architecture)
    apt-get update -qq >&2
    apt-get install -y --no-install-recommends --no-remove -- python3 systemd systemd-sysv \
       dbus sudo cpio linux-image-cloud-$arch >/dev/null
    cat >/etc/systemd/system/agent-check.service <<EOF
[Unit]
Description=Test VaultMonitor Agent
Wants=dbus.service
After=dbus.service
SuccessAction=poweroff
FailureAction=poweroff
[Service]
Type=oneshot
TimeoutStartSec=240
WorkingDirectory=/opt/probe
ExecStart=/usr/bin/python3 -I -u Integration/AgentTests.py
StandardOutput=tty
StandardError=tty
TTYPath=/dev/$console
EOF
    cd /
    find . -xdev \( -path ./.dockerenv -o -path ./tmp -o -path ./boot -o -path ./var/lib/apt -o -path ./usr/lib/modules \
        -o -path ./usr/share/doc -o -path ./usr/share/locale -o -path "./usr/bin/qemu-*" \) -prune \
        -o -print0 | cpio --quiet --null -o -H newc > /tmp/agent.cpio
    kernel=$(ls /boot/vmlinuz-* | head -1)
    if [ "$arch" = arm64 ] && gzip -t "$kernel" 2>/dev/null; then
        gzip -dc "$kernel" > /tmp/Image
    else
        cp "$kernel" /tmp/Image
    fi
    tar -C /tmp -cf - Image agent.cpio
' |
docker run --rm --init -i -e pkg="$pkg" -e console="$console" debian:trixie-slim sh -ec '
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y --no-install-recommends --no-remove -- qemu-system-$pkg >/dev/null
    tar -C /tmp -xf -
    case "$pkg" in
      arm) qemu="qemu-system-aarch64 -machine virt -cpu max" ;;
      x86) qemu="qemu-system-x86_64 -machine q35 -cpu max" ;;
    esac
    timeout 285 $qemu -accel tcg -m 1536 -smp 2 -nographic -no-reboot -nic none \
        -kernel /tmp/Image -initrd /tmp/agent.cpio \
        -append "console=$console quiet rdinit=/lib/systemd/systemd systemd.unit=agent-check.service vaultmonitor.test=1" \
        | tee /tmp/output
    grep -q "AGENT CHECKS PASSED" /tmp/output
'
