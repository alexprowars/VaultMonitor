#!/bin/sh
# PID 1 on the disposable hypervisor.
set -eu
[ "$$" = 1 ]
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin HOME=/root LC_ALL=C
mount -t proc proc /proc
grep -qw 'vaultmonitor.usb=1' /proc/cmdline
mount -t sysfs sys /sys
mount -t devtmpfs dev /dev
mkdir -p /dev/pts /dev/shm /run /tmp /mnt /var/log/libvirt/qemu
mount -t devpts devpts /dev/pts
mount -t tmpfs tmpfs /run
mount -t tmpfs tmpfs /dev/shm
mount -t cgroup2 none /sys/fs/cgroup
chmod 1777 /tmp
mkdir -p /run/dbus
modprobe xhci_pci
modprobe sd_mod
modprobe usb_storage
modprobe ext4
if grep -qw 'vaultmonitor.pci=1' /proc/cmdline; then
    modprobe e1000e
    lspci -nnk
    ls /sys/kernel/iommu_groups/
fi
ip link set lo up
# This minimal kernel has no nftables modules. libvirtd probes the local
# iptables version even on an offline fixture with no network interfaces.
update-alternatives --set iptables /usr/sbin/iptables-legacy
update-alternatives --set ip6tables /usr/sbin/ip6tables-legacy
dbus-daemon --system --fork
virtlogd &
LIBVIRT_LOG_OUTPUTS="3:stderr" libvirtd &
daemon=$!
for i in $(seq 1 60); do
    if [ -S /run/libvirt/libvirt-sock ]; then break; fi
    kill -0 "$daemon" 2>/dev/null || break
    sleep 1
done
cd /opt/probe
test=USBTests
if grep -qw 'vaultmonitor.pci=1' /proc/cmdline; then test=PCITests; fi
if ! python3 -I -u "Integration/$test.py"; then
    tail -n 40 /var/log/libvirt/qemu/*.log /var/log/libvirt/libvirtd.log || true
fi
sync
echo o >/proc/sysrq-trigger
exec sleep 30
