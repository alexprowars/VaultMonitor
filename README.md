<p align="center">
  <img src="VaultMonitor/Resources/Assets.xcassets/AppIcon.appiconset/server-256.png" width="104" height="104" alt="">
</p>

<h1 align="center">VaultMonitor</h1>

<p align="center">
  A native macOS app for monitoring and managing Debian and Ubuntu servers over SSH.
</p>

<p align="center">
  <a href="https://github.com/alexprowars/VaultMonitor/releases">Releases</a> ·
  <a href="#get-started">Get started</a> ·
  <a href="#screenshots">Screenshots</a> ·
  <a href="#build-from-source">Build from source</a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/overview-dark.png">
  <img src="docs/screenshots/overview-light.png" width="100%" alt="VaultMonitor dashboard with CPU, memory, disk, network and GPU metrics, live charts, systemd services and Docker containers">
</picture>

Check a service’s memory usage, read its latest logs, and open a terminal without leaving the dashboard. VaultMonitor uses OpenSSH on your Mac, so there’s no monitoring agent to install on the server. The SwiftUI interface is available in English and Russian.

## Highlights

- **Track server performance** with per-core CPU usage, memory, disk I/O, network traffic, and load averages. Monitor temperatures and GPU memory on supported hardware. Pin CPU and RAM usage to the Mac menu bar.
- **Diagnose service issues** with a process tree, systemd controls, and live logs. Filter the journal by service or severity, inspect systemd timers, and edit cron jobs.
- **Manage Docker and Compose** projects, containers, images, networks, and volumes. Start a Compose project from a Mac file or an Nginx or Redis template. Validate a draft against the project’s other files, review the diff, then save and deploy separately.
- **Transfer files over SFTP** between two tabbed panes. Preview files with Quick Look, edit them with syntax highlighting, and review the diff before saving.
- **Manage storage and Samba shares** from the same window. Mount and unmount partitions directly from the disk list, open shares in Finder, and configure Time Machine destinations. New shares enable macOS compatibility by default.
- **Control Samba access** with server-wide and per-share `valid users` lists, `force user`, and `force group`. Review encryption, Apple extensions, file filters, active SMB connections, open files, and locks.
- **Manage web projects** with Nginx, PHP-FPM, and Certbot. Create a site with an optional PHP pool, HTTPS certificate and database. Switch individual sites between running pools. Check traffic and HTTP errors, edit CLI and FPM settings separately, and inspect or reset the live FPM OPcache.
- **Restore configuration versions** from Change History. Compare revisions against the live file and validate the selected version during restoration.
- **Manage databases** and create or restore dumps for MySQL, MariaDB, PostgreSQL, and Redis.
- **Manage system users and groups**, APT packages, and repositories. Match listening ports to processes, review SSH sign-ins and Fail2Ban activity, and manage UFW rules in **Network → Firewall**.

Commands run with your SSH account’s permissions and use the tools installed on the server. File transfers require SFTP. Archive handling, Samba management, web projects, Compose editing and configuration history use Python 3 on the server.

## Screenshots

View the dashboard in [light mode](docs/screenshots/overview-light.png) or [dark mode](docs/screenshots/overview-dark.png). All screenshots show the English interface with sample data from a local test server.

| Services and docked SSH terminal | Docker containers and live resource charts |
| :---: | :---: |
| [![MySQL service details, recent journal entries and an SSH terminal](docs/screenshots/services.png)](docs/screenshots/services.png) | [![Docker containers with CPU and RAM charts and an open Nginx inspector](docs/screenshots/docker.png)](docs/screenshots/docker.png) |
| **Local and remote files** | **Samba shares and Time Machine** |
| [![Local project and remote deployment directories in two tabbed file panes](docs/screenshots/files.png)](docs/screenshots/files.png) | [![Samba shared directories, access modes and Finder controls](docs/screenshots/samba.png)](docs/screenshots/samba.png) |
| **Web Servers → SSL** | **Network → Firewall** |
| [![Certbot certificates with domain names, expiration dates and days remaining](docs/screenshots/ssl.png)](docs/screenshots/ssl.png) | [![Active UFW rules showing source addresses, ports and actions](docs/screenshots/firewall.png)](docs/screenshots/firewall.png) |

## Get started

You’ll need an Apple silicon Mac running **macOS Tahoe 26 or later** and SSH access to a Debian or Ubuntu server. [Connect to a server](#connect-to-a-server) with an existing SSH key or import one from the **Servers** section.

### Install from a DMG

Download the **VaultMonitor** disk image and its matching `.sha256` file from [GitHub Releases](https://github.com/alexprowars/VaultMonitor/releases/latest). To check the download, run `shasum -a 256 -c VaultMonitor-0.1.0-arm64.dmg.sha256` in the folder containing both files, replacing `0.1.0` with the version you downloaded.

Open the DMG, drag VaultMonitor to **Applications**, eject the disk image, and open the installed copy.

This build is signed ad hoc and has no Apple notarization. If macOS cannot verify the developer, proceed only if you trust the download. After the first launch attempt, follow [Apple’s instructions](https://support.apple.com/en-us/102445) in **System Settings → Privacy & Security**.

Choose **VaultMonitor → Check for Updates…** to check for a new version. Sparkle verifies the signatures on the update feed and disk image. You can enable automatic checks in **Settings → General**.

### Connect to a server

VaultMonitor requires **SSH key authentication**. If you already use `ssh vault` in Terminal with a key, enter `vault` in VaultMonitor. The server list shows only the profiles you save.

1. Choose **Add Server** (⌘N).
2. Enter an SSH alias, `user@host`, hostname, or IP address in **Address**. Leave **User** and **Port** blank to use your OpenSSH settings.
3. Choose **Save and Connect**. For a new host, verify the SHA256 fingerprint with the server administrator or a trusted server console before accepting it.

The **Overview** dashboard opens after login. CPU usage, disk I/O, and network rates appear after the second sample.

By default, **macOS SSH** uses `~/.ssh/config`, local identity files, and `ssh-agent`. To import a private key, open **Servers** and choose **SSH Keys** (⇧⌘K), then select the key in a server profile. VaultMonitor stores imported keys in macOS Keychain. For encrypted keys, it asks for the passphrase on each new connection.

### Install optional services

VaultMonitor checks the distribution, installed packages and available commands when you connect. Open **Security → Fail2Ban**, for example. If the component is missing, the tab shows the target server, distribution and package list. SSH login history remains available. A stopped service or insufficient privileges alone will never trigger an installation offer.

Choose **Install**, check the packages and confirm. The SSH terminal runs `apt-get update` followed by `apt-get install --no-remove`. APT may ask for confirmation, and non-root accounts may need a sudo password. Packages can start services. Close the terminal with **Done** to recheck the installation. Press **⌘R** after external changes.

The same workflow covers UFW, Docker and Compose, Samba, Nginx, PHP-FPM, Certbot, MySQL or MariaDB, PostgreSQL, Redis, cron and supporting utilities. Package choices follow the detected distribution and configured APT repositories. VaultMonitor never adds an external repository as part of this flow.

## Working in a session

Press **⌘K** to open the command palette. On a server running Nginx, try `logs nginx` or `restart nginx`. VaultMonitor asks for confirmation before restarting the service.

| Shortcut | Action |
| --- | --- |
| ⌃⌘S | Show or hide the sidebar |
| ⌘I | Toggle the inspector |
| ⌘J | Show or hide the terminal below the current section |
| ⌘T | Open an SSH tab |
| ⌘R | Refresh data and clear cached reads |
| ⌘, | Open settings for language, appearance, monitoring, and Touch ID |

You can save multiple profiles and connect to one server at a time. Searches, selections, open directories, and editor drafts stay in memory while you switch sections. Save your changes before disconnecting. Automatic reconnection starts a fresh session and does not replay commands or restore terminal tabs.

## Web projects and configuration history

In **Web Servers → Nginx**, use **New site** to publish a site or **New draft** for a disabled configuration. Pick an existing PHP-FPM pool or choose a static site. The wizard can request HTTPS through Certbot’s webroot challenge and create an empty MySQL, MariaDB or PostgreSQL database using the local client. Verify the document root before publishing. The wizard reloads the full Nginx configuration. If provisioning fails, it attempts to roll back the site and keeps any issued certificate.

On **SSL and database**, choose a database engine and optionally enable **Create a database user**. MySQL and MariaDB create a local account with all privileges on the new database, without the grant option. PostgreSQL creates a login role with `CONNECT`, `CREATE` and `TEMPORARY` on that database and `USAGE` and `CREATE` on its `public` schema. The local database administrator needs permission to create accounts and grant access. Existing accounts are never reused. If granting privileges fails, VaultMonitor attempts to remove the new login and keeps the new database.

Search for any part of a configuration path or link name. Use **⋮ → Project** to inspect up to 10,000 lines or 8 MB of the current access log. Traffic counts response body bytes. The reader supports dedicated combined logs and host-filtered vhost_combined logs in `/var/log/nginx`. Locations with `access_log off` contribute no requests to these totals. Automatic PHP switching requires a single domain and one explicit local `fastcgi_pass`. Complex sites remain editable by hand.

**⋮ → Delete site…** shows the paths for confirmation. VaultMonitor checks for concurrent edits, backs up the whole configuration in **Change History**, removes the file and its enabled link, and runs `nginx -t`. For enabled sites it reloads Nginx, applying all pending changes. A failed check or reload triggers a rollback. Site files, databases, certificates and PHP-FPM pools are preserved. After restoring a deleted configuration, enable the site separately.

In **Web Servers → SSL**, open a certificate’s **⋮** menu to test renewal, renew it or delete it. Before deleting, replace all references and reload affected services. VaultMonitor checks the certificate identity and looks for references in the Nginx configuration and common Apache, Postfix, Dovecot and HAProxy locations. Check custom configurations separately. Confirmation runs `certbot delete`, which removes the local certificate, private key and renewal configuration without revoking the certificate.

**PHP-FPM → OPcache** uses `cgi-fcgi` from `libfcgi-bin` and a temporary script in `/run` outside the document root. The SSH account needs write access to that directory and access to the selected local FPM endpoint. A reset affects all pools sharing that FPM instance.

**Change History** keeps previous Nginx site, PHP, Samba and Compose configurations under `~/.local/share/vaultmonitor/versions` on the server. This directory is private to the SSH account. Snapshots can contain embedded secrets. Separate `.env` files are excluded. History covers changes made through the corresponding VaultMonitor editors and forms. A restore validates the file, checks for concurrent edits and attempts a rollback on failure. Reload the service or apply the Compose project separately. Restoring a configuration does not restore databases, certificates, share contents, symlinks or schedules.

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

You can also run `make app` for the same local build. The DMG build adds Sparkle for in-app updates. See the [packaging guide](Scripts/Release/README.md) for signing and release instructions.

## Architecture

VaultMonitor uses Swift 6, SwiftUI, and MVVM. Each [feature directory](VaultMonitor/Features) groups its views, view models, and server commands. [SessionModels](VaultMonitor/App/SessionModels.swift) owns each connection’s state. [SSHRequests](VaultMonitor/Core/SSH/SSHRequests.swift) limits concurrency, shares identical reads, and cancels work when the last subscriber leaves.
