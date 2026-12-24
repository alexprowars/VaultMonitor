[VaultMonitor](../../README.md#english) · [All guides](../README.md) · [Русский](README.ru.md)

# Web Servers

Start in **Sites** to see how Nginx configurations relate to domains, application runtimes and certificates. For an individual configuration, use **Nginx**, **PHP-FPM** or **SSL**.

[Health and traffic](#health-and-traffic) · [Publishing](#publish-a-site) · [Templates](#nginx-templates) · [Runtimes](#application-processes) · [PHP](#php-fpm) · [SSL](#ssl) · [Removal](#delete-a-site)

![Sites with domains, status, runtime, certificate expiry, response time and request counts](../screenshots/web-servers.png)

## Health and traffic

**Web Servers → Sites** lists one row per Nginx configuration under `/etc/nginx/sites-available`, including subdirectories. Search by domain, alias, path, pool or container. **Needs attention** highlights HTTP failures, certificates with 30 days or less remaining, stopped pools and configuration issues. Select a row to open the project. Discovery requires Python 3 and creates no files.

The panel recognizes literal paths and PHP sockets assigned with `set` in the same `server` block. It shows the server’s default document root even when individual locations have their own roots. Repeated `fastcgi_pass` directives can identify a single pool when they agree. If all proxy routes use the same port on `127.0.0.1`, VaultMonitor can match that port to a running Docker container. Includes, conditional values and ambiguous mappings can leave fields blank. Inferred values are for display only. Built-in project types use a dedicated `combined` access log. Set it explicitly in a custom template.

**Enabled** indicates a link in `sites-enabled`. Turn on **HTTP checks** for the current SSH session to see status codes and response times. While a sites panel is visible, it refreshes every 30 seconds. VaultMonitor sends `HEAD /` to the server's own IPv4 loopback on port 80 or 443, using the first literal domain for Host and TLS. It verifies HTTPS certificates and shows redirects without following them. These checks do not test public DNS, a CDN or external access. They can appear in the access log. The dashboard excludes its own probes from request totals.

**Statistics** sorts by requests in the last 60 seconds. Traffic, request totals and status counts cover up to 2,000 lines or 512 KB per current log. The project overview reads up to 10,000 lines or 8 MB and charts up to 15 minutes. A ≥ sign indicates a partial minute. **Logs** shows up to 100 recent methods, paths, times and response codes with query strings removed. The access log reader supports dedicated combined logs and host-filtered vhost_combined logs in `/var/log/nginx`. Locations with `access_log off` contribute no requests to these totals. Traffic counts response body bytes.

## Databases and releases

**Databases** links an existing MySQL, MariaDB or PostgreSQL database to the project. The wizard links a newly created database automatically. The link lives in a private JSON file under `~/.local/share/vaultmonitor/sites/` on the server for the SSH account. It contains the configuration path, domain names, database engine and name, and optional login name. Passwords are excluded. Changing the path or set of domains requires linking again. Unlinking leaves the database and permissions intact. **Backups** opens configuration history, database dumps and site archives.

In **Backups → Site archive**, select any combination of files, database and configuration. Review the detected paths and database, then choose **Create archive**. The SSH account stores a single `.tar.gz` with a `manifest.json` under `~/.local/share/vaultmonitor/site-backups/`. Use the button next to an archive to download it to your Mac. Keep an off-server copy.

- For existing sites, VaultMonitor uses the **Document root** shown under **Files**. The layout can vary, for example `/home/dev/web/shop.example.org` or `/data/projects/shop`. For a recognized Laravel or Symfony project served from `public`, the archive includes the whole project. For `current → releases/…`, it includes the active release. Review the actual path under **Files** before confirming.
- If a folder is unavailable, the checkbox shows the reason. Protected system directories, entire home directories and arbitrary symlinks in the root path are excluded. External links within the project and special files are skipped. Nested mounts stop a file backup.
- Linked databases use a local `pg_dump`, `mariadb-dump` or `mysqldump` with the SSH account’s permissions. The default Laravel `database/database.sqlite` is supported. A failed export leaves no published archive.
- Configuration includes the Nginx site file and recognized PHP-FPM pool, managed service files, `.env` and `wp-config.php`. Other project files can also contain secrets. Archives are unencrypted. Pause application writes during backup when consistency between files and the database is required.

**Deployment** can switch an existing `current` symlink between prepared directories under `releases/` in a project under `/srv`, `/var/www` or `/home/<user>/www`. The Nginx document root must end in `current` or `current/public`. After confirmation, every site sharing the link switches together. Select a previous release to switch back. Application builds, migrations and worker restarts are separate.

## Publish a site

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
| [Custom Template](#nginx-templates) | Fills explicit variables in your configuration. You can also provision a PHP pool, certificate and database. |

## Nginx templates

1. Choose **Web Servers → Templates → New template**. Name the template and paste a trusted configuration. Use **Insert variable** at the cursor. Keep secrets out of the text and defaults.
2. Define custom variables under **Parameters**. For this example add `backend_port`, label it “Application port”, choose Port and set the default to `3000`.
3. In **Preview**, compare **Template** and **Result**, then save the template. Sample values stay on the Mac. Nginx tests the actual configuration during publication.
4. Choose **New website → Project type → Custom Template**. Select the template and domain. Set the port on **Application**. You can create a MySQL, MariaDB or PostgreSQL database and login here even for a proxy with no project folder. Review the rendered file and resources before confirming.

```nginx
server {
    listen 80;
    server_name {{server_names}};
    access_log /var/log/nginx/{{domain}}.access.log combined;
    location / {
        proxy_pass http://127.0.0.1:{{backend_port}};
        proxy_set_header Host $host;
    }
}
```

Use `{{name}}` with ASCII letters, digits and underscores, starting with a letter or underscore. Repeated variables share one value. Nginx variables such as `$host` stay intact. A custom value is a single argument without spaces or configuration delimiters. Leaving an optional value blank inserts an empty string and keeps the directive.

| System variables | Wizard selection |
| --- | --- |
| `{{domain}}`, `{{server_names}}` | Primary domain and full list of names, respectively. The second enables aliases. The names in `server_name` must match the project. |
| `{{root}}` | Project directory. Use `{{root}}/public` for a public subdirectory. |
| `{{php_endpoint}}`, `{{php_version}}` | Select an existing PHP-FPM pool or create a dedicated one. |
| `{{ssl_certificate}}`, `{{ssl_certificate_key}}` | Include both to select a Certbot certificate. To issue a new one, add `location ^~ /.well-known/acme-challenge/ { root {{acme_root}}; try_files $uri =404; }` on port 80. Keep the route open for renewals. |
| `{{ssl_trusted_certificate}}` | Path to the selected Certbot certificate’s `chain.pem`. Use with the certificate and key variables. |
| `{{auth_file}}` | Supply a username and password. Include `auth_basic "Restricted";` and `auth_basic_user_file {{auth_file}};` in the configuration. |

The final file contains only the directives you wrote. Set logging, redirects, protocols and path restrictions in the template. If a template changes after you select it, the wizard asks you to select it again and review the result. Editing or deleting a template leaves published sites intact.

In **Web Servers → Templates**, select **Change folder…** above the list to switch libraries. Existing files stay in place. All servers on this Mac share the same library. **Default** switches back to `~/Library/Application Support/VaultMonitor/Templates/Nginx/`.

Each template lives in a subfolder named with its UUID. To transfer templates, use **⋯ → Export…** and **Import…**. Import the folder containing `template.json` and `nginx.conf.tpl`, review the content and save a copy.

## Application processes

On **Application**, use **Run with** to choose systemd (default) or Supervisor for Node.js and the optional Laravel processes. The Laravel scheduler uses a systemd timer with `schedule:run` or a persistent Supervisor process with `schedule:work`. The wizard adds one group per site in `/etc/supervisor/conf.d/vaultmonitor-<domain>.conf`. Activation and rollback target only that group. Nginx and PHP-FPM still use systemd.

### Laravel

For **Laravel**, choose **Existing project** for a checkout that already contains `public/index.php`. Choose **Install Laravel** to start in a new or empty project folder such as `/home/dev/www/shop`. The wizard appends `/public` to the Nginx root. If Composer or the selected Supervisor manager is missing, you can install the package from **Application**. Confirm the APT operation separately, then close the terminal with **Done** to recheck dependencies without losing the form.

New Laravel projects require Composer 2 and matching versions of PHP CLI and PHP-FPM with the Laravel extensions, the selected PDO driver, and either unzip or PHP ZIP. The wizard selects Laravel 12 for PHP 8.2 and Laravel 13 for PHP 8.3 or later.

After confirmation, the pool account downloads Laravel with Composer, sets up a private `.env` with the site URL and debug mode off, generates an application key and runs migrations. SQLite is the default. Selecting MySQL, MariaDB or PostgreSQL creates a database and a dedicated login. The installer skips development dependencies and frontend builds. If a later step fails, inspect the files and database before retrying. The installer refuses a nonempty directory, including one with only hidden files.

### Database accounts

On **Application**, choose a database engine and optionally enable **Create a database user**. MySQL and MariaDB create a local account with all privileges on the new database, without the grant option. PostgreSQL creates a login role with `CONNECT`, `CREATE` and `TEMPORARY` on that database and `USAGE` and `CREATE` on its `public` schema. The local database administrator needs permission to create accounts and grant access. Existing accounts are never reused. If granting privileges fails, VaultMonitor attempts to remove the new login and keeps the new database.

## Nginx

Search for any part of a configuration path or link name. **⋮ → Project** opens the same project as **Sites**. Automatic PHP switching requires a single domain and one explicit local `fastcgi_pass`. Complex sites remain editable by hand.

Use a draft to review configuration before enabling a site. Check the configuration with `nginx -t` before reloading. A reload applies pending changes across sites. Check the site response and the error log afterward.

## PHP-FPM

Select an installed PHP version. Check service status, logs and startup settings. Open the FPM `php.ini`, `php-fpm.conf` or a pool file in the configuration editor. The app tests the result with `php-fpm<version> -t` and attempts to restore the previous file on failure. Choose **Apply** to reload saved settings.

- **Pools** lets you search by name, file, user or socket. A new pool gets its own file under `/etc/php/<version>/fpm/pool.d`. Match the Unix socket or TCP endpoint to Nginx. Check the account, process manager and limits before applying changes.
- The pool form uses Python 3, checks the file revision and keeps a private copy under `/var/backups`. In a multi-pool file, deleting one pool removes its section.
- Extension changes through `phpenmod` or `phpdismod` apply to the selected FPM version. The app reloads an active service after validation. The CLI has its own `php.ini`. The system `php` command uses `update-alternatives`.

**PHP-FPM → OPcache** uses `cgi-fcgi` from `libfcgi-bin` and a temporary script in `/run` outside the document root. The SSH account needs write access to that directory and access to the selected local FPM endpoint. A reset affects all pools sharing that FPM instance.

## SSL

![Certbot certificate with domains, expiration date, days remaining and certificate menu](../screenshots/ssl.png)

In **Web Servers → SSL**, open a certificate’s **⋮** menu to test renewal, renew it or delete it. Before deleting, replace all references and reload affected services. VaultMonitor checks the certificate identity and looks for references in the Nginx configuration and common Apache, Postfix, Dovecot and HAProxy locations. Check custom configurations separately. Confirmation runs `certbot delete`, which removes the local certificate, private key and renewal configuration without revoking the certificate.

## Delete a site

In **Sites** or **Statistics**, open the project and use the trash button in its header. In **Nginx**, choose **⋮ → Delete site…** on the configuration. By default, VaultMonitor removes the Nginx configuration, its enabled link and the SSH account’s database association. All optional boxes start unchecked. Review each path and name before confirming.

- You can remove a dedicated PHP-FPM pool, a Basic Auth password file and background services created by the wizard. Each systemd queue worker and Node.js service is independent. A scheduler and its timer stay together. Supervisor removes the entire group for this site.
- The database option permanently drops the linked local MySQL, MariaDB or PostgreSQL database. The SSL option removes a dedicated Certbot certificate, its private key and renewal settings. Linux accounts, Docker containers and logs are preserved.
- **Database user** is a separate option for a recorded MySQL or MariaDB login at `localhost` or a PostgreSQL role. VaultMonitor checks other site links, privileges and object dependencies again before removal. Shared, privileged or unverifiable accounts are protected. If database objects depend on the user, you must also select the database to remove that user. Leaving the user unchecked preserves the account even when the database is dropped.
- The folder option removes the entire displayed directory, including hidden files, uploads and SQLite databases. For Laravel, check the project path above `public/`. Select all linked background services before deleting their folder. VaultMonitor excludes shared paths, symlinked roots, nested mounts and the top-level `/home/<user>/www` folder. The check considers conditional overrides of paths assigned with `set`. If another Nginx root, alias or service could use the folder, the preview identifies the configuration and line when available.

Type the displayed domain or configuration name to confirm deletion of files, a database, a database user or a certificate. VaultMonitor checks other Nginx sites, database links stored by this SSH account and common certificate references. It blocks detected sharing, wildcard certificates and unverifiable resources. Check other applications and SSH accounts separately and back up data before proceeding.

VaultMonitor saves the Nginx configuration and any selected pool configuration in **Change History**, runs `nginx -t` and reloads Nginx for enabled sites, applying all pending changes. It attempts to restore configurations and services if validation or reloading fails. Permanent cleanup runs last. Check any resources reported as incomplete. Restoring a configuration does not restore deleted data or re-enable the site.

## Related guides

[Services](../services/README.md) · [Databases](../databases/README.md) · [Files](../files/README.md) · [Change History](../history/README.md) · [Logs](../logs/README.md)
