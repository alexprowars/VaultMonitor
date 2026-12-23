[VaultMonitor](../../README.md#english) · [All guides](../README.md) · [Русский](README.ru.md)

# Files

The left pane is your Mac. The right pane uses SFTP through the current SSH connection. Each pane has its own tabs, path, search and selection.

![A local project and the remote deployment directory with compose.yaml selected in each pane](../screenshots/files.png)

## Copy files and directories

1. Use **+** for a new tab. Enter a path and press Return, or double-click a folder. The **⋯** menu toggles hidden files and sorts by name, size or modification time.
2. Open the destination first. Select items with ⌘ or ⇧ and use **Upload files** or **Download files**. You can also drag between panes, from Finder to either pane or from the server to Finder. Drop onto a folder to copy into it.
3. Open the transfer queue below the panes. Jobs run one at a time. Pause holds the queue and saves the file position for this SSH session. Resume before disconnecting. Cancellation leaves completed files and created folders in place.

SFTP writes through a temporary file. Choose a new name if the destination already exists. A folder containing a symbolic link or special file cannot be transferred as a whole. Select the regular files separately. The context menu can create links and change UID, GID and permissions for a single item without recursing into its contents.

## Preview, edit and compare

- Select one file and press **Space** for Quick Look. Remote files up to 64 MB use a temporary read-only copy removed when you close the preview. Download larger files first.
- Double-click a UTF-8 text file up to 2 MB. Use the syntax highlighting, choose **Review changes** and check the added and removed lines before **Save**. If the file changed on the server, reopen it and merge your edits.
- Remote replacement needs write access to the directory and OpenSSH’s `posix-rename@openssh.com` extension. Ordinary permissions and ownership are preserved. Remote ACLs and extended attributes are not transferred.

## Use another editor

Choose **Settings → General → External editor**. The default is TextEdit. The file menu opens the local original or a working copy of a remote text file. On save, VaultMonitor waits for two identical reads 750 ms apart and checks the server version before uploading. Use the dedicated configuration editors for Nginx, PHP-FPM and Compose validation.

External editing continues across sections and pauses when the app locks or the file conflicts. Open the local copy in Finder and reconcile it with the server copy. **Retry** checks the original again. Save changes before disconnecting.

## Archives

Select items and use **Archives** to create ZIP or TAR.GZ. Extract a single ZIP, TAR, TAR.GZ, TGZ, TAR.BZ2 or TAR.XZ into a new folder. The Mac uses `/usr/bin/tar`. Server operations require Python 3.

## Related guides

[Settings](../settings/README.md) · [Change History](../history/README.md) · [Samba](../samba/README.md) · [Storage](../storage/README.md)
