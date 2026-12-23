[VaultMonitor](../../README.md#english) · [All guides](../README.md) · [Русский](README.ru.md)

# Storage

Use **Disks and Partitions** to find a device, **Mount Points** for space usage and **systemd** for persistent and on-demand mounts.

![Physical disks and partitions with filesystems, mount paths and available mount actions](../screenshots/storage.png)

## Identify the volume

Search by device, path or filesystem. Check the model, capacity and mounted paths in the inspector. Use the disk’s **SMART** button for health, temperature and power-on hours where supported. This needs `smartctl` and device access. An unavailable status means the drive could not report a health result.

For a nearly full filesystem select its **Mount Points** row and compare the source, used and available bytes. Check the actual mount before writing VM images or backups to a directory.

## Mount a partition

Choose **Mount** next to a partition. VaultMonitor can start an existing `.mount` unit. For an unused partition with a UUID, choose an empty directory and a method.

| Method | Result |
| --- | --- |
| Temporary | Mounts the partition for the current system session. |
| systemd · .mount | Creates a unit under `/etc/systemd/system` using the UUID and starts it. |
| systemd · .automount | Creates both units and starts the trigger. Accessing the directory mounts the filesystem. Enable the `.automount` unit at boot for this behavior. |

New mounts default to read-only and use `nosuid,nodev`. VaultMonitor checks the device, UUID, filesystem and mount point. It can create the final directory. New units are checked with `systemd-analyze verify`. Existing unit files are preserved.

## Unmount or change startup

Finish transfers and stop jobs using the volume. Select **Unmount**, choose the exact path if there are several, then check the device and affected units. The app stops the matching active mount and automount trigger. It does not force unmounts.

In **systemd**, include transient mounts if needed. Start or stop a unit or use its menu to change startup. To resume on-demand mounting, start `.automount`.

## Related guides

[Files](../files/README.md) · [Samba](../samba/README.md) · [Virtual machines](../vm/README.md) · [Cron](../cron/README.md)
