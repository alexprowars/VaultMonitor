[VaultMonitor](../../README.md#english) · [All guides](../README.md) · [Русский](README.ru.md)

# Databases

Choose **MySQL**, **PostgreSQL** or **Redis**. Commands run on the server using the clients and credentials available to the SSH account. Check the target engine and database before making changes.

![MySQL database list with table counts, sizes and actions for each database](../screenshots/databases.png)

## Browse databases and accounts

| Engine | Connection and inspection |
| --- | --- |
| MySQL / MariaDB | Use the configured `mysql` or `mariadb` client. Inspect tables and sizes. Reading users needs access to `mysql.user`. A new user starts without database grants. |
| PostgreSQL | Configure non-interactive `psql` access. The app lists databases and roles through `postgres`. Inspect ownership, sizes and approximate table row counts. A new role can log in. |
| Redis | Use `redis-cli` with `--json`, `-e` and `-X` support. Choose a logical database and a pattern such as `cache:*`. Follow `SCAN` pages to the end even when an intermediate page has no matches. |

Redis shows type, TTL and memory information. Reveal string values up to 64 KiB. Creating a string with `SET NX` keeps an existing key intact. Deletion uses `UNLINK` after confirmation. The interactive editor handles text keys and values.

## MySQL and MariaDB settings

On the **MySQL** tab, choose **Server settings**. The form uses the local database socket and the SSH account’s database client. It requires Python 3 and access to the server configuration. Read-only connections can inspect the settings.

Choose a character set and a compatible collation. New databases created here and in the site wizard inherit the running server’s defaults. Existing databases and tables keep their character sets. The separate InnoDB file option affects new tables.

For SQL mode, **Empty list** explicitly disables the modes. **Omit from this file** removes the directive from the edited file. Turn on the slow query log to set the threshold in seconds.

The form reads settings from `custom.cnf` or `z-vaultmonitor.cnf` under a directory included by `/etc/mysql/my.cnf`. Other values come from the running server. Review the path and changes before confirming. VaultMonitor checks the configuration and keeps the previous version of an existing file in [Change History](../history/README.md). Confirm **Restart** separately to apply the settings, or restart the service later. Restarting disconnects database clients.

## Connection diagnostics

Opening a tab requests the databases, roles or keys. If the request fails, VaultMonitor explains the problem. Expand **Details** for the client message. Choose **Check again** after updating your connection settings.

- For **MySQL and MariaDB**, VaultMonitor checks the server service when the standard local socket is unavailable. It counts multiple systemd aliases for the same service only once.
- For **PostgreSQL**, a missing local socket prompts a check of the Debian or Ubuntu cluster matching the port and its service.
- For **Redis**, VaultMonitor checks the local service when `127.0.0.1:6379` refuses the connection. Keys remain visible if the server allows `SCAN` but denies `INFO`.

**Start** appears for a single matching stopped service on a writable connection. Check the name before confirming. The SSH account needs permission to start that service. VaultMonitor reloads the list after startup. Login errors and ambiguous matches leave services untouched.

## Manage permissions

Click the key icon next to a user or role. Choose a database and privileges, then **Grant** or **Revoke**. Review the generated SQL before confirming.

- MySQL grants apply to the selected database. PostgreSQL supports the database, the `public` schema, its existing tables and sequences. Check role inheritance and privileges for future objects separately.
- Redis ACL changes affect all logical databases and are not automatically written to server configuration. The current and `default` accounts are excluded. Dumps and Redis ACL operations need Python 3.

## Create and restore a dump

1. Open the disk action for a database or the dump control below the Redis keys. **Create dump** saves a copy in the SSH user’s private `~/.local/share/vaultmonitor/dumps` directory. **Download to Mac** queues a copy. Use **Open in Files** to transfer other files.
2. Before restoring, check disk space and open dumps for the **target** database. Select a trusted file of the matching format and confirm the database name or Redis number such as `db2`. Keep SSH connected until the operation finishes.
3. Before SQL imports VaultMonitor first dumps the target. A failed safety dump stops the import. Restoring that safety copy is a manual operation.

| Format | Restore behavior |
| --- | --- |
| MySQL / MariaDB `.sql` | Uses `mysqldump` or `mariadb-dump`. Tables may be replaced. A failure can leave partial changes. |
| PostgreSQL `.dump` | Uses custom-format `pg_dump` and a single `pg_restore` transaction. Matching archive objects are replaced. Archive ownership and grants are skipped. |
| Redis `.vmredis` | Requires an empty target. The helper uses `127.0.0.1:6379` and `REDISCLI_AUTH` if set. It saves keys via `SCAN` and `DUMP` with their remaining TTL. Concurrent changes may produce a mixed snapshot. TTL resumes from restore time. Failure can leave some keys loaded. |

## Related guides

[Files](../files/README.md) · [Web Servers](../web-servers/README.md) · [Packages](../packages/README.md) · [Users](../users/README.md)
