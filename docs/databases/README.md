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
