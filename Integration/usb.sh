#!/bin/bash
# A private Debian hypervisor with QEMU-emulated USB hardware and a second
# QEMU guest. No devices, volumes, host hypervisor or network are forwarded.
set -euo pipefail
cd "$(dirname "$0")/.."
build_usb_test_image() {
docker run --rm --init --platform linux/amd64 debian:trixie-slim sh -ec '
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq >&2
    apt-get install -y --no-install-recommends --no-remove -- python3 python3-libvirt \
        libvirt-daemon-system libvirt-clients qemu-system-x86 qemu-utils iproute2 \
        dbus cpio kmod e2fsprogs pciutils linux-image-amd64 >/dev/null
    cd /
    printf "\nremember_owner = 0\ncgroup_controllers = []\n" >> /etc/libvirt/qemu.conf
    version=$(basename /usr/lib/modules/*)
    {
        find . -xdev \( -path ./tmp -o -path ./boot -o -path ./var/lib/apt -o -path ./usr/lib/modules \
            -o -path ./usr/share/doc -o -path ./usr/share/locale -o -path ./usr/share/man \) -prune -o -print
        find usr/lib/modules -type d
        find usr/lib/modules -maxdepth 2 -name "modules.*"
        for mod in xhci_pci sd_mod usb_storage ext4 vfio_pci vfio_iommu_type1 e1000e; do
            modprobe -S "$version" --show-depends "$mod"
        done | awk "\$1 == \"insmod\" {print \$2}" | sed -e "s@^/lib/@/usr/lib/@" -e "s@^/@@" | sort -u
    } | cpio --quiet -o -H newc > /tmp/usb.cpio
    cp /boot/vmlinuz-* /tmp/Image
    tar -C /tmp -cf - Image usb.cpio
'
}
{
    if [ -n "${VM_USB_BASE:-}" ]; then
        if [ ! -s "$VM_USB_BASE" ]; then build_usb_test_image > "$VM_USB_BASE"; fi
        cat "$VM_USB_BASE"
    else
        build_usb_test_image
    fi
    COPYFILE_DISABLE=1 tar --no-xattrs -cf - VaultMonitor/Features/VM/Scripts/*.py Integration/USB{Init.sh,Tests.py} Integration/PCITests.py
} |
docker run --rm --init -i -e VM_TEST_PCI debian:trixie-slim sh -ec '
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y --no-install-recommends --no-remove -- qemu-system-x86 e2fsprogs cpio >/dev/null
    cd /tmp
    tar --ignore-zeros -xf -
    mkdir -p probe/opt/probe
    cp Integration/USBInit.sh probe/init
    chmod 755 probe/init
    mv VaultMonitor Integration probe/opt/probe/
    (cd probe && find . -print0 | cpio --quiet --null -o -H newc) >> usb.cpio
    truncate -s 32M /tmp/removable
    mkfs.ext4 -q /tmp/removable
    args=""
    marker="USB CHECKS PASSED"
    if [ "$VM_TEST_PCI" = 1 ]; then
        set -- -device intel-iommu,intremap=on,caching-mode=on \
            -device pcie-root-port,id=nicport,chassis=1 -device e1000e,bus=nicport \
            -device pcie-root-port,id=gpuport,chassis=2 \
            -device secondary-vga,bus=gpuport,addr=0.0,multifunction=on \
            -device ich9-intel-hda,bus=gpuport,addr=0.1
        args="intel_iommu=on vaultmonitor.pci=1"
        marker="PCI CHECKS PASSED"
    fi
    timeout 300 qemu-system-x86_64 -machine q35 -accel tcg -cpu max -m 2560 -smp 2 "$@" \
        -nodefaults -serial stdio -display none -no-reboot -nic none \
        -device qemu-xhci,id=hostusb -device usb-tablet,bus=hostusb.0,port=1 \
        -device usb-tablet,bus=hostusb.0,port=2 \
        -drive if=none,file=/tmp/removable,format=raw,id=disk \
        -device usb-storage,bus=hostusb.0,port=3,drive=disk,serial=VM-USB-test \
        -kernel /tmp/Image -initrd /tmp/usb.cpio \
        -append "console=ttyS0 quiet panic=1 rdinit=/init vaultmonitor.usb=1 $args" | tee /tmp/output
    grep -q "$marker" /tmp/output
'
