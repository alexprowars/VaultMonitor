[VaultMonitor](../../README.md#english) · [All guides](../README.md) · [Русский](README.ru.md)

# Packages

The **Installed** and **Updates** lists use the server’s local APT index. **⌘R** rereads the server’s current state. **Refresh Index** fetches package metadata from the configured repositories.

![Installed packages with available versions in blue and buttons for dependencies and removal](../screenshots/packages.png)

## Check and upgrade packages

Open **Packages → Updates**. Use **Refresh Index** to fetch the latest package list. Click a blue version number to upgrade one package, check several rows to upgrade a selection, or choose **Upgrade All**. A search limits the batch to matching rows. Changing the search clears the checkboxes. Review the operation before running it in the APT terminal. APT can include required dependencies and will stop if an upgrade requires removals.

Choose **Install** and enter a package name to add software. Before removing a package, open its dependencies and reverse dependencies to see what relies on it. Review the removal list in the terminal before agreeing.

## Optional components

VaultMonitor checks the distribution, installed packages and available commands when you connect. Open **Security → Fail2Ban**, for example. If the component is missing, the tab shows the target server, distribution and package list. SSH login history remains available. A stopped service or insufficient privileges alone will never trigger an installation offer.

Choose **Install**, check the packages and confirm. The SSH terminal runs `apt-get update` followed by `apt-get install --no-remove`. APT may ask for confirmation, and non-root accounts may need a sudo password. Packages can start services. Close the terminal with **Done** to recheck the installation. Press **⌘R** after external changes.

The same workflow covers UFW, Docker and Compose, Samba, Nginx, PHP-FPM, Composer, Supervisor, Certbot, MySQL or MariaDB, PostgreSQL, Redis, cron and supporting utilities. Package choices follow the detected distribution and configured APT repositories. VaultMonitor never adds an external repository as part of this flow.

## Edit an APT source

Open **Repositories** for `/etc/apt/sources.list` and the `.list` or `.sources` files under `/etc/apt/sources.list.d`. Edit one line or deb822 stanza at a time. For a new source, use a new filename and verify the URL and signing key on the server.

VaultMonitor checks the source set with `apt-cache` and backs up the edited file in `/var/backups`. Entries with embedded credentials are masked and read-only. After saving or toggling a repository, refresh the APT index separately and inspect the resulting updates.

## Related guides

[Services](../services/README.md) · [Security](../security/README.md) · [Virtual machines](../vm/README.md) · [Terminal](../terminal/README.md)
