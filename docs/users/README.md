[VaultMonitor](../../README.md#english) · [All guides](../README.md) · [Русский](README.ru.md)

# Users

Manage Linux accounts and groups on the connected server. Changes require administrator access. Database accounts and Samba passwords have their own controls.

![Linux users with UID, home directory, groups and login shell](../screenshots/users.png)

## Find an account

Search **Users** by name or UID and **Groups** by name or GID. Turn on **Include System** to see system entries. Check the home directory, shell and group membership before changing access.

## Add a user or group

1. If several accounts need the same permissions, open **Groups → Create Group** and choose a new local group name.
2. In **Users → Create User**, enter the login. Choose whether to create a home directory and whether to use the default path or select a directory.
3. Enable shell access for Bash or leave it disabled for `nologin`. Enter and repeat an optional password. Leaving it blank disables password login. Authorizing an SSH key is a separate step.
4. Check the proposed changes, then confirm. If password setup fails after account creation, refresh before retrying. The user may already exist.

## Review membership and removal

In the user’s **⋯** menu, add or remove supplementary groups. Primary groups and system accounts are protected. Only empty, non-system groups can be deleted. Before deletion, check file ownership and running jobs. Deleting a user with `userdel` leaves the home directory in place. Files retain numeric group ownership after a group is removed.

## Related guides

[Samba](../samba/README.md) · [Files](../files/README.md) · [Servers and SSH keys](../servers/README.md)
