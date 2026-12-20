#!/bin/bash
# Real Debian Samba and an SMB client on the same container loopback.
# No host filesystems, published ports, server profiles or SSH keys.
set -euo pipefail
cd "$(dirname "$0")/.."
COPYFILE_DISABLE=1 tar -cf - VaultMonitor/Features/History/Scripts/ConfigStore.py VaultMonitor/Features/Samba/Scripts/SambaTool.py VaultMonitor/Features/Samba/Scripts/SambaStatus.py Integration/SambaContainerTests.py |
    docker run --rm --init -i -e VM_DISPOSABLE_SAMBA=1 debian:trixie-slim sh -ec '
        cd /tmp
        tar -xf -
        cat VaultMonitor/Features/History/Scripts/ConfigStore.py VaultMonitor/Features/Samba/Scripts/SambaTool.py > /tmp/SambaTool.py
        cp VaultMonitor/Features/Samba/Scripts/SambaStatus.py /tmp/
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -qq
        apt-get install -y --no-install-recommends python3 samba samba-vfs-modules smbclient acl cron >/dev/null
        service cron start
        smbd -D
        smbcontrol smbd ping
        python3 -I Integration/SambaContainerTests.py
    '
