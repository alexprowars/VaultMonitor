#!/bin/bash
# Test against Debian's real php-fpm -t without a host mount or published port.
set -euo pipefail
cd "$(dirname "$0")/.."
COPYFILE_DISABLE=1 tar -cf - VaultMonitor/Features/History/Scripts/ConfigStore.py VaultMonitor/Features/WebServers/Scripts/FPMTool.py Integration/FPMContainerTests.py |
    docker run --rm --init -i -e VM_DISPOSABLE_FPM=1 debian:trixie-slim sh -ec '
        cd /tmp
        tar -xf -
        cat VaultMonitor/Features/History/Scripts/ConfigStore.py VaultMonitor/Features/WebServers/Scripts/FPMTool.py > /tmp/FPMTool.py
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -qq
        apt-get install -y --no-install-recommends python3 php8.4-fpm >/dev/null
        python3 -I Integration/FPMContainerTests.py
    '
