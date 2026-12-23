[VaultMonitor](../../README.md#english) · [All guides](../README.md) · [Русский](README.ru.md)

# Samba

Open an existing share in Finder or publish a server directory. The server needs Python 3, Samba utilities including `testparm` and a running `smbd`. Install `acl` for POSIX ACLs and `samba-vfs-modules` for Mac integration and recycling. Administration typically requires root access.

![Shares, access modes, allowed users and a Time Machine destination](../screenshots/samba.png)

## Publish a folder

1. Choose **Samba → Shares → New share** or use the Samba action on a remote directory in **Files**. Select the directory over SFTP and enter a share name.
2. Add users and groups, for example `ops @media`. New shares default to read-only with Mac compatibility enabled and guest access off. Check any inherited `valid users` list.
3. Review the proposal and confirm. VaultMonitor checks a temporary configuration, backs up the original under `/var/backups/vaultmonitor-smb-*.bak` and asks Samba to reload. It attempts to roll back on reload failure.
4. Open the share in Finder or copy its address, for example `smb://atlas.example.org/Media`. If an SSH alias does not resolve on the Mac, set a reachable SMB hostname or IP for this profile.

Finder authenticates directly to SMB. Mounted shares stay connected after SSH closes. The app edits simple sections of `/etc/samba/smb.conf`. Included, special or complex sections can be read-only. Disabling sets `available = no`. Removing a share keeps the underlying directory, files and recycle bin.

## Diagnose access

- In **Users**, set up Samba access for an existing Linux account, change the SMB password or disable access. Passwords go to `smbpasswd` over SSH and are kept out of the profile.
- Review global and share-level `valid users` in settings. A share can inherit or replace the global list. Other Samba rules and filesystem permissions still apply. Review encryption, Apple extensions and file filters before changing global defaults.
- In **Access matrix**, select a cell to compare calculated rules with directory traversal, read and write checks for that Linux user. This does not test an SMB login or every child path. Review the directory ACL and its mask.
- `force user` and `force group` control the filesystem identity after authentication. Existing ownership stays unchanged. **Connections** shows clients, open files and locks with `smbstatus` access. Save open documents before disconnecting a client.

## Time Machine

The wizard creates a private `0700` directory for an active account. Set the capacity advertised to macOS, for example `500G`. Use a filesystem quota for a hard limit. Check Bonjour discovery if Samba and Avahi advertise the destination. Select the disk and start the backup in Time Machine on the Mac.

Review `.sparsebundle` or `.backupbundle` sizes and modification times. A recent modification alone cannot confirm a successful backup.

## Recycle bin

Enable retention in the share editor to preserve files deleted through SMB in `.recycle/%U`. Select a version in **Recycle bin** to restore it. Existing files are preserved. Cleanup is off at zero days. A setting of 1–3650 days installs a server cron job that permanently removes expired items daily at 03:17 server time. Set zero again to stop cleanup.

## Related guides

[Users](../users/README.md) · [Files](../files/README.md) · [Storage](../storage/README.md) · [Change History](../history/README.md)
