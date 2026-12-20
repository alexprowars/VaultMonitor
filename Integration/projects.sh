#!/bin/bash
# Real Debian services, no host mounts, no exposed ports and no ACME requests.
set -euo pipefail
cd "$(dirname "$0")/.."
COPYFILE_DISABLE=1 tar -cf - VaultMonitor/Features/{History,WebServers}/Scripts/*.py Integration/ProjectContainerTests.py |
    docker run --rm --init -i -e VM_DISPOSABLE_WEB=1 debian:trixie-slim sh -ec '
        cd /tmp
        tar -xf -
        cp VaultMonitor/Features/*/Scripts/*.py /tmp/
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -qq
        apt-get install -y --no-install-recommends python3 php8.4-fpm php8.4-cli php8.4-opcache libfcgi-bin nginx openssl mariadb-server postgresql >/dev/null
        mkdir -p /run/php
        php-fpm8.4 -D
        nginx
        service mariadb start
        service postgresql start
        python3 -I Integration/ProjectContainerTests.py
    '
