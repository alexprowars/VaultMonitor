#!/bin/bash
# Real Debian services, no host mounts, no exposed ports and no ACME requests.
set -euo pipefail
cd "$(dirname "$0")/.."
COPYFILE_DISABLE=1 tar -cf - VaultMonitor/Features/{History,WebServers,Services,SSL}/Scripts/*.py VaultMonitor/Features/Databases/Scripts/MySQLSettings.py Integration/CertificateFixture.py Integration/ProjectContainerTests.py |
    docker run --rm --init -i -e VM_DISPOSABLE_WEB=1 -e VM_TEST_WORDPRESS -e VM_TEST_RUNTIME -e VM_TEST_LARAVEL debian:trixie-slim sh -ec '
        cd /tmp
        tar -xf -
        cp VaultMonitor/Features/*/Scripts/*.py /tmp/
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -qq
        apt-get install -y --no-install-recommends python3 php8.4-fpm php8.4-cli php8.4-opcache libfcgi-bin nginx openssl mariadb-server postgresql >/dev/null
        if [ "$VM_TEST_RUNTIME" = 1 ]; then
            apt-get install -y --no-install-recommends nodejs systemd supervisor certbot >/dev/null
            supervisord -c /etc/supervisor/supervisord.conf
        fi
        if [ "$VM_TEST_LARAVEL" = 1 ]; then
            apt-get install -y --no-install-recommends composer ca-certificates unzip php8.4-curl php8.4-mbstring php8.4-xml php8.4-sqlite3 php8.4-mysql php8.4-pgsql >/dev/null
        fi
        if [ "$VM_TEST_WORDPRESS" = 1 ]; then
            apt-get install -y --no-install-recommends php8.4-mysql php8.4-zip php8.4-curl curl ca-certificates gpg gpgv >/dev/null
            src=https://raw.githubusercontent.com/wp-cli/builds/gh-pages
            curl -fsSL --max-time 60 "$src/wp-cli.pgp" -o wp-cli.pgp
            curl -fsSL --max-time 60 "$src/phar/wp-cli.phar" -o wp-cli.phar
            curl -fsSL --max-time 60 "$src/phar/wp-cli.phar.asc" -o wp-cli.phar.asc
            gpg --batch --dearmor --output wp-cli.gpg wp-cli.pgp
            gpgv --keyring /tmp/wp-cli.gpg wp-cli.phar.asc wp-cli.phar
            install -m 755 wp-cli.phar /usr/local/bin/wp
        fi
        mkdir -p /run/php
        php-fpm8.4 -D
        nginx
        service mariadb start
        service postgresql start
        python3 -I Integration/ProjectContainerTests.py
    '
