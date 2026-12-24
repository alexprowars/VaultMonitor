[VaultMonitor](../../README.md#english) · [All guides](../README.md) · [Русский](README.ru.md)

# Change History

Use **Change History** to review previous configuration files saved by VaultMonitor on this server. Connect with the SSH account that made the change. The server needs Python 3.

![Saved Nginx, PHP and Compose versions with file path, size, date and restore controls](../screenshots/history.png)

## Restore a version

1. Search for a path or type, for example `shop.example.org` or `PHP-FPM`. Match the filename, time and size to the change you want to undo.
2. Choose **Compare & restore**. The editor compares the selected version with the file currently on the server. If they match, there is nothing to restore.
3. Review the diff, then confirm. The app checks for concurrent edits and validates the result. If the file changed in the meantime, reopen the comparison against the new file. VaultMonitor attempts to roll back a failed restore.
4. Reload the affected service or apply the Compose project separately. Check its status and logs.

## Scope and sensitive data

**Change History** keeps previous Nginx site, PHP, MySQL, MariaDB, Samba and Compose configurations under `~/.local/share/vaultmonitor/versions` on the server. This directory is private to the SSH account. Snapshots can contain embedded secrets. Separate `.env` files are excluded. History covers changes made through the corresponding VaultMonitor editors and forms.

Restoring a configuration does not restore databases, certificates, share contents, symlinks or schedules.

## Related guides

[Web Servers](../web-servers/README.md) · [Samba](../samba/README.md) · [Docker](../docker/README.md) · [Files](../files/README.md)
