#!/bin/bash
# Isolated test identities and a non-privileged, loopback-only SSH server.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
# sshd checks every ancestor of authorized_keys. The per-user temporary
# directory is private, even when the copied test scripts live in /tmp.
base=$(cd "$TMPDIR" && pwd -P)
work=$(mktemp -d "$base/vm-test.XXXXXXXX")
cleanup() {
  trap '' TERM
  if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" || true; fi
  rm -rf "$work"
}
pid=''
trap cleanup EXIT
trap 'exit 0' TERM
port=$((49000 + RANDOM % 10000))
if [[ "$#" == 0 ]]; then
  swiftc -target arm64-apple-macosx26.0 -swift-version 6 -module-cache-path .build/modules \
    VaultMonitor/Core/{Localization/Localization,Execution/Command,Security/KeyVault,SSH/SSHConfig,SSH/SSHRequests,SSH/SSHSession,Servers/Server}.swift \
    Integration/Loopback.swift -o "$work/check"
fi
ssh-keygen -q -t ed25519 -N '' -f "$work/host"
ssh-keygen -q -t ed25519 -N test-passphrase -f "$work/client"
ssh-keygen -q -t ed25519 -N '' -f "$work/plain"
cat "$work/client.pub" "$work/plain.pub" > "$work/authorized_keys"
mkdir "$work/files" "$work/local"
display=0
if [[ $# -ge 2 ]]; then
    [[ $2 =~ ^[0-9]{4,5}$ && $2 -ge 5900 && $2 -le 65535 ]] || { echo "Invalid test display port $2" >&2; exit 1; }
    display=$2
fi
cat > "$work/sshd_config" <<EOF
ListenAddress 127.0.0.1
Port $port
HostKey "$work/host"
PidFile "$work/sshd.pid"
AuthorizedKeysFile "$work/authorized_keys"
Subsystem sftp /usr/libexec/sftp-server
ForceCommand /bin/sh "$PWD/Integration/fixture.sh" "$work/files" "$display"
AllowUsers $(id -un)
PasswordAuthentication no
KbdInteractiveAuthentication no
AuthenticationMethods publickey
PermitUserEnvironment no
PermitUserRC no
UsePAM no
EOF
if [[ $display == 0 ]]; then
    echo 'DisableForwarding yes' >> "$work/sshd_config"
else
    # Only the test's own loopback display and optional guest SSH fixture.
    allowed="127.0.0.1:$display"
    if [[ $# == 3 ]]; then
        [[ $3 =~ ^[0-9]{5}$ && $3 -ge 49000 && $3 -lt 59000 ]] || exit 1
        allowed="$allowed 127.0.0.1:$3"
    fi
    cat >> "$work/sshd_config" <<EOF
AllowAgentForwarding no
AllowStreamLocalForwarding no
AllowTcpForwarding local
PermitOpen $allowed
PermitTunnel no
X11Forwarding no
EOF
fi
# This fixture deliberately tests several failed authentications in a row.
if /usr/sbin/sshd -t -f "$work/sshd_config" -o PerSourcePenalties=no 2>/dev/null; then
  echo 'PerSourcePenalties no' >> "$work/sshd_config"
fi
/usr/sbin/sshd -D -e -f "$work/sshd_config" 2>"$work/sshd.log" &
pid=$!
sleep 0.3
fingerprint=$(ssh-keygen -lf "$work/host.pub" | awk '{print $2}')
if ! kill -0 "$pid" 2>/dev/null; then
  cat "$work/sshd.log"
  exit 1
elif [[ "$#" -gt 0 ]]; then
  printf '%s\n%s\n%s\n' "$work" "$port" "$fingerprint" > "$1/ready.tmp"
  mv "$1/ready.tmp" "$1/ready"
  read -r _ || true
elif ! "$work/check" "$work" "$port" "$fingerprint"; then
  cat "$work/sshd.log"
  exit 1
fi
