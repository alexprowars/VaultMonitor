# VaultMonitor

VaultMonitor is a native macOS app for monitoring and managing Debian servers over SSH. Check a service’s memory usage, read its latest logs, and open a terminal without leaving the dashboard. The app uses OpenSSH on your Mac, so there’s no monitoring agent to install on Debian.

**macOS Tahoe 26+ · Apple silicon · English and Russian**

[Build from source](#build-from-source) · [Connect to a server](#connect-to-a-server) · [Screenshots](#screenshots)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/overview-dark.png">
  <img src="docs/screenshots/overview-light.png" alt="VaultMonitor dashboard with CPU, memory, disk, network and GPU metrics, live charts, systemd services and Docker containers">
</picture>

## What you can do

- **Track server performance** with per-core CPU usage, memory, disk I/O, network traffic, and load averages. Monitor temperatures and GPU memory on supported hardware. Pin CPU and RAM usage to the Mac menu bar.
- **Diagnose service issues** with a process tree, systemd controls, and live logs. Filter the journal by service or severity, inspect systemd timers, and edit cron jobs.
- **Manage Docker and Compose** projects, containers, images, networks, and volumes. Check container health, set resource limits, open a shell, or preview how much space a cleanup could free.
- **Transfer files over SFTP** between two tabbed panes. Preview files with Quick Look, edit them with syntax highlighting, and review the diff before saving.
- **Manage storage and Samba shares** from the same window. Inspect disks and systemd mounts, check user access, open shares in Finder, and configure Time Machine destinations.
- **Maintain web apps and databases** with tools for Nginx, PHP-FPM, and Certbot. Create and restore dumps for MySQL, MariaDB, PostgreSQL, and Redis.
- **Administer Debian** users, groups, APT packages, and repositories. Match listening ports to processes, review SSH sign-ins and Fail2Ban activity, and manage UFW rules.

Commands run with your SSH account’s permissions and use the tools installed on the server. File transfers require SFTP. Some operations, including archive handling and Samba management, use Python 3 on the server.

## Screenshots

| Services and docked SSH terminal | Docker containers and live resource charts |
| --- | --- |
| [![MySQL service details, recent journal entries and an SSH terminal](docs/screenshots/services.png)](docs/screenshots/services.png) | [![Docker containers with CPU and RAM charts and an open Nginx inspector](docs/screenshots/docker.png)](docs/screenshots/docker.png) |
| **Local and remote files** | **Samba shares and Time Machine** |
| [![Local project and remote deployment directories in two tabbed file panes](docs/screenshots/files.png)](docs/screenshots/files.png) | [![Samba shared directories, access modes and Finder controls](docs/screenshots/samba.png)](docs/screenshots/samba.png) |

The screenshots use sample data from a local test server. Select an image to view it at full size.

## Build from source

You’ll need Xcode 26 or later and an Apple silicon Mac running macOS Tahoe 26.0 or later.

1. Open [VaultMonitor.xcodeproj](VaultMonitor.xcodeproj) in Xcode and let Swift Package Manager resolve the [pinned dependencies](VaultMonitor.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved).
2. Select the **VaultMonitor** scheme and **My Mac** destination.
3. Press **⌘R** to run. If Xcode prompts about `SwiftTermBuildInfoPlugin`, review the plugin from [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) and enable it for the build.

For a local release build, run this command from the repository root.

```sh
xcodebuild -project VaultMonitor.xcodeproj -scheme VaultMonitor \
  -configuration Release -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath .build/Xcode build
```

Xcode writes the app to `.build/Xcode/Build/Products/Release/VaultMonitor.app`.

## Connect to a server

VaultMonitor requires **SSH key authentication**. If you already use `ssh vault` in Terminal with a key, enter `vault` in VaultMonitor. The server list shows only the profiles you save.

1. Choose **Add Server** (⌘N).
2. Enter an SSH alias, `user@host`, hostname, or IP address in **Address**. Leave **User** and **Port** blank to use your OpenSSH settings.
3. Choose **Save and Connect**. For a new host, verify the SHA256 fingerprint with the server administrator or a trusted server console before accepting it.

The **Overview** dashboard opens after login. CPU usage, disk I/O, and network rates appear after the second sample.

By default, **macOS SSH** uses `~/.ssh/config`, local identity files, and `ssh-agent`. You can also import a private key through **SSH Keys** (⇧⌘K) and select it in a server profile. VaultMonitor stores imported keys in macOS Keychain. For encrypted keys, it asks for the passphrase on each new connection.

## Working in a session

Press **⌘K** to open the command palette. On a server running Nginx, try `logs nginx` or `restart nginx`. VaultMonitor asks for confirmation before restarting the service.

| Shortcut | Action |
| --- | --- |
| ⌘I | Toggle the inspector |
| ⌘J | Show or hide the terminal below the current section |
| ⌘T | Open an SSH tab |
| ⌘R | Refresh data and clear cached reads |
| ⌘, | Open settings for language, appearance, monitoring, and Touch ID |

You can save multiple profiles and connect to one server at a time. Searches, selections, open directories, and editor drafts stay in memory while you switch sections. Save your changes before disconnecting. Automatic reconnection starts a fresh session and does not replay commands or restore terminal tabs.

## Development

VaultMonitor uses Swift 6, SwiftUI, and MVVM. Each [feature directory](VaultMonitor/Features) groups its views, view models, and server commands. [SessionModels](VaultMonitor/App/SessionModels.swift) owns each connection’s state. [SSHRequests](VaultMonitor/Core/SSH/SSHRequests.swift) limits concurrency, shares identical reads, and cancels work when the last subscriber leaves.

Press **⌘U** in Xcode to run the test suite. SSH integration tests use temporary keys and a local `sshd` bound to `127.0.0.1`. Run `python3 -I Integration/WorkerTests.py` to test the server scripts separately.
