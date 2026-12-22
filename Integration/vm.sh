#!/bin/bash
# This container uses software emulation. No host paths, ports or KVM device.
# libvirtd sets thread affinity for a separate, unprivileged QEMU account.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 Agent/build.py .build/agent/payload
{
    COPYFILE_DISABLE=1 tar --no-xattrs -cf - .build/agent/payload Agent/guests.py VaultMonitor/Features/VM/Scripts/*.py VaultMonitor/Features/Packages/ServerSoftware.swift Integration/VM{,Container,Import}Tests.py Integration/ISOTests.py
    if [ "${VM_TEST_TRIM:-0}" = 1 ]; then
        docker run --rm --init --platform linux/amd64 -i debian:trixie-slim sh < Integration/TrimGuest.sh
    fi
} |
    docker run --rm --init --cap-add=SYS_NICE -i -e VM_DISPOSABLE_QEMU=1 debian:trixie-slim sh -ec '
        cd /tmp
        tar --ignore-zeros -xf -
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -qq
        apt-get install -y --no-install-recommends --no-remove -- python3 python3-libvirt \
            dbus libvirt-daemon-system libvirt-clients qemu-system-x86 \
            qemu-utils qemu-system-modules-spice cloud-image-utils ovmf swtpm swtpm-tools virt-install \
            libxml2-utils iproute2 e2fsprogs virtiofsd zstd lzop >/dev/null
        sed -n "/static let command = #\"\"\"/,/\"\"\"#/p" VaultMonitor/Features/Packages/ServerSoftware.swift | sed "1d;\$d;s/^    //" > probe.sh
        sh -e probe.sh > after
        for pkg in python3 python3-libvirt libvirt-daemon-system libvirt-clients qemu-system-x86 qemu-utils \
                   qemu-system-modules-spice cloud-image-utils ovmf swtpm swtpm-tools virt-install virtiofsd; do
            grep -qx "pkg=$pkg" after
        done
        python3 -I Integration/VMTests.py
        # Container filesystems lack trusted xattrs and delegated cgroups.
        printf "\nremember_owner = 0\ncgroup_controllers = []\n" >> /etc/libvirt/qemu.conf
        mkdir -p /run/dbus
        dbus-daemon --system --fork
        virtlogd -d
        libvirtd -d
        timeout 240 python3 -I -u Integration/VMContainerTests.py
    '
