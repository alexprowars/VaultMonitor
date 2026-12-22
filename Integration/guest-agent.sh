#!/bin/bash
# Exercise the exact bundled installer in an x86 Debian guest with systemd.
# All apt sources inside the guest are local. No NIC, mounts or forwarded ports.
set -euo pipefail
cd "$(dirname "$0")/.."
docker run --rm --init --platform linux/amd64 -i debian:trixie-slim sh -ec '
    cat >/service.sh
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq >&2
    apt-get install -y --no-install-recommends --no-remove -- systemd systemd-sysv dbus udev sudo \
        cpio kmod linux-image-amd64 qemu-guest-agent >/dev/null
    mkdir /repo
    cd /repo
    apt-get download qemu-guest-agent >&2
    apt-get remove -y qemu-guest-agent >/dev/null
    deb=$(ls *.deb)
    {
        dpkg-deb -f "$deb"
        echo "Filename: $deb"
        echo "Size: $(stat -c %s "$deb")"
        echo "SHA256: $(sha256sum "$deb" | cut -d" " -f1)"
        echo
    } >Packages
    mv /etc/apt/sources.list.d /etc/apt/original
    mkdir /etc/apt/sources.list.d
    echo "deb [trusted=yes] file:/repo ./" >/etc/apt/sources.list
    useradd --create-home qa
    echo "qa ALL=(ALL) NOPASSWD: ALL" >/etc/sudoers.d/qa
    cat >/check <<\EOF
#!/bin/sh
set -ex
modprobe virtio_pci
modprobe virtio_console
udevadm settle --timeout=20
uuid=017fd297-0ae9-450d-bdeb-12481d869ce1
test -c /dev/virtio-ports/org.qemu.guest_agent.0
test "$(cat /sys/class/dmi/id/product_uuid)" = "$uuid"
if /bin/sh /service.sh install 34cea679-a858-4171-937d-032b4d70d4d8; then exit 1; fi
if command -v qemu-ga; then exit 1; fi
runuser -u qa -- sudo -- /bin/sh /service.sh install "$uuid"
/bin/sh /service.sh diagnose "$uuid"
/bin/sh /service.sh stop "$uuid"
if systemctl is-active --quiet qemu-guest-agent; then exit 1; fi
/bin/sh /service.sh start "$uuid"
/bin/sh /service.sh restart "$uuid"
systemctl is-active --quiet qemu-guest-agent
if echo n | /bin/sh /service.sh remove "$uuid"; then exit 1; fi
systemctl is-active --quiet qemu-guest-agent
echo y | /bin/sh /service.sh remove "$uuid"
if command -v qemu-ga || systemctl is-active --quiet qemu-guest-agent; then exit 1; fi
echo GUEST SERVICE PASSED
EOF
    cat >/etc/systemd/system/guest-check.service <<\EOF
[Unit]
After=dbus.service systemd-udevd.service
Wants=dbus.service systemd-udevd.service
SuccessAction=poweroff
FailureAction=poweroff
[Service]
Type=oneshot
TimeoutStartSec=240
ExecStart=/bin/sh /check
StandardOutput=tty
StandardError=tty
TTYPath=/dev/ttyS0
EOF
    cd /
    version=$(basename /usr/lib/modules/*)
    {
        find . -xdev \( -path ./.dockerenv -o -path ./tmp -o -path ./boot -o -path ./var/lib/apt \
            -o -path ./usr/lib/modules -o -path ./usr/share/doc -o -path ./usr/share/locale \) -prune -o -print
        find usr/lib/modules -type d
        find usr/lib/modules -maxdepth 2 -name "modules.*"
        for mod in virtio_pci virtio_console; do
            modprobe -S "$version" --show-depends "$mod"
        done | sed -n "s@^insmod \\([^ ]*\\).*@\\1@p" | sed -e "s@^/lib/@/usr/lib/@" -e "s@^/@@" | sort -u
    } | cpio --quiet -o -H newc > /tmp/guest.cpio
    cp /boot/vmlinuz-* /tmp/Image
    tar -C /tmp -cf - Image guest.cpio
' < VaultMonitor/Features/VM/Scripts/VMGuestService.sh |
docker run --rm --init -i debian:trixie-slim sh -ec '
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y --no-install-recommends --no-remove -- qemu-system-x86 >/dev/null
    tar -C /tmp -xf -
    timeout 285 qemu-system-x86_64 -machine q35 -cpu max -accel tcg -m 1800 -smp 2 \
        -uuid 017fd297-0ae9-450d-bdeb-12481d869ce1 -nographic -no-reboot -nic none \
        -chardev socket,id=qga,path=/tmp/qga,server=on,wait=off -device virtio-serial-pci \
        -device virtserialport,chardev=qga,name=org.qemu.guest_agent.0 \
        -kernel /tmp/Image -initrd /tmp/guest.cpio \
        -append "console=ttyS0 quiet rdinit=/lib/systemd/systemd systemd.unit=guest-check.service" \
        | tee /tmp/output
    grep -q "GUEST SERVICE PASSED" /tmp/output
'
