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
- **Diagnose service issues** with a process tree, systemd and Supervisor controls, and logs. Filter the journal by service or severity, inspect systemd timers, and edit cron jobs.
- **Manage Docker and Compose** projects, containers, images, networks, and volumes. Start a Compose project from a Mac file or an Nginx or Redis template. Validate a draft against the project’s other files, review the diff, then save and deploy separately.
- **Transfer files over SFTP** between two tabbed panes. Preview files with Quick Look, edit them with syntax highlighting, and review the diff before saving.
- **Manage storage and Samba shares** from the same window. Mount and unmount partitions directly from the disk list, open shares in Finder, and configure Time Machine destinations. New shares enable macOS compatibility by default.
- **Control Samba access** with server-wide and per-share `valid users` lists, `force user`, and `force group`. Review encryption, Apple extensions, file filters, active SMB connections, open files, and locks.
- **Manage web projects** from a single site list. Check HTTP responses, certificate expiry, PHP pools, requests per minute and recent errors. Open a project's files, logs, database and configuration history, or switch between prepared releases.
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

Download the **VaultMonitor** disk image and its matching `.sha256` file from [GitHub Releases](https://github.com/alexprowars/VaultMonitor/releases/latest). To check the download, run `shasum -a 256 -c VaultMonitor-0.2.0-arm64.dmg.sha256` in the folder containing both files, replacing `0.2.0` with the version you downloaded.

Open the DMG, drag VaultMonitor to **Applications**, eject the disk image, and open the installed copy.

This build is signed ad hoc and has no Apple notarization. If macOS cannot verify the developer, proceed only if you trust the download. After the first launch attempt, follow [Apple’s instructions](https://support.apple.com/en-us/102445) in **System Settings → Privacy & Security**.

Choose **VaultMonitor → Check for Updates…** to check for a new version. Sparkle verifies the signatures on the update feed and disk image. You can enable automatic checks in **Settings → General**.

### Connect to a server

VaultMonitor requires **SSH key authentication**. If you already use `ssh vault` in Terminal with a key, enter `vault` in VaultMonitor. The server list shows only the profiles you save.

1. Choose **Add Server** (⌘N).
2. Enter an SSH alias, `user@host`, hostname, or IP address in **Address**. Leave **User** and **Port** blank to use your OpenSSH settings.
3. Choose **Save and Connect**. For a new host, verify the SHA256 fingerprint with the server administrator or a trusted server console before accepting it.

The **Overview** dashboard opens after login. CPU usage, disk I/O, and network rates appear after the second sample.

To connect automatically, select a saved profile in **Settings → Monitoring → SSH → Connect at launch**. The default is **Off**. VaultMonitor attempts one connection after you unlock the app and still asks for credentials or host key confirmation when needed. The macOS menu bar shows CPU and memory icons with percentages while the session is unlocked.

By default, **macOS SSH** uses `~/.ssh/config`, local identity files, and `ssh-agent`. To import a private key, open **Servers** and choose **SSH Keys** (⇧⌘K), then select the key in a server profile. VaultMonitor stores imported keys in macOS Keychain. For encrypted keys, it asks for the passphrase on each new connection.

### Install optional services

VaultMonitor checks the distribution, installed packages and available commands when you connect. Open **Security → Fail2Ban**, for example. If the component is missing, the tab shows the target server, distribution and package list. SSH login history remains available. A stopped service or insufficient privileges alone will never trigger an installation offer.

Choose **Install**, check the packages and confirm. The SSH terminal runs `apt-get update` followed by `apt-get install --no-remove`. APT may ask for confirmation, and non-root accounts may need a sudo password. Packages can start services. Close the terminal with **Done** to recheck the installation. Press **⌘R** after external changes.

The same workflow covers UFW, Docker and Compose, Samba, Nginx, PHP-FPM, Composer, Supervisor, Certbot, MySQL or MariaDB, PostgreSQL, Redis, cron and supporting utilities. Package choices follow the detected distribution and configured APT repositories. VaultMonitor never adds an external repository as part of this flow.

### Upgrade packages

Open **Packages → Updates**. Use **Refresh Index** to fetch the latest package list. Click a blue version number to upgrade one package, check several rows to upgrade a selection, or choose **Upgrade All**. A search limits the batch to matching rows. Changing the search clears the checkboxes. Review the operation before running it in the APT terminal. APT can include required dependencies and will stop if an upgrade requires removals.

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

### Services

Use **Services → systemd** to manage system services and autostart. **Services → Supervisor** lists programs managed by Supervisor, including programs configured outside VaultMonitor. Search by group, process name, PID or status. Select a row to inspect the process, or open **Logs** to see the last 16 KB of stdout or stderr. The list refreshes every 10 seconds. Start, stop and restart require confirmation and target one process. If its state or PID changes before confirmation, refresh the list and retry.

The Supervisor tab uses Python 3 and `supervisorctl -c /etc/supervisor/supervisord.conf`. The SSH user needs access to the Supervisor control socket. If Supervisor is missing, the tab offers installation through APT.

### Sites

**Web Servers → Sites** lists one row per Nginx configuration under `/etc/nginx/sites-available`, including subdirectories. Search by domain, alias, path, pool or container. **Needs attention** highlights HTTP failures, certificates with 30 days or less remaining, stopped pools and configuration issues. Select a row to open the project. Discovery requires Python 3 and creates no files.

The panel recognizes literal paths and PHP sockets assigned with `set` in the same `server` block. It shows the server’s default document root even when individual locations have their own roots. Repeated `fastcgi_pass` directives can identify a single pool when they agree. If all proxy routes use the same port on `127.0.0.1`, VaultMonitor can match that port to a running Docker container. Includes, conditional values and ambiguous mappings can leave fields blank. Inferred values are for display only. New sites use a dedicated `combined` access log.

**Enabled** indicates a link in `sites-enabled`. Turn on **HTTP checks** for the current SSH session to see status codes and response times. While a sites panel is visible, it refreshes every 30 seconds. VaultMonitor sends `HEAD /` to the server's own IPv4 loopback on port 80 or 443, using the first literal domain for Host and TLS. It verifies HTTPS certificates and shows redirects without following them. These checks do not test public DNS, a CDN or external access. They can appear in the access log. The dashboard excludes its own probes from request totals.

**Statistics** sorts by requests in the last 60 seconds. Traffic, request totals and status counts cover up to 2,000 lines or 512 KB per current log. The project overview reads up to 10,000 lines or 8 MB and charts up to 15 minutes. A ≥ sign indicates a partial minute. **Logs** shows up to 100 recent methods, paths, times and response codes with query strings removed. The access log reader supports dedicated combined logs and host-filtered vhost_combined logs in `/var/log/nginx`. Locations with `access_log off` contribute no requests to these totals. Traffic counts response body bytes.

**Databases** links an existing MySQL, MariaDB or PostgreSQL database to the project. The wizard links a newly created database automatically. The link lives in a private JSON file under `~/.local/share/vaultmonitor/sites/` on the server for the SSH account. It contains the configuration path, domain names, database engine and name, and optional login name. Passwords are excluded. Changing the path or set of domains requires linking again. Unlinking leaves the database and permissions intact. **Backups** opens configuration history and database dumps. Back up site files separately.

**Deployment** can switch an existing `current` symlink between prepared directories under `releases/` in a project under `/srv`, `/var/www` or `/home/<user>/www`. The Nginx document root must end in `current` or `current/public`. After confirmation, every site sharing the link switches together. Select a previous release to switch back. Application builds, migrations and worker restarts are separate.

### Nginx, PHP and SSL

Open **New site** in **Sites** or **Nginx** to publish a site. Choose **New draft** in **Nginx** for a disabled configuration.

1. **Project** sets the type, primary domain, aliases and optional www address. **Site directory** lists Nginx configuration folders such as `sites-available/dev/`. Site files can live under `/var/www` or `/srv`, or in `/home/<user>/www` or its subdirectories. The home directory must exist. Nginx needs permission to traverse parent directories and read published files.
2. **Application** configures the runtime and optional database. All PHP project types can use a running local PHP-FPM pool or create a dedicated one. A new Linux account requires a dedicated pool. When you reuse a pool, its configuration stays intact and sites using its account share file access. The wizard leaves ownership of existing project files intact.
3. **HTTPS and access** shows the DNS names on an existing Certbot certificate and checks each address with OpenSSL. A wildcard such as `*.example.org` covers `shop.example.org` one level down. For `www.shop.example.org` you need additional coverage. Clearing the www alias also disables the associated www redirect. To request a new certificate, point all names to the server and open TCP port 80. The wizard supports HTTP to HTTPS and www redirects, upload and timeout limits, Basic Auth and IP/CIDR allowlists. HTTP/2 and HTTP/3 depend on Nginx modules. HTTP/3 also needs UDP port 443.
4. **Preview** shows the Nginx configuration, PHP pool and any systemd units or Supervisor configuration before publication. After confirmation the wizard checks the reviewed settings, tests and reloads Nginx, applying all pending changes. A failure triggers an attempt to undo publication, service and pool changes. Installed packages, issued certificates, downloaded project files and created databases remain on the server.

| Project type | What the wizard sets up |
| --- | --- |
| Static site | Serves HTML, CSS and JavaScript. Blocks PHP files. |
| PHP | Creates a dedicated pool for an installed PHP-FPM version or connects to an existing pool. |
| Laravel | Serves an existing project or installs a new one with Composer. Nginx serves `public/` through PHP-FPM. The pool account has write access to storage and bootstrap cache directories and runs the optional queue worker and scheduler. |
| WordPress | Installs WordPress under the selected pool account with a new MySQL or MariaDB database, a local login and a private `wp-config.php`. Requires an empty directory, [WP-CLI](https://make.wordpress.org/cli/handbook/guides/installing/), PHP CLI with ZIP and MySQL, and PHP-FPM with MySQL. |
| Symfony | Serves the existing project's `public/index.php` through PHP-FPM. A new pool receives write access to `var/`. |
| Node.js | Runs an existing entry file with systemd or Supervisor and proxies to the loopback port. Install dependencies first. The app must respect `HOST` and `PORT`. |
| Docker | Proxies to a unique TCP port published on `127.0.0.1` or `0.0.0.0` by a running local container. |
| Reverse Proxy | Forwards to an HTTP or HTTPS address. |
| Redirect | Redirects permanently to another domain, preserving the path and query. |

On **Application**, use **Run with** to choose systemd (default) or Supervisor for Node.js and the optional Laravel processes. The Laravel scheduler uses a systemd timer with `schedule:run` or a persistent Supervisor process with `schedule:work`. The wizard adds one group per site in `/etc/supervisor/conf.d/vaultmonitor-<domain>.conf`. Activation and rollback target only that group. Nginx and PHP-FPM still use systemd.

For **Laravel**, choose **Existing project** for a checkout that already contains `public/index.php`. Choose **Install Laravel** to start in a new or empty project folder such as `/home/dev/www/shop`. The wizard appends `/public` to the Nginx root. If Composer or the selected Supervisor manager is missing, you can install the package from **Application**. Confirm the APT operation separately, then close the terminal with **Done** to recheck dependencies without losing the form.

New Laravel projects require Composer 2 and matching versions of PHP CLI and PHP-FPM with the Laravel extensions, the selected PDO driver, and either unzip or PHP ZIP. The wizard selects Laravel 12 for PHP 8.2 and Laravel 13 for PHP 8.3 or later.

After confirmation, the pool account downloads Laravel with Composer, sets up a private `.env` with the site URL and debug mode off, generates an application key and runs migrations. SQLite is the default. Selecting MySQL, MariaDB or PostgreSQL creates a database and a dedicated login. The installer skips development dependencies and frontend builds. If a later step fails, inspect the files and database before retrying. The installer refuses a nonempty directory, including one with only hidden files.

On **Application**, choose a database engine and optionally enable **Create a database user**. MySQL and MariaDB create a local account with all privileges on the new database, without the grant option. PostgreSQL creates a login role with `CONNECT`, `CREATE` and `TEMPORARY` on that database and `USAGE` and `CREATE` on its `public` schema. The local database administrator needs permission to create accounts and grant access. Existing accounts are never reused. If granting privileges fails, VaultMonitor attempts to remove the new login and keeps the new database.

Search for any part of a configuration path or link name. **⋮ → Project** opens the same project as **Sites**. Automatic PHP switching requires a single domain and one explicit local `fastcgi_pass`. Complex sites remain editable by hand.

#### Delete a site

In **Sites** or **Statistics**, open the project and use the trash button in its header. In **Nginx**, choose **⋮ → Delete site…** on the configuration. By default, VaultMonitor removes the Nginx configuration, its enabled link and the SSH account’s database association. All optional boxes start unchecked. Review each path and name before confirming.

- You can remove a dedicated PHP-FPM pool, a Basic Auth password file and background services created by the wizard. Each systemd queue worker and Node.js service is independent. A scheduler and its timer stay together. Supervisor removes the entire group for this site.
- The database option permanently drops the linked local MySQL, MariaDB or PostgreSQL database. The SSL option removes a dedicated Certbot certificate, its private key and renewal settings. Linux accounts, Docker containers and logs are preserved.
- **Database user** is a separate option for a recorded MySQL or MariaDB login at `localhost` or a PostgreSQL role. VaultMonitor checks other site links, privileges and object dependencies again before removal. Shared, privileged or unverifiable accounts are protected. If database objects depend on the user, you must also select the database to remove that user. Leaving the user unchecked preserves the account even when the database is dropped.
- The folder option removes the entire displayed directory, including hidden files, uploads and SQLite databases. For Laravel, check the project path above `public/`. Select all linked background services before deleting their folder. VaultMonitor excludes shared paths, symlinked roots, nested mounts and the top-level `/home/<user>/www` folder. The check considers conditional overrides of paths assigned with `set`. If another Nginx root, alias or service could use the folder, the preview identifies the configuration and line when available.

Type the displayed domain or configuration name to confirm deletion of files, a database, a database user or a certificate. VaultMonitor checks other Nginx sites, database links stored by this SSH account and common certificate references. It blocks detected sharing, wildcard certificates and unverifiable resources. Check other applications and SSH accounts separately and back up data before proceeding.

VaultMonitor saves the Nginx configuration and any selected pool configuration in **Change History**, runs `nginx -t` and reloads Nginx for enabled sites, applying all pending changes. It attempts to restore configurations and services if validation or reloading fails. Permanent cleanup runs last. Check any resources reported as incomplete. Restoring a configuration does not restore deleted data or re-enable the site.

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

### Testing site creation and removal

Run `make test` for the macOS suite and `python3 -I Integration/SiteReportTests.py` for local server-side tests. With Docker running, `bash Integration/projects.sh` exercises Nginx, PHP-FPM, MariaDB and PostgreSQL in a disposable Debian container. It uses a local test certificate and publishes no ports.

Set `VM_TEST_LARAVEL=1` to install Laravel via Composer and check SQLite, MariaDB and PostgreSQL through Nginx. Set `VM_TEST_WORDPRESS=1` to download and verify WP-CLI and install WordPress in the container. Set `VM_TEST_RUNTIME=1` to verify the generated units with `systemd-analyze`, run Node.js behind Nginx and exercise process controls, logs and rollback with a running Supervisor daemon. These tests run without booting systemd.

## Architecture

VaultMonitor uses Swift 6, SwiftUI, and MVVM. Each [feature directory](VaultMonitor/Features) groups its views, view models, and server commands. [SessionModels](VaultMonitor/App/SessionModels.swift) owns each connection’s state. [SSHRequests](VaultMonitor/Core/SSH/SSHRequests.swift) limits concurrency, shares identical reads, and cancels work when the last subscriber leaves.
