[VaultMonitor](../../README.md#english) · [All guides](../README.md) · [Русский](README.ru.md)

# Terminal

Press **⌘J** to open the terminal below the current section. Drag the divider to adjust its height. Choose **Terminal** or press **⌘4** to give the same tabs the full workspace.

![SSH tab showing server uptime, disk usage and a systemd status check](../screenshots/terminal.png)

## Work in parallel

1. Press **⌘T** for a new SSH tab. For example, run `df -h /` to check the root filesystem while following service output in another tab.
2. Switch tabs to return to a running command. Use the font controls for legibility or set the default in **Settings → Terminal**.
3. **Dock at Bottom** puts the terminal back below your work. Hiding the panel keeps tabs open. Closing a tab ends its shell and may interrupt its command.
4. For a container shell, open it from **Docker**. For a guest, use **VM → Machines → SSH**. Check the tab and prompt before running host commands.

## Command palette and shortcuts

Press **⌘K** to open the command palette. On a server running Nginx, try `logs nginx` or `restart nginx`. VaultMonitor asks for confirmation before restarting the service.

| Shortcut | Action |
| --- | --- |
| ⌃⌘S | Collapse the sidebar to icons or expand it |
| ⌘I | Toggle the inspector |
| ⌘J | Show or hide the terminal below the current section |
| ⌘T | Open an SSH tab |
| ⌘R | Refresh data and clear cached reads |
| ⌘, | Open settings for language, appearance, monitoring, and Touch ID |

You can save multiple profiles and connect to one server at a time. Searches, selections, open directories, and editor drafts stay in memory while you switch sections. Save your changes before disconnecting. Automatic reconnection starts a fresh session and does not replay commands or restore terminal tabs.

## Related guides

[Servers and SSH keys](../servers/README.md) · [Settings](../settings/README.md) · [Docker](../docker/README.md) · [Virtual machines](../vm/README.md)
