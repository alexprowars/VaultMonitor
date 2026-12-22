#!/bin/sh
# Invoked only by the nested guest SSH client, as root or through sudo.
set -eu
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH
fail() { printf '%s\n' "$1" >&2; exit 1; }

action=$1
expected=$2
case "$action" in
    install|start|stop|restart|remove|diagnose) ;;
    *) fail "Unknown guest operation." ;;
esac
[ -r /sys/class/dmi/id/product_uuid ] || fail "No SMBIOS UUID. Cannot verify the guest."
actual=$(tr 'A-F' 'a-f' < /sys/class/dmi/id/product_uuid)
[ -n "$expected" ] && [ "$actual" = "$expected" ] || fail "VM UUID mismatch. Check the guest SSH address."
[ -d /run/systemd/system ] || fail "This guest requires systemd."
[ -r /etc/os-release ] || fail "Cannot identify the guest OS."
. /etc/os-release
unit=qemu-guest-agent.service
port=/dev/virtio-ports/org.qemu.guest_agent.0
printf 'VM %s\n%s\n' "$actual" "$PRETTY_NAME"
case "$ID" in
    debian|ubuntu) manager=apt ;;
    fedora) manager=dnf ;;
    *) fail "Supported guests: Debian, Ubuntu and Fedora." ;;
esac

case "$action" in
    diagnose)
        if [ -c "$port" ]; then printf '%s connected\n' "$port"; else printf '%s missing\n' "$port"; fi
        if [ "$manager" = apt ]; then
            dpkg-query -W qemu-guest-agent || true
        else
            rpm -q qemu-guest-agent || true
        fi
        systemctl --no-pager status "$unit" || true
        exec journalctl -u "$unit" -n 40 --no-pager ;;
    remove)
        # Keep the transaction interactive so dependency changes are visible.
        if [ "$manager" = apt ]; then
            apt-get -o APT::Get::AutomaticRemove=false remove qemu-guest-agent
            if dpkg-query -s qemu-guest-agent 2>/dev/null | grep -q '^Status: .* installed$'; then
                fail "The package is still installed."
            fi
        else
            dnf --setopt=clean_requirements_on_remove=False remove qemu-guest-agent
            if rpm -q --quiet qemu-guest-agent; then fail "The package is still installed."; fi
        fi
        # A package hook can leave the old process alive (e.g. policy-rc.d).
        # Never stop the service before the user has confirmed removal.
        if systemctl is-active --quiet "$unit"; then systemctl stop "$unit"; fi
        exit 0 ;;
    stop)
        exec systemctl stop "$unit" ;;
esac

[ -c "$port" ] || fail "Missing guest agent port. Check virtio-serial and the VM channel."
if [ "$action" = install ]; then
    if [ "$manager" = apt ]; then
        apt-get update
        apt-get install -y --no-install-recommends --no-remove qemu-guest-agent
    else
        dnf install -y qemu-guest-agent
    fi
    # Debian's device-activated unit can be static. Do not enable a static unit.
    if [ "$(systemctl is-enabled "$unit" 2>/dev/null || true)" = disabled ]; then
        systemctl enable "$unit"
    fi
    action=restart
fi
systemctl "$action" "$unit"
systemctl is-active "$unit"
