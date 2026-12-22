#!/bin/bash
# Test the production inventory on clean hosts, then install real packages
# inside disposable containers. No SSH, host mounts or published ports.
set -euo pipefail
cd "$(dirname "$0")/.."
for image in ubuntu:26.04 ubuntu:24.04 debian:trixie-slim; do
    echo "Testing $image"
    COPYFILE_DISABLE=1 tar --no-xattrs -cf - VaultMonitor/Features/Packages/ServerSoftware.swift VaultMonitor/Features/SSL/Scripts/*.py Integration/CertificateFixture.py Integration/SoftwareContainerTests.py |
        docker run --rm --init -i -e VM_DISPOSABLE_SOFTWARE=1 "$image" sh -ec '
            cd /tmp
            tar -xf -
            export DEBIAN_FRONTEND=noninteractive
            sed -n "/static let command = #\"\"\"/,/\"\"\"#/p" VaultMonitor/Features/Packages/ServerSoftware.swift | sed "1d;\$d;s/^    //" > probe.sh
            sh -e probe.sh > before
            grep -E "^(ID|VERSION_ID)=" before
            grep -qx VM_SOFTWARE_END before
            if grep -q fail2ban before; then exit 1; fi
            apt-get update -qq
            if grep -qx ID=ubuntu before; then extras="docker-compose-v2 mysql-server"; else extras="docker-compose mariadb-server"; fi
            apt-get -s install --no-remove -- fail2ban nginx php-fpm samba samba-common-bin samba-vfs-modules acl certbot python3-certbot-nginx redis-server redis-tools postgresql postgresql-client $extras ufw iperf3 docker.io smartmontools cron libfcgi-bin python3 iproute2 dmidecode >/dev/null
            apt-get install -y --no-install-recommends --no-remove -- python3 fail2ban nginx certbot openssl >/dev/null
            sh -e probe.sh > after
            for pkg in fail2ban nginx certbot python3; do grep -qx "pkg=$pkg" after; done
            for tool in fail2ban-client nginx certbot python3; do grep -qx "tool=$tool" after; done
            grep -qx VM_SOFTWARE_END after
            echo "Package detection passed"
            python3 -I Integration/SoftwareContainerTests.py
        '
done
