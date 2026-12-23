[VaultMonitor](../../README.md#english) · [All guides](../README.md) · [Русский](README.ru.md)

# Settings

Open **Settings** with **⌘,**. Search by a section name or by a term such as `SSH`, `RAM` or `Touch ID`. Changes are saved automatically.

![Appearance settings with light, dark and system themes](../screenshots/settings.png)

## Customize this Mac

| Pane | What to set |
| --- | --- |
| General | Follow the system language or choose English or Russian. Select an external editor and reveal local copies in Finder. DMG builds also include update settings. |
| Appearance | Choose Light, Dark or System Default. Liquid Glass applies to the toolbar and search fields. Check Reduce Transparency in macOS if the effect is unavailable. |
| Sidebar | Hide sections you seldom use. The Server menu and shortcuts still work. **Show all** restores the list. |
| Monitoring | Choose the startup profile, automatic reconnection, menu bar CPU/RAM indicators and Overview refresh interval. Faster polling increases SSH traffic. |
| Terminal | Set the default font size. The terminal toolbar also has size controls. |
| Security | Enable Touch ID, then use **Lock VaultMonitor** to lock immediately. |

With App Lock enabled, launching, minimizing the window, hiding the app or putting the Mac to sleep locks the interface. Use Touch ID or your Mac password to unlock it. SSH sessions stay open.

## Install the optional monitoring agent

Connect to the host and open **Settings → Monitoring → VaultMonitor Agent**. Choose **Install Agent** and confirm the server. VaultMonitor sends the matching Linux AMD64 or ARM64 executable over SSH, checks its SHA-256 digest and starts a systemd service. This requires Python 3, systemd and either root or sudo access on the server. Enter a sudo password only when required. VaultMonitor does not save it.

The service runs under a systemd-managed user without a listening network port. It collects host CPU counters, memory, uptime, disk activity and network traffic while the Mac is disconnected. If python3-libvirt and a read-only system libvirt socket are available, it also samples running VMs. The agent never changes VM configurations or starts machines.

### Collection and maintenance

- **Collection settings** defaults to a sample every 5 seconds, a single SQLite transaction every 5 minutes and 30 days of history. The agent also flushes on a normal stop. A crash or power loss can discard the pending batch. After a failed write it retries on the next interval and keeps up to 4,096 samples in memory. The oldest samples are dropped if this fills up. Cleanup runs on the first successful flush and then daily.
- **Written since start** reports the Linux process I/O counter. It does not measure physical NAND wear. The agent publishes service status under `/run/vaultmonitor-agent`.
- **Stop** saves pending samples and disables autostart. **Start** and **Restart** enable autostart. **Update Agent** appears when the app bundles a newer version or a different build of the same version. If the running agent fails its startup check after an update, VaultMonitor attempts to restore the previous version.
- **Uninstall** removes `/usr/local/bin/vaultmonitor-agent` and `/etc/systemd/system/vaultmonitor-agent.service`. Two independent options remove the SQLite history in `/var/lib/vaultmonitor-agent` and the settings in `/etc/vaultmonitor/agent.json`. Both default to keeping the data for a later installation. VM backup timers and jobs remain separate.

Open [Overview](../overview/README.md) for chart intervals, access to history and VM coverage.

## Related guides

[Servers and SSH keys](../servers/README.md) · [Overview](../overview/README.md) · [Files](../files/README.md) · [Terminal](../terminal/README.md)
