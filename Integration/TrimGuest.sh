#!/bin/sh
# Build the isolated x86 guest used by VM_TEST_TRIM=1. Send only its kernel
# and initramfs to the libvirt test container. It has no network interface.
set -eu
[ -f /.dockerenv ] && [ "$(dpkg --print-architecture)" = amd64 ]
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq >&2
apt-get install -y --no-install-recommends --no-remove -- linux-image-amd64 \
    cpio kmod qemu-guest-agent libdrm-tests >/dev/null
cd /
cat > /init <<'INIT'
#!/bin/sh
set -ex
mount -t proc proc /proc
mount -t sysfs sys /sys
mount -t devtmpfs dev /dev
modprobe virtio_pci
modprobe virtio_gpu
modprobe virtio_blk
modprobe virtio_console
modprobe ext4
modprobe 9pnet_virtio
modprobe 9p
modprobe virtiofs
mkdir -p /data /run
sleep 1
mount -t ext4 -o nodiscard /dev/vda /data
exec /usr/sbin/qemu-ga -m virtio-serial -p "$(ls /dev/vport* | head -1)"
INIT
chmod 755 /init
# The general-purpose kernel includes the virtio filesystem modules. Keep
# only their dependencies in the test initramfs.
version=$(basename /usr/lib/modules/*)
{
    find . -xdev \( -path ./tmp -o -path ./var/lib/apt -o -path ./boot -o -path ./usr/share/doc \
        -o -path ./usr/lib/modules -o -path ./usr/share/locale -o -path ./usr/bin/qemu-\* \) -prune -o -print
    find usr/lib/modules -type d
    find usr/lib/modules -maxdepth 2 -name 'modules.*'
    for mod in virtio_pci virtio_gpu virtio_blk virtio_console ext4 9pnet_virtio 9p virtiofs; do
        modprobe -S "$version" --show-depends "$mod"
    done | awk '$1 == "insmod" {print $2}' | sed -e 's@^/lib/@/usr/lib/@' -e 's@^/@@' | sort -u
} | cpio --quiet -o -H newc > /tmp/trim.cpio
cp /boot/vmlinuz-* /tmp/trim-kernel
chmod 644 /tmp/trim-kernel /tmp/trim.cpio
tar -C /tmp -cf - trim-kernel trim.cpio
