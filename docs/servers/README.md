[VaultMonitor](../../README.md#english) · [All guides](../README.md) · [Русский](README.ru.md)

# Servers and SSH keys

Save one profile per destination. You can keep several profiles on this Mac and connect to one server at a time.

![Saved servers with the current SSH connection, authentication method and profile actions](../screenshots/servers.png)

## Installation

Use an Apple silicon Mac with macOS Tahoe 26 or later and a Debian or Ubuntu server.

Download the **VaultMonitor** disk image and its matching `.sha256` file from [GitHub Releases](https://github.com/alexprowars/VaultMonitor/releases/latest). To check the download, run `shasum -a 256 -c VaultMonitor-0.7.0-arm64.dmg.sha256` in the folder containing both files, replacing `0.7.0` with the version you downloaded.

Open the DMG, drag VaultMonitor to **Applications**, eject the disk image, and open the installed copy.

This build is signed ad hoc and has no Apple notarization. If macOS cannot verify the developer, proceed only if you trust the download. After the first launch attempt, follow [Apple’s instructions](https://support.apple.com/en-us/102445) in **System Settings → Privacy & Security**.

Choose **VaultMonitor → Check for Updates…** to check for a new version. Sparkle verifies the signatures on the update feed and disk image. You can enable automatic checks in **Settings → General**.

## First connection

VaultMonitor requires **SSH key authentication**. If you already use `ssh vault` in Terminal with a key, enter `vault` in VaultMonitor. The server list shows only the profiles you save.

1. Choose **Add Server** (⌘N).
2. Enter an SSH alias, `user@host`, hostname, or IP address in **Address**. Leave **User** and **Port** blank to use your OpenSSH settings.
3. Choose **Save and Connect**. For a new host, verify the SHA256 fingerprint with the server administrator or a trusted server console before accepting it.

The **Overview** dashboard opens after login. CPU usage, disk I/O, and network rates appear after the second sample.

A profile’s **User** and **Port** override values in your SSH configuration. If `ssh vault` works but entering an IP address fails, use `vault` and clear both overrides. The app asks OpenSSH to resolve the alias when you connect. Use a trusted SSH configuration because entries such as `ProxyCommand` can run local commands.

## Choosing a key

- **macOS SSH** uses `~/.ssh/config`, local identity files and `ssh-agent` by default.
- For an OpenSSH or PEM private key, open **Servers → SSH Keys** (⇧⌘K) and choose **Import**. In the server profile, enable **Use a key stored in VaultMonitor**, select the key and specify the username. An empty port defaults to 22. VaultMonitor stores the key in macOS Keychain. Encrypted keys require the passphrase at import and on each new connection.

The matching public key must already be authorized on the server. An account password cannot replace the key.

Commands run with your SSH account’s permissions and use the tools installed on the server. File transfers require SFTP. Archive handling, Samba management, web projects, Compose editing and configuration history use Python 3 on the server.

## Read-only connections

Disconnect before editing an active profile. Enable **Read-only connection** and reconnect. A lock marks the profile. Monitoring, browsing and SFTP downloads remain available. VaultMonitor blocks server changes, uploads, terminals and interactive VM consoles. SSH permissions on the host remain unchanged. Use a restricted server account to enforce permissions across clients.

## Switching servers and power controls

To connect automatically, select a saved profile in **Settings → Monitoring → SSH → Connect at launch**. The default is **Off**. VaultMonitor attempts one connection after you unlock the app and still asks for credentials or host key confirmation when needed. Enable the [menu bar item](../settings/README.md#keep-vaultmonitor-in-the-menu-bar) to see CPU and memory usage while the session is unlocked.

Before switching profiles, save drafts and finish transfers. Disconnecting closes terminal tabs, cancels unfinished transfers and stops external editing. Unsent edits stay on the Mac.

Open the active server’s **⋯** menu for hardware details, restart or shutdown. Check the target and finish running work before starting the countdown. You can cancel during the countdown. After a restart VaultMonitor waits for a new Linux boot ID. After shutdown it skips automatic reconnection.

## Related guides

[Overview](../overview/README.md) · [Settings](../settings/README.md) · [Terminal](../terminal/README.md) · [Build and test](../build/README.md)
