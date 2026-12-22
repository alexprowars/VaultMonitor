import Foundation
import Darwin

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
            case _ where error.contains("VAULTMONITOR_NGINX_ROLLBACK"): tr("Nginx test and rollback failed. Check the site link immediately.")
            case "VAULTMONITOR_NGINX_CHANGED", "VM_CONFIG_SITE_CHANGED": tr("The Nginx configuration or its links changed. Refresh the list and try again.")
            case _ where error.wholeMatch(of: /VM_CONFIG_YAML_[0-9]{1,7}/) != nil:
                tr("Compose rejected the YAML near line \(String(error.dropFirst("VM_CONFIG_YAML_".count))).")
            case "VM_CONFIG_INVALID": tr("Check the file path, permissions, size and UTF-8 encoding. Links are not supported.")
            case "VM_CONFIG_CHANGED": tr("The file changed or already exists. Reopen it before saving.")
            case "VM_CONFIG_PRIVATE": tr("The version directory must belong to this SSH user and be private (0700).")
            case "VM_CONFIG_NGINX": tr("Nginx rejected the configuration. Check this site and the main configuration.")
            case "VM_CONFIG_COMPOSE": tr("Compose rejected the project. Check YAML, file paths and environment variables.")
            case "VM_CONFIG_FPM": tr("PHP-FPM rejected the configuration. Check the pool and PHP settings.")
            case "VM_CONFIG_INI": tr("PHP could not parse this php.ini file.")
            case "VM_CONFIG_SAMBA": tr("Samba rejected the configuration. Check smb.conf with testparm.")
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
                defer { try? writer.close() }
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
                        // read(upToCount:) may wait for a full buffer on a pipe. One POSIX
                        // read returns immediately when the service emits a short log line.
                        var storage = [UInt8](repeating: 0, count: 65_536)
                        while true {
                            let count = storage.withUnsafeMutableBytes { bytes in
                                Darwin.read(handle.fileDescriptor, bytes.baseAddress, bytes.count)
                            }
                            if count < 0 && errno == EINTR { continue }
                            guard count >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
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
