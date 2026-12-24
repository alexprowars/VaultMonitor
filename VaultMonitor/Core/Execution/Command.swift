import Foundation
import Darwin

extension FileHandle {
    /// One short read is a complete chunk. Foundation's read(upToCount:) can
    /// wait for the rest of the buffer while an interactive peer waits for us.
    func readPipeChunk(into storage: inout [UInt8]) throws -> Int {
        while true {
            let count = storage.withUnsafeMutableBytes { bytes in
                Darwin.read(fileDescriptor, bytes.baseAddress, bytes.count)
            }
            if count < 0 && errno == EINTR { continue }
            guard count >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            return count
        }
    }
}

struct Failure: LocalizedError, Sendable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct CommandResult: Sendable {
    let code: Int32
    let output: String
    let error: String

    func checked() throws -> String {
        guard code == 0 else {
            // The remote scripts emit fixed identifiers. Never put translated strings in shell code.
            let message = switch error {
            case "VM_CHPASSWD_MISSING": tr("The server needs chpasswd to set a password. No user was created.")
            case _ where error.contains("VAULTMONITOR_NGINX_ROLLBACK"): tr("Nginx test and rollback failed. Check the site link immediately.")
            case "VAULTMONITOR_NGINX_CHANGED", "VM_CONFIG_SITE_CHANGED": tr("The Nginx configuration or its links changed. Refresh the list and try again.")
            case _ where error.wholeMatch(of: /VM_CONFIG_YAML_[0-9]{1,7}/) != nil:
                tr("Compose rejected the YAML near line \(String(error.dropFirst("VM_CONFIG_YAML_".count))).")
            case "VM_CONFIG_BACKUP_DB": tr("Database export failed. Check the client, permissions and available space.")
            case "VM_CONFIG_BACKUP_MOUNT": tr("The project contains another mounted device. Back it up separately.")
            case "VM_CONFIG_INVALID": tr("Check the file path, permissions, size and UTF-8 encoding. Links are not supported.")
            case "VM_CONFIG_TEMPLATE": tr("Check template variables, values and required resources.")
            case "VM_CONFIG_TEMPLATE_NAMES": tr("The server_name directives must match the site domain and aliases.")
            case "VM_CONFIG_CHANGED": tr("The file changed or already exists. Reopen it before saving.")
            case "VM_CONFIG_PRIVATE": tr("The version directory must belong to this SSH user and be private (0700).")
            case "VM_CONFIG_NGINX": tr("Nginx rejected the configuration. Check this site and the main configuration.")
            case "VM_CONFIG_COMPOSE": tr("Compose rejected the project. Check YAML, file paths and environment variables.")
            case "VM_CONFIG_FPM": tr("PHP-FPM rejected the configuration. Check the pool and PHP settings.")
            case "VM_CONFIG_INI": tr("PHP could not parse this php.ini file.")
            case "VM_CONFIG_SAMBA": tr("Samba rejected the configuration. Check smb.conf with testparm.")
            case "VM_CONFIG_MYSQL_CLIENT": tr("Cannot read the local MySQL or MariaDB server. Check the client, socket and SSH user's database access.")
            case "VM_CONFIG_MYSQL_PATH": tr("No supported configuration directory is included by /etc/mysql/my.cnf.")
            case "VM_CONFIG_MYSQL_CONFLICT": tr("A setting is ambiguous or overridden. Check the server option files before saving.")
            case "VM_CONFIG_MYSQL_VALUE": tr("Check the character set, collation, SQL modes and numeric limits for this server.")
            case "VM_CONFIG_MYSQL_CHECK": tr("The database server rejected the configuration. The changes were not saved.")
            case "VM_CONFIG_PERMISSION": tr("Check SSH permissions for the file, its directory and the version store.")
            case "VM_CONFIG_MISSING": tr("The file, parent directory or validation tool is missing on this server.")
            case "VM_CONFIG_TIMEOUT": tr("Configuration validation timed out.")
            case "VM_CONFIG_ROLLBACK": tr("Rollback failed. Check the live file and its backup in Change History immediately.")
            case "VM_CACHE_POOL": tr("Check the selected FPM pool, PHP version and local socket.")
            case "VM_CACHE_CLIENT": tr("Install libfcgi-bin on the server to query OPcache through PHP-FPM.")
            case "VM_CACHE_PERMISSION": tr("OPcache monitoring requires write access to /run and access to the pool socket.")
            case "VM_CACHE_DISABLED": tr("OPcache is disabled or this FPM pool does not allow resets.")
            case "VM_CACHE_PROBE": tr("FPM did not return OPcache metrics. Check the socket, chroot and pool restrictions.")
            case _ where error.wholeMatch(of: /VM_CONFIG_CERT_MATCH:[a-z0-9.-]{1,253}/) != nil:
                tr("The certificate does not cover \(String(error.dropFirst("VM_CONFIG_CERT_MATCH:".count))).")
            case "VM_CONFIG_CERT_MATCH": tr("The selected certificate has expired or could not be verified on this server.")
            case "VM_CONFIG_UPSTREAM": tr("Check the destination URL or published port. Redirects must point to a different domain.")
            case "VM_CONFIG_ALIASES": tr("Check the domain list and site directory. Use up to 32 names.")
            case "VM_CONFIG_LIMITS": tr("Use 1–4096 MB for uploads and 1–3600 seconds for timeouts.")
            case "VM_CONFIG_IP": tr("Enter IP addresses or CIDR networks with a valid network prefix.")
            case "VM_CONFIG_AUTH": tr("Check the Basic Auth credentials and password file. Existing files are never replaced.")
            case "VM_CONFIG_NODE": tr("Check /usr/bin/node, the entry file and the local port. The service must listen on 127.0.0.1.")
            case "VM_CONFIG_SITE_USER": tr("Choose an unused system user and group name. Check permissions to create accounts.")
            case "VM_CONFIG_WP": tr("Check WP-CLI, the empty writable directory and administrator details. Inspect any files and database created before retrying.")
            case "VM_CONFIG_FRAMEWORK": tr("Select an existing project with public/index.php. Laravel workers also need artisan and PHP CLI.")
            case "VM_CONFIG_LARAVEL_INDEX": tr("The project folder must contain public/index.php. For a new site, choose Install Laravel on the Project step.")
            case "VM_CONFIG_LARAVEL_FOLDER": tr("Choose an empty or new folder for Laravel. To use the files already there, choose Existing project.")
            case "VM_CONFIG_COMPOSER": tr("Install Composer 2 on the server to create a Laravel project.")
            case "VM_CONFIG_LARAVEL_PHP": tr("Select PHP 8.2 or newer and install the matching PHP CLI and PHP-FPM.")
            case _ where error.wholeMatch(of: /VM_CONFIG_LARAVEL_MODULES:[a-z0-9_,]{1,255}/) != nil:
                tr("Enable the missing extensions for PHP CLI and PHP-FPM. \(String(error.dropFirst("VM_CONFIG_LARAVEL_MODULES:".count)).replacingOccurrences(of: ",", with: ", "))")
            case "VM_CONFIG_LARAVEL_ZIP": tr("Install unzip or the PHP ZIP extension to extract Laravel.")
            case "VM_CONFIG_LARAVEL_DB": tr("Create a database user for the new Laravel project.")
            case "VM_CONFIG_LARAVEL_DOWNLOAD": tr("Composer could not download Laravel. Check Composer 2, internet access and disk space on the server.")
            case "VM_CONFIG_LARAVEL_WRITE": tr("The pool user could not write Laravel files. Check folder permissions and any files already created.")
            case "VM_CONFIG_LARAVEL_SETUP": tr("Laravel setup failed. Check the project files, .env and PHP permissions before retrying.")
            case "VM_CONFIG_LARAVEL_MIGRATE": tr("Laravel migrations failed. The project and database were kept. Check .env and the Laravel log.")
            case "VM_CONFIG_SERVICE": tr("Check systemd, unit names and service status on the server.")
            case "VM_CONFIG_SUPERVISOR": tr("Check that Supervisor is running and accessible to this SSH user.")
            case "VM_CONFIG_SUPERVISOR_EXISTS": tr("Check the existing Supervisor group and configuration files for this site.")
            case "VM_CONFIG_SUPERVISOR_START": tr("Supervisor could not start the site processes. Check their logs and the project permissions.")
            case "VM_CONFIG_SUPERVISOR_LOG": tr("This log is unavailable. Check the other stream or the Supervisor log settings.")
            case "VM_CONFIG_SUPERVISOR_ACTION": tr("Supervisor could not change the process state. Refresh the list and check the process logs.")
            case "VM_CONFIG_SUPERVISOR_CHANGED": tr("The Supervisor process changed. Refresh the list and try again.")
            case "VM_CONFIG_SUPERVISOR_TARGET": tr("Choose a single Supervisor process in a compatible state.")
            case "VM_CONFIG_PROTOCOL": tr("The installed Nginx build does not support the selected HTTP version.")
            case "VM_CONFIG_WP_PHP": tr("WordPress needs PHP CLI with the MySQL and ZIP extensions.")
            case "VM_CONFIG_WP_DOWNLOAD": tr("WP-CLI could not download or extract WordPress. Check network access and directory permissions.")
            case "VM_CONFIG_WP_CONFIG": tr("WP-CLI could not create a private wp-config.php. Check the downloaded files and permissions.")
            case "VM_CONFIG_WP_INSTALL": tr("WordPress setup failed. The downloaded files and new database remain on the server. Check WP-CLI and database access.")
            case "VM_CONFIG_SITE": tr("Check the site name, enabled link, log path and fastcgi_pass. Complex configurations require manual editing.")
            case "VM_CONFIG_DELETE_CHANGED": tr("A selected resource changed or is now shared. Reopen the deletion preview.")
            case "VM_CONFIG_DELETE_WORKERS": tr("Select all linked background services before deleting their project folder.")
            case "VM_CONFIG_DELETE_LOGIN_DB": tr("Objects in this database depend on this user. Select the database first.")
            case "VM_CONFIG_POOL": tr("The selected PHP-FPM pool changed or is unavailable. Check the service and socket.")
            case "VM_CONFIG_POOL_ACCOUNT": tr("Check the PHP-FPM pool user and group or create a dedicated pool.")
            case "VM_CONFIG_ROOT": tr("Check the document root. Use a folder under /var/www or /srv, or /home/<user>/www and its subfolders. The home directory must already exist.")
            case "VM_CONFIG_EXISTS": tr("The site, its domain or its enabled link is already in use.")
            case "VM_CONFIG_RELOAD": tr("Nginx reload failed. Check the service and SSH permissions.")
            case "VM_CONFIG_ROLLBACK_WEB": tr("Could not roll back the site completely. Check Nginx configuration and service status immediately.")
            case "VM_CONFIG_CERT": tr("Check Certbot, existing certificates, email, DNS and access to port 80. Review the Certbot log.")
            case "VM_CONFIG_DB_USER": tr("Could not create a new database user. Check the name, password policy and account creation privileges. Existing users are not changed.")
            case "VM_CONFIG_DB_GRANT": tr("Could not grant database privileges. The new user was removed. The new database was retained.")
            case "VM_CONFIG_DB_CLEANUP": tr("Database setup failed and the new user could not be removed. Check the database and user before retrying.")
            case "VM_CONFIG_DB_UNCERTAIN": tr("The database client did not finish. Check whether the database and user exist before retrying.")
            case "VM_CONFIG_DB": tr("Could not create the database. Check its name, local database client and permissions. Any issued certificate is retained.")
            case "VM_AGENT_UNSUPPORTED": tr("The agent requires Linux AMD64 or ARM64 with systemd and Python 3.")
            case "VM_AGENT_PERMISSION": tr("Check the sudo password and permissions, or connect as root.")
            case "VM_AGENT_IMAGE": tr("The server rejected the agent version, architecture or checksum.")
            case "VM_AGENT_CONFIG": tr("Check the agent configuration on the server.")
            case "VM_AGENT_CHANGED": tr("Refresh the agent status and try again.")
            case "VM_AGENT_BUSY": tr("Another agent operation is in progress.")
            case "VM_AGENT_CONFLICT": tr("The agent files or service differ from the expected installation. Check the server before retrying.")
            case "VM_AGENT_SYSTEMD": tr("Check systemd and the vaultmonitor-agent service on the server.")
            case "VM_AGENT_HEALTH": tr("The agent did not report a healthy start. Check the service log.")
            case "VM_AGENT_ROLLBACK": tr("Could not restore the previous agent. Check the service and its files on the server.")
            case "VM_AGENT_TIMEOUT": tr("The operation timed out. Refresh the agent status before retrying.")
            case "VM_AGENT_INVALID": tr("The agent operation failed. Check the configuration and available disk space.")
            case "VM_ISO_CATALOG": tr("The server could not load the official ISO list. Check its internet access and try again.")
            case "VM_ISO_NAME": tr("Enter a file name ending in .iso without folder separators.")
            case "VM_ISO_URL": tr("Use a public HTTP or HTTPS link without credentials. Check the URL and redirects.")
            case "VM_ISO_NETWORK": tr("The server could not finish the download. Check the connection and storage pool.")
            case "VM_ISO_TLS": tr("TLS verification failed. Check the server clock, certificates and download URL.")
            case "VM_ISO_HTTP": tr("The source did not return a complete file. Check the link or refresh the catalog.")
            case "VM_ISO_FORMAT": tr("This file is not a complete ISO or UDF image. Use a direct link to the installer.")
            case "VM_ISO_SIZE": tr("The downloaded size does not match the expected size. The file was discarded.")
            case "VM_ISO_SHA": tr("SHA-256 mismatch. The file was discarded.")
            case "VM_ISO_SPACE": tr("Insufficient space in this storage pool.")
            case "VM_CPU_MODEL": tr("Choose a CPU model supported by this host.")
            case "VM_CPU_PIN": tr("Check the CPU assignments against the online host threads.")
            case "VM_CPU_CHANGED": tr("CPU availability changed. Reopen the resource editor.")
            case "VM_CPU_COUNT": tr("The vCPU count exceeds the hypervisor limit.")
            case "VM_CPU_CONTROLLER": tr("A required cgroup controller is unavailable on the host.")
            case "VM_CPU_QUOTA": tr("Use up to 100% per vCPU for the overall CPU limit.")
            case "VM_CPU_MEMORY": tr("The soft memory limit cannot exceed guest RAM.")
            case "VM_CPU_NETWORK": tr("Network limits require tc from iproute2 on the host.")
            case "VM_DISK_BUSY": tr("Another VM or snapshot uses this disk. Choose a standalone image.")
            case "VM_DISK_HISTORY": tr("This disk has snapshots, checkpoints or change tracking. Use a standalone copy.")
            case "VM_DISK_TEMPLATE": tr("A template refers to this image. Update the template before replacing the image.")
            case "VM_DISK_SPACE": tr("There is not enough space in the pool for a temporary disk copy.")
            case "VM_DISK_VERIFY": tr("Disk verification failed. The original image was kept.")
            case "VM_DISK_WRITE": tr("Could not write the disk copy. Check free space and permissions.")
            case "VM_DISK_CANCELLED": tr("Disk operation cancelled.")
            case "VM_IMPORT_ARCH": tr("Only x86 virtual machines can be imported on this host.")
            case "VM_IMPORT_CONFIG": tr("Check the export configuration. Select one powered-off VM without snapshots.")
            case "VM_IMPORT_MISSING": tr("A disk is missing or ambiguous. Put the configuration and all exported disks in the same folder.")
            case "VM_IMPORT_PATH": tr("Export files must be in one folder without links or external paths.")
            case "VM_IMPORT_DISK": tr("Unsupported disk. Use a standalone, unencrypted image without snapshots or split extents.")
            case "VM_IMPORT_ARCHIVE": tr("The VM archive is damaged, incomplete or unsupported.")
            case "VM_IMPORT_CHECKSUM": tr("The OVA manifest is invalid or a checksum failed.")
            case "VM_IMPORT_ZSTD": tr("Install zstd on the host to read .vma.zst backups.")
            case "VM_IMPORT_LZO": tr("Install lzop on the host to read .vma.lzo backups.")
            case "VM_IMPORT_DEFINE": tr("libvirt could not import the VM. Check the storage pool, KVM and firmware support.")
            case "VM_TRIM_DISCARD": tr("Shut down the VM, enable TRIM for its disk and start the VM again.")
            case "VM_TRIM_AGENT": tr("Start QEMU Guest Agent inside the VM and check the guest agent channel.")
            case "VM_AGENT_OFFLINE": tr("Check the QEMU Guest Agent channel and start the VM again.")
            case "VM_AGENT_PROBE": tr("The channel is connected, but guest-info did not respond. Check the service log and permitted agent commands.")
            case "VM_AGENT_NETWORK": tr("Select a network so Cloud-init can download QEMU Guest Agent.")
            case "VM_TRIM_FAILED": tr("TRIM failed. Check guest filesystem support and the QEMU Guest Agent log.")
            case "VM_TEMPLATE_NAME": tr("Use 1–80 printable characters without slashes for the template name.")
            case "VM_TEMPLATE_EXISTS": tr("A template with this name already exists in the selected pool.")
            case "VM_TEMPLATE_SPACE": tr("Insufficient space to copy the template disks.")
            case "VM_KVM_INVALID": tr("Check the VM settings, hardware limits and selected resources.")
            case "VM_KVM_CONNECT": tr("Cannot connect to qemu:///system. Check the libvirt service and SSH account permissions.")
            case "VM_KVM_CHANGED": tr("The VM or one of its resources changed. Refresh and retry.")
            case "VM_KVM_PERMISSION": tr("Check permissions for libvirt and the selected files.")
            case "VM_KVM_EXISTS": tr("This name, file or schedule already exists. Nothing was overwritten.")
            case "VM_KVM_OFFLINE": tr("Shut down the VM completely and check for a managed save image.")
            case "VM_SSH_STOPPED": tr("Start the VM before connecting over SSH.")
            case "VM_PCI_SUPPORT": tr("PCIe passthrough requires KVM, active IOMMU groups and VFIO support in libvirt.")
            case "VM_PCI_MODULE": tr("Could not load vfio-pci. Check the host kernel modules and modprobe configuration.")
            case "VM_PCI_AUTO": tr("Disable VM autostart before assigning PCIe devices. Detach all groups to enable it again.")
            case "VM_PCI_CHANGED": tr("The PCIe device or IOMMU group changed. Refresh and retry.")
            case "VM_PCI_BUSY": tr("The IOMMU group is unavailable or in use. Check GPU / PCIe and detach the group if necessary.")
            case "VM_PCI_MIGRATE": tr("Detach PCIe devices before migrating this VM.")
            case "VM_PCI_SNAPSHOT": tr("Detach PCIe devices before taking or reverting snapshots.")
            case "VM_USB_CHANGED": tr("The USB device or its assignment changed. Refresh and retry.")
            case "VM_USB_STORAGE": tr("The host is using this drive or cannot verify exclusive access. Check mounts, swap, RAID and permissions.")
            case "VM_USB_NETWORK": tr("An active host network interface uses this USB device.")
            case "VM_USB_OPEN": tr("A host process has this USB device open. Close the application using it and retry.")
            case "VM_USB_BUSY": tr("This USB device is already assigned. Check other VMs and libvirt settings.")
            case "VM_USB_CONFIG": tr("Could not verify the saved USB settings. Refresh the device list.")
            case "VM_USB_CONTROLLER": tr("USB is disabled. Power off the VM to add a controller.")
            case "VM_USB_ATTACH": tr("Could not connect the USB device. Check host permissions, device availability and free USB ports on the VM.")
            case "VM_USB_DETACH": tr("USB removal was not confirmed. Check the VM before unplugging the device.")
            case "VM_USB_SNAPSHOT": tr("USB settings differ from this snapshot. Restore the original assignments before reverting.")
            case "VM_USB_MIGRATE": tr("Disconnect USB devices and remove auto-connect rules before migration.")
            case "VM_SHARE_PATH": tr("Choose an existing subfolder on the selected volume without hidden directories or symbolic links. On the system disk use /srv.")
            case "VM_SHARE_MOUNT": tr("Check that the original volume is mounted. A shared folder cannot cross or contain another mount.")
            case "VM_SHARE_STORAGE": tr("Keep shared folders separate from VM disks, storage pools and backups.")
            case "VM_SHARE_MEMORY": tr("The current memory settings are incompatible with VirtioFS. Try 9p.")
            case "VM_SHARE_DUPLICATE": tr("Use a unique tag and a folder that does not overlap another shared folder on this VM.")
            case "VM_SHARE_TAG": tr("Use 1–36 Latin letters, digits, dots, underscores or hyphens. Start with a letter or digit.")
            case "VM_SHARE_DRIVER": tr("The host does not support this sharing method.")
            case "VM_SHARE_READONLY": tr("Read-only VirtioFS requires libvirt 11 and virtiofsd 1.13 or later. Try 9p.")
            case "VM_SHARE_AGENT": tr("QEMU Guest Agent must be running and allow guest-exec. You can also copy the mount command.")
            case "VM_SHARE_GUEST": tr("The guest could not mount or unmount the folder. Check Linux driver support, permissions and open files.")
            case "VM_SHARE_TIMEOUT": tr("The guest did not respond in time. Check the mount in Linux before retrying.")
            case "VM_SHARE_OCCUPIED": tr("The guest mount point is occupied or unsafe. Check the destination under /mnt.")
            case "VM_SHARE_NOT_MOUNTED": tr("This folder is not mounted at the expected location in Linux.")
            case "VM_SHARE_MIGRATE": tr("Detach host folders before migrating this VM.")
            case "VM_SHARE_SNAPSHOT": tr("Shared folders differ from the snapshot. Restore the original folder settings before reverting.")
            case "VM_KVM_PATH": tr("Check permissions and use a local directory without symbolic links.")
            case "VM_KVM_MOUNT": tr("The volume or storage pool changed. Check its mount and refresh.")
            case "VM_KVM_DISK": tr("Use a standalone, unencrypted RAW or QCOW2 disk. Expansion requires QCOW2, a larger size and no snapshots.")
            case "VM_KVM_ATTACHED": tr("A VM or snapshot still uses this resource.")
            case "VM_KVM_COMPLEX": tr("This operation is unavailable for the current hardware, snapshots, autostart or backup schedule.")
            case "VM_VIDEO_UNAVAILABLE": tr("The host does not advertise this video adapter for this VM.")
            case "VM_KVM_SNAPSHOT": tr("Remove dependent snapshots before changing disks.")
            case "VM_KVM_KEY": tr("Enter an SSH public key and Linux user.")
            case "VM_KVM_JOB": tr("Backup completion could not be verified. Check the libvirt job and partial files.")
            case "VM_KVM_SPACE": tr("Insufficient space on the backup volume.")
            case "VM_KVM_ROOT": tr("Daily timers require root and systemd.")
            case "VM_KVM_DISPLAY": tr("No local VNC or SPICE display is available.")
            case "VM_KVM_SCREEN": tr("libvirt could not capture this display. Check access to the VM screen.")
            case "VM_KVM_BUSY": tr("Another VM operation is in progress.")
            case "VM_SYSTEMD": tr("The systemd manager is not running on this server.")
            case "VM_CERT_STALE": tr("The certificate changed or is no longer available. Refresh the certificate list.")
            case "VM_CERT_IN_USE": tr("A service configuration still references this certificate. Replace the reference and reload the service before deleting it.")
            case "VM_CERT_CHECK": tr("Could not verify the certificate or service configurations. Check SSH permissions, Certbot and Nginx.")
            case "VM_CERT_DELETE": tr("Certbot could not delete the certificate. Check its status and SSH permissions.")
            case "VM_DOCKER_CHANGED": tr("Container limits changed. Reopen this window to review them.")
            case "VM_DOCKER_LIMITS": tr("Docker did not confirm the requested limits. Refresh the container details.")
            case "VM_APT_INVALID": tr("Check the repository format, URL and signature settings. APT rejected the changes.")
            case "VM_APT_STALE": tr("The repository file changed or already exists. Refresh and retry.")
            case "VM_PARTITION": tr("Check the partition identity and mount point. Refusing a system path, nonempty directory or changed partition.")
            case "VM_MOUNT_CHANGED": tr("The mount or its systemd units changed. Refresh Storage and try again.")
            case "VM_STILL_MOUNTED": tr("The partition is still mounted. Check for open files and active mount units.")
            case "VM_SMB_REPOSITORY": tr("The existing .recycle directory is incompatible with a private multi-user bin. Check ownership and permissions. Its contents were preserved.")
            case "VM_SMB_MODULES": tr("Install samba-vfs-modules on the server before enabling macOS compatibility or the recycle bin.")
            case "VM_SMB_MISSING": tr("Check /etc/samba/smb.conf and install the required Samba tools or acl on the server.")
            case "VM_SMB_CONFIG": tr("testparm did not validate the requested configuration. Check smb.conf and the Samba version.")
            case "VM_SMB_INVALID": tr("Check the share name, directory and lists of users or groups.")
            case "VM_SMB_USER": tr("The system account or group is unavailable. Check its name and Samba status.")
            case "VM_SMB_PASSWORD": tr("Samba could not set the password. Check permissions and the password policy.")
            case "VM_SMB_PERMISSION": tr("Insufficient SSH privileges. Samba administration usually requires root.")
            case "VM_SMB_BIN": tr("This share has a custom recycle repository. Its contents and retention policy are managed on the server.")
            case "VM_SMB_CRON": tr("Enable cron on the server to schedule automatic cleanup.")
            case "VM_SMB_PATH": tr("Check the directory path. Choose an existing directory without symbolic links.")
            case "VM_SMB_COMPLEX": tr("Special, included or complex share. Configuration is read-only.")
            case "VM_SMB_STATUS": tr("Could not read or control SMB connections. Check smbd, JSON support in smbstatus and SSH permissions.")
            case "VM_SMB_CHANGED": tr("Samba or file metadata changed. Refresh and try again.")
            case "VM_SMB_EXISTS": tr("The destination already exists. Nothing was overwritten.")
            case "VM_SMB_LARGE": tr("The recycle bin exceeds the limit of 12,000 files. Open it in Files.")
            case "VM_SMB_TIMEOUT": tr("The Samba operation timed out. Refresh to check the current state.")
            case "VAULTMONITOR_PG_ROLE": tr("Could not create the PostgreSQL role. Check permissions and the password policy.")
            case "VAULTMONITOR_REDIS_EXISTS": tr("The key already exists. Its value has been preserved.")
            case "VAULTMONITOR_PHP": tr("The extension state changed. Refresh and try again.")
            case "VM_FPM_DIRECTORY": tr("Check the PHP-FPM pool.d directory. Symbolic links are not supported.")
            case "VM_FPM_INVALID": tr("Check the pool name, socket, accounts and PHP-FPM limits.")
            case "VM_FPM_ACCOUNT": tr("Check the system user and group. Pool workers cannot run as root.")
            case "VM_FPM_CHANGED": tr("The pool file changed. Refresh the list and review the current configuration.")
            case "VM_FPM_COMPLEX": tr("Open this configuration in the file editor. The pool cannot be modified individually.")
            case "VM_FPM_EXISTS": tr("A pool or configuration file with this name already exists.")
            case "VM_FPM_LISTEN": tr("Another pool already uses this socket or address.")
            case "VM_FPM_TEST": tr("PHP-FPM validation failed. Changes were reverted.")
            case "VM_FPM_ROLLBACK": tr("PHP-FPM validation and rollback failed. Check pool.d and the backup in /var/backups immediately.")
            case "VM_FPM_PERMISSION": tr("Check SSH permissions for pool.d, /var/backups and the PHP-FPM configuration test.")
            case "VAULTMONITOR_SQL_USER": tr("Could not create the MySQL user. Check privileges, username and password policy.")
            case "VM_POSTGRES_CHANGED": tr("The PostgreSQL cluster changed. Check its status again before starting it.")
            case "VM_DATABASE_SERVICE_CHANGED": tr("The database service changed. Check its status again before starting it.")
            case "VAULTMONITOR_UFW": tr("Refresh the rules and try again.")
            case "VAULTMONITOR_PROC": tr("Linux with access to /proc is required.")
            case "VAULTMONITOR_APT": tr("Could not read the APT update list.")
            case "VAULTMONITOR_CRON": tr("The schedule transfer was incomplete.")
            case "VAULTMONITOR_TIMER": tr("Another tool owns 90-vaultmonitor.conf. No changes were made.")
            case "VAULTMONITOR_SMARTCTL": tr("The server is missing smartctl from the smartmontools package.")
            case "VAULTMONITOR_SMART": tr("SMART is unavailable. Check your device permissions.")
            case "": tr("The command exited with code \(String(code)).")
            default: error
            }
            throw Failure(message)
        }
        return output
    }
}

/// A child started directly, never via the local shell. Drain both pipes concurrently:
/// a full stderr pipe must not block reading stdout (or vice versa).
final class Command: Sendable {
    let process = Process()
    private let stdout: Task<Data, Error>
    private let stderr: Task<Data, Error>
    private let input: Pipe?

    init(_ executable: String, _ arguments: [String], environment: [String: String] = [:],
         data: Data? = nil, keepInput: Bool = false,
         lines: (@Sendable ([String]) -> Void)? = nil) throws {
        let out = Pipe(), err = Pipe()
        input = data != nil || keepInput ? Pipe() : nil
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        env["LC_ALL"] = "C"
        env["SSH_ASKPASS_REQUIRE"] = "never"
        process.environment = env.merging(environment) { _, new in new }
        process.standardOutput = out
        process.standardError = err
        if let input { process.standardInput = input } else { process.standardInput = FileHandle.nullDevice }
        try process.run()
        stdout = Self.drain(out.fileHandleForReading, maxBytes: 16 * 1024 * 1024, lines: lines)
        stderr = Self.drain(err.fileHandleForReading, maxBytes: 128 * 1024)
        if let data, let writer = input?.fileHandleForWriting {
            _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
            DispatchQueue.global().async {
                defer { if !keepInput { try? writer.close() } }
                try? writer.write(contentsOf: data)
            }
        }
    }

    private static func drain(_ handle: FileHandle, maxBytes: Int, lines: (@Sendable ([String]) -> Void)? = nil) -> Task<Data, Error> {
        Task {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global().async {
                    continuation.resume(with: Result {
                        var buffer = Data()
                        var storage = [UInt8](repeating: 0, count: 65_536)
                        while true {
                            let count = try handle.readPipeChunk(into: &storage)
                            if count == 0 { break }
                            let chunk = storage.prefix(count)
                            if let lines {
                                buffer.append(contentsOf: chunk)
                                if let last = buffer.lastIndex(of: 10) {
                                    let complete = buffer[...last].split(separator: 10).map {
                                        String(decoding: $0, as: UTF8.self)
                                    }
                                    buffer.removeSubrange(...last)
                                    if !complete.isEmpty { lines(complete) }
                                }
                                guard buffer.count <= 1024 * 1024 else {
                                    try? handle.close()
                                    throw Failure(tr("The log line is too long."))
                                }
                                continue
                            }
                            guard chunk.count <= maxBytes - buffer.count else {
                                try? handle.close()
                                throw Failure(tr("The server response exceeds the size limit."))
                            }
                            buffer.append(contentsOf: chunk)
                        }
                        if let lines, !buffer.isEmpty { lines([String(decoding: buffer, as: UTF8.self)]); return Data() }
                        return buffer
                    })
                }
            }
        }
    }

    func stop() {
        try? input?.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
    }

    func result(timeout: TimeInterval = 20) async throws -> CommandResult {
        try await withTaskCancellationHandler {
            let deadline = Date().addingTimeInterval(timeout)
            while process.isRunning {
                if Date() > deadline {
                    stop()
                    throw Failure(tr("The server did not respond in time."))
                }
                try await Task.sleep(for: .milliseconds(30))
            }
            try Task.checkCancellation()
            let output = try await stdout.value
            let errors = try await stderr.value
            return CommandResult(code: process.terminationStatus, output: String(decoding: output, as: UTF8.self),
                                 error: String(decoding: errors.prefix(4096), as: UTF8.self)
                                    .trimmingCharacters(in: .whitespacesAndNewlines))
        } onCancel: { self.stop() }
    }

    deinit { stop() }
}

/// mkdtemp creates the directory with mode 0700. Keep paths short for Unix sockets.
final class SocketDirectory: Sendable {
    let path: String

    init() throws {
        var template = Array("/private/tmp/vaultmonitor.XXXXXXXX".utf8CString)
        guard mkdtemp(&template) != nil else { throw Failure(tr("Could not create the SSH directory.")) }
        path = String(decoding: template.dropLast().map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    deinit { try? FileManager.default.removeItem(atPath: path) }
}
