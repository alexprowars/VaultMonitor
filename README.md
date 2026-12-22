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

Check a service’s memory usage, read its latest logs, and open a terminal without leaving the dashboard. VaultMonitor uses OpenSSH on your Mac. Live monitoring works without installing an agent. The SwiftUI interface is available in English and Russian.

## Highlights

- **Track server performance** with per-core CPU usage, memory, disk I/O, network traffic, and load averages. Monitor temperatures and GPU memory on supported hardware. Pin CPU and RAM usage to the Mac menu bar.
- **Diagnose service issues** with a process tree, systemd and Supervisor controls, and logs. Filter the journal by service or severity, inspect systemd timers, and edit cron jobs.
- **Manage Docker and Compose** projects, containers, images, networks, and volumes. Start a Compose project from a Mac file or an Nginx or Redis template. Validate a draft against the project’s other files, review the diff, then save and deploy separately.
- **Manage KVM virtual machines** over SSH. Install the host tools, create Linux and Windows guests, monitor resources, open a console, take snapshots and schedule disk backups.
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

Download the **VaultMonitor** disk image and its matching `.sha256` file from [GitHub Releases](https://github.com/alexprowars/VaultMonitor/releases/latest). To check the download, run `shasum -a 256 -c VaultMonitor-0.3.0-arm64.dmg.sha256` in the folder containing both files, replacing `0.3.0` with the version you downloaded.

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

### Optional monitoring agent

Connect to the host and open **Settings → Monitoring → VaultMonitor Agent**. Choose **Install Agent** and confirm the server. VaultMonitor sends the matching Linux AMD64 or ARM64 executable over SSH, checks its SHA-256 digest and starts a systemd service. This requires Python 3, systemd and either root or sudo access on the server. Enter a sudo password only when required. VaultMonitor does not save it.

The service runs under a systemd-managed user without a listening network port. It collects host CPU counters, memory, uptime, disk activity and network traffic while the Mac is disconnected. If python3-libvirt and a read-only system libvirt socket are available, it also samples running VMs. The agent never changes VM configurations or starts machines.

- **Collection settings** defaults to a sample every 5 seconds, a single SQLite transaction every 5 minutes and 30 days of history. The agent also flushes on a normal stop. A crash or power loss can discard the pending batch. After a failed write it retries on the next interval and keeps up to 4,096 samples in memory. The oldest samples are dropped if this fills up. Cleanup runs on the first successful flush and then daily.
- **Written since start** reports the Linux process I/O counter. It does not measure physical NAND wear. The agent publishes service status under `/run/vaultmonitor-agent`.
- **Stop** saves pending samples and disables autostart. **Start** and **Restart** enable autostart. **Update Agent** appears when the app bundles a newer version or a different build of the same version. If the running agent fails its startup check after an update, VaultMonitor attempts to restore the previous version.
- **Uninstall** removes `/usr/local/bin/vaultmonitor-agent` and `/etc/systemd/system/vaultmonitor-agent.service`. Two independent options remove the SQLite history in `/var/lib/vaultmonitor-agent` and the settings in `/etc/vaultmonitor/agent.json`. Both default to keeping the data for a later installation. VM backup timers and jobs remain separate.

### Host and VM monitoring

Choose **Overview → Monitoring** or **VM → Monitoring** and select a machine. **Now** shows live SSH samples from the current session, up to five minutes for the host and the most recent 60 samples for a VM. These charts still work without an agent. The Overview CPU and network charts can also start with recent samples from the agent.

Install or update to **VaultMonitor Agent 1.1.0** in **Settings → Monitoring** to see historical data. Existing host CPU and RAM samples from 1.0 remain readable. Disk, network and per-VM charts begin with the first samples collected by 1.1. VM history follows the libvirt UUID across renames and remains available while the VM is off.

| Time range | Average per point |
| --- | --- |
| 1 hour | 1 minute |
| 24 hours | 5 minutes |
| 7 days | 30 minutes |
| 30 days | 2 hours |

Hover over a chart to inspect the same time across all four panels. Switch the disk chart between bytes per second and IOPS. Host disk totals cover whole devices. Network totals include non-loopback interfaces, so traffic forwarded across a bridge can be counted on multiple interfaces. VM CPU is normalized by allocated vCPUs. RSS measures the resident memory of the VM process on the host. Missing readings leave gaps.

The agent combines saved samples with its pending batch when reading history. Opening a chart does not force a write. The app uses SSH and a local Unix socket with peer credential checks on the host. Root and the account that installed the agent through sudo can query the running service. Only root can read a stopped agent’s private database from the app. A shorter retention setting limits the available history.

The VM information panel shows available IP addresses, the reported guest OS and QEMU process uptime. OS detection needs a connected QEMU Guest Agent inside the VM. An in-guest reboot may leave QEMU running. **Show preview** requests the current display through libvirt while the panel is open. It refreshes every 20 seconds and stores no images in the database.

### Install optional services

VaultMonitor checks the distribution, installed packages and available commands when you connect. Open **Security → Fail2Ban**, for example. If the component is missing, the tab shows the target server, distribution and package list. SSH login history remains available. A stopped service or insufficient privileges alone will never trigger an installation offer.

Choose **Install**, check the packages and confirm. The SSH terminal runs `apt-get update` followed by `apt-get install --no-remove`. APT may ask for confirmation, and non-root accounts may need a sudo password. Packages can start services. Close the terminal with **Done** to recheck the installation. Press **⌘R** after external changes.

The same workflow covers UFW, Docker and Compose, Samba, Nginx, PHP-FPM, Composer, Supervisor, Certbot, MySQL or MariaDB, PostgreSQL, Redis, cron and supporting utilities. Package choices follow the detected distribution and configured APT repositories. VaultMonitor never adds an external repository as part of this flow.

### Virtual machines

1. Open **VM → Install KVM** on an x86-64 Debian or Ubuntu host with AMD-V or Intel VT-x. Review the missing packages and confirm. Answer any APT or sudo prompts in the terminal and select **Done**. On a partially configured host, use **VM tools** to add missing utilities. VaultMonitor checks the system libvirt connection and KVM acceleration after installation.
2. Select a directory pool in **Storage** or create one on the system disk or a mounted volume under `/mnt`, `/srv` or `/media`. In **Server directory**, browse the server and choose **New folder** to create and open a directory immediately. It stays on the server even if you cancel pool creation. Click **Select this folder** to use it. You can also type a path and let VaultMonitor create missing folders when you confirm the pool. The default is `/var/lib/libvirt/images` on the system disk or `VirtualMachines/images` on a separate volume. On the system disk, choose a subfolder of `/var/lib/libvirt` or `/srv`. The SSH account needs access to the files and the libvirt system socket. QEMU must be able to traverse the path.
3. Use **Images → Upload image** to transfer a trusted ISO, qcow2, IMG or RAW file over SFTP. The transfer bar shows confirmed bytes and the current rate. Uploads keep up to 64 writes in flight and publish the file after the server acknowledges every block and closes the temporary file. In **Networks**, start an existing network or create a NAT or isolated network with optional DHCP. Bridge mode uses an existing Linux bridge. Check for overlaps with LAN, VPN and Docker subnets first.
4. Choose **Machines → New VM**. Start from an installer ISO or copy a standalone disk. Cloud-init adds a Linux user with passwordless sudo and an SSH public key. The Windows preset uses UEFI, an emulated TPM, SATA and e1000e. Review the network, disk location and boot options before confirming.

**Images → Download ISO** saves the installer directly on the selected server. Choose a directory pool, then select an x86-64 image or use **From URL**. Review the file name and choose **Download to server**. Keep the SSH session connected. You can switch sections during the download. The Images and Storage tabs show progress, speed and a cancel button. One download can run per session. The monitoring agent is optional.

The server reads the current [Debian](https://cdimage.debian.org/debian-cd/current/amd64/) Netinst and DVD 1 lists, the two newest [Ubuntu](https://releases.ubuntu.com/) LTS series for Server and Desktop, or the latest stable [Fedora](https://fedoraproject.org/releases.json) Server DVD, Server Netinst and Workstation Live release. The catalog checks the image against the publisher’s SHA-256 obtained over HTTPS. This does not verify a separate release signature.

For a custom URL, use a direct public HTTP or HTTPS link without embedded credentials. Supply a trusted SHA-256 when available. Without it, the app displays the calculated digest and marks it as unverified. Local and private addresses and redirects from HTTPS to HTTP are blocked. The SSH account needs write permission in the pool. The server checks free space, image format and any advertised size. It publishes the verified temporary file using a hard link, so the pool filesystem must support hard links. Existing files are preserved. Cancelling or disconnecting ends the transfer and discards the partial file. Start a new download to retry.

**Import a VM.** Open **VM → Machines → Import VM**. Start with a trusted offline export of one x86 VM. Shut down the source, consolidate snapshots and keep an independent backup. Select an active directory pool and browse the server or choose **Upload from Mac**. Select the archive, or upload the configuration together with its disks in one selection. Uploaded files remain in the selected folder after import.

| Source | Select in the wizard | Files to keep beside it |
| --- | --- | --- |
| VMware | OVA, OVF or VMX | A plain OVA contains its files. For OVF or VMX include all referenced VMDKs. An ESXi flat disk needs both the small descriptor and its matching flat file. |
| VirtualBox | OVA, OVF or VBOX | Include the referenced VDI or VMDK files for unpacked exports. |
| Proxmox VE | [VMA](https://raw.githubusercontent.com/proxmox/pve-qemu/master/vma_spec.txt), VMA.ZST, VMA.GZ or VMA.LZO | These are self-contained VM backups. The host needs `zstd` for ZST or `lzop` for LZO. |
| Proxmox VE | QEMU guest CONF | Export the corresponding volumes as QCOW2 or RAW files. For example, `local-lvm:vm-101-disk-0` maps to `vm-101-disk-0.qcow2` or `vm-101-disk-0.raw`. |

You can also select a standalone VMDK, VDI, QCOW2, IMG or RAW disk and enter the hardware settings manually. Use a single folder for the files. External paths, split extents, encrypted disk containers and dependent images are unsupported.

1. Choose **Inspect export**. Review the name, CPU, memory, firmware and boot disk. Match the original BIOS or UEFI mode. SATA supports five disks plus a CD drive. VirtIO supports up to 16 disks and requires guest drivers. The Windows setting selects a local-time clock, e1000e networking when connected and a fresh emulated TPM for UEFI.
2. Select a destination pool. Leave space for unpacking the archive and writing the new disks. The host converts each disk to QCOW2, checks its structure and [compares the contents](https://www.qemu.org/docs/master/tools/qemu-img.html) before registering a new libvirt domain. Existing paths are never replaced. Keep SSH connected. The progress bar allows cancellation until registration starts.
3. The copy starts out powered off with a fresh UUID and VNC. Networking defaults to disconnected. Review guest IP settings before connecting it to a network. The import omits snapshots, saved memory, source firmware variables, TPM state, shared folders and device assignments. Keep disk recovery keys available. After a hardware change the guest may need bootloader repair or new drivers.

**VM → Templates** offers built-in settings for Debian, Ubuntu Server, Fedora Workstation, Windows 11 and Linux Cloud-init. Choose **New VM** beside a template or select one in the first step of the VM wizard. Give the guest a unique name, review its resources, select the destination pool and confirm. The built-in presets require your own installer or cloud image.

- **New template** saves CPU, RAM, guest and firmware settings, disk capacity for ISO installations, network, display and clipboard settings. Select an ISO or standalone disk now or when creating a VM. A saved reference is checked against the current file. Cloud-init asks for a public key for each new VM. **Save as template** on the last wizard step saves the settings under the entered name without creating a VM.
- **From VM** or **Machines → ⋯ → Save VM as template** copies a powered-off guest’s current standalone RAW or qcow2 disks. Each deployment creates independent qcow2 disks and fresh libvirt identifiers. Network access and automatic startup are initially off. Check guest identities, stored credentials, SSH host keys and network configuration before connecting a copy. Attached ISOs, snapshots, TPM state and UEFI variables are excluded. Encrypted guests may need recovery keys.
- Server templates live in a private `.vaultmonitor-templates` directory in the selected active pool, accessible to the same SSH account. Keep SSH connected while disks are copied. Use **⋯** to edit settings or delete a template. Existing guests and source images remain independent. You can customize and save a built-in preset as a separate server template.

**Machines → ⋯ → VM resources** shows the persistent libvirt configuration. You can inspect a running VM. To save changes, shut it down fully and make sure it has no managed save image. The editor checks the guest and host capabilities again before saving. Unsupported advanced settings are preserved. The monitoring agent is optional.

- **Hardware** selects the number of vCPUs, RAM in MiB and the [CPU model](https://libvirt.org/formatdomaincaps.html#cpu-configuration). The list includes supported host modes and usable named models reported by libvirt. For live migration, choose a model available on both hosts.
- **CPU pinning** groups online logical CPU IDs by socket and physical core. Select a vCPU or all vCPUs, then click a core to toggle its threads together or choose threads individually. An underline marks a partial selection. **One core per vCPU** assigns consecutive physical cores, including their online siblings. **Reset all** restores unrestricted scheduling. [CPU affinity](https://libvirt.org/formatdomain.html#cpu-tuning) leaves those cores available to other processes.
- **Priorities** controls relative CPU and disk I/O weights under contention. Zero selects the host default. The total CPU limit covers the entire VM, including QEMU threads. For example, 150% gives a two-vCPU VM up to 1.5 logical CPUs of time. The soft memory limit is a reclaim target under memory pressure. Support depends on the host’s [cgroup controllers](https://docs.kernel.org/admin-guide/cgroup-v2.html) and I/O scheduler.
- **Disks** sets individual read and write limits in MiB/s and IOPS. **Network** sets [inbound and outbound averages](https://libvirt.org/formatnetwork.html#quality-of-service) per adapter in KiB/s and requires tc from iproute2. Set a limit to zero to clear it.

The same options are available for new VMs and saved templates. Set the adapter limits under **Network and boot** in the wizard. Templates captured from a VM start with the network disconnected and omit its adapter limits. Review CPU assignments before deploying a template after a hardware change.

Select a machine to inspect CPU, resident memory, disk and network rates, IP addresses and devices. Use **⋯** for autostart, cloning, resource changes and disk operations. Shut the guest down before changing its hardware. Removing a VM definition keeps its disk files. Live migration requires compatible hosts, shared storage, matching networks and preconfigured SSH from the source hypervisor to the destination. Disable autostart and remove snapshots and backup schedules before migrating. A successful migration removes the source definition.

**Disk tools** are available under **Machines → ⋯ → Disks → device** and in the file menu in **Storage** and **Images**. The disk must be a standalone RAW or QCOW2 file in an active directory pool. Shut down the VM completely first. Shared disks, encrypted images, backing chains, snapshots and tracked changes are unsupported. Keep a backup and avoid editing the disk with other tools while a job runs.

- **Compact** rewrites a RAW or QCOW2 image and skips zero-filled blocks. **Compress** also compresses QCOW2 data. Later writes can grow the image again. Both operations preserve the capacity visible to the guest. The app replaces the original atomically only if the verified image occupies less space on the host.
- **Convert** writes a new RAW or QCOW2 file in the same pool. You can compress the QCOW2 output. The original stays in the pool. For an attached disk, clear the connection checkbox to leave the VM on the original. The pool must support hard links. Existing files are never overwritten by conversion.
- Leave space for a temporary copy. **On disk** shows actual allocated storage, which can differ from the length of a sparse file. The panel shows an estimate, and the final allocation depends on the data and host filesystem. The server uses [qemu-img](https://www.qemu.org/docs/master/tools/qemu-img.html) to check QCOW2 structures, match virtual sizes and compare guest-visible contents. Keep SSH connected. The progress bar allows cancellation before the final save.

To reclaim space from files deleted inside the guest, use **Machines → ⋯ → Reclaim space with TRIM** on a running VM with QEMU Guest Agent. [TRIM](https://www.libvirt.org/manpages/virsh.html#domfstrim) applies to all supported mounted guest filesystems. It may make deleted data unrecoverable. VaultMonitor enables [discard forwarding](https://libvirt.org/formatdomain.html#hard-drives-floppy-disks-cdroms) when adding disk devices. To change it on an existing disk, power off the VM, choose **Disks → device → Enable TRIM** or **Disable TRIM**, then start the VM again. The VaultMonitor monitoring agent is optional for all disk tools.

**GPU and PCIe passthrough.** Open **VM → GPU / PCIe** to inspect the hypervisor’s hardware. Expand a row to see the addresses, IDs and drivers of its devices. Search by name, address, driver or group number. Install `pciutils` on the host if you want `lspci` model names. Numeric PCI IDs work without it.

1. Check that the host provides KVM, active IOMMU groups and [libvirt VFIO support](https://libvirt.org/formatdomaincaps.html). If no groups appear, check AMD IOMMU or Intel VT-d in the firmware and host kernel settings. **Load VFIO** runs `modprobe vfio-pci` as root after confirmation using the host’s existing module options. VaultMonitor leaves firmware, bootloader settings and startup files unchanged.
2. Shut down the VM completely and disable libvirt autostart. Select a spare device and inspect the entire [IOMMU group](https://docs.kernel.org/driver-api/vfio.html). **Assign group** reserves all listed functions for this VM, including a GPU’s audio function when grouped together. The app checks for bridges, system devices, boot graphics, displays in use, active network interfaces, attached drives, connected USB devices, visible open device files and other libvirt assignments. It requires visibility into host process descriptors to check device use. These checks cannot identify all hardware and driver conflicts. Keep independent access to the host.
3. Start the VM from VaultMonitor. It rechecks the group and devices before handing control to libvirt. An external start such as `virsh start` bypasses these checks. The host cannot use the assigned hardware while the VM runs. The virtual display remains available via VNC. Install guest GPU drivers separately and use the physical GPU output or a remote desktop inside the guest for accelerated graphics.
4. Shut down the VM to release its devices. [Libvirt manages driver detachment and reattachment](https://libvirt.org/formatdomain.html#usb-pci-scsi-devices). Devices previously bound to `vfio-pci` keep that driver. A physical GPU’s reset support depends on its hardware, firmware and driver. Use **Detach group** to remove a reservation, including one whose hardware is no longer present.

Remove assignments before snapshots or live migration. Host hardware is excluded from disk backups, clones and templates. VaultMonitor does not split groups, enable ACS overrides or disable IOMMU protections.

**USB passthrough.** Open **VM → USB** or **Machines → ⋯ → USB devices**. The list shows devices on the selected server, including their physical port, vendor and product IDs, and link speed. Search by name, ID, port or owner. New VMs have a virtual USB 3.0 controller. For a VM with USB disabled, power it off and choose **Enable USB 3.0**. Guest drivers are required.

- Use **Connect USB** on a running VM to hand the whole device to the guest until disconnection or shutdown. The host loses access, including any keyboard, network or storage functions on the same device. Use **Disconnect USB** to release it. Finish writes and safely eject storage inside the guest first.
- Choose **Connect at startup** while powered off or from **⋯** while running. The rule reserves the device for this VM. On starts initiated from VaultMonitor, it checks the port, vendor and product IDs and the serial number when present. Without a serial number, an identical replacement on that port can match. **Remove auto-connect** cancels future connections independently of the current session.
- The [USB host device](https://libvirt.org/formatdomain.html#usb-pci-scsi-devices) is attached to the live VM using its freshly resolved address. A [metadata entry](https://libvirt.org/html/libvirt-libvirt-domain.html#virDomainSetMetadata) stores the rule separately from the transient address. Libvirt autostart and launches by other tools skip these rules. USB is attached after startup, so do not depend on it for boot. Missing or busy devices are skipped and the VM stays running.
- The app checks for mounted volumes, swap, storage holders, active host network interfaces and existing libvirt assignments. It never unmounts a host volume or stops a service for you. Close applications using the device first. USB hubs and host controllers are excluded. Assignments from other tools are protected. Remove active connections and saved rules before live migration. Cloning and restoring disk backups do not transfer USB assignments.

**Shared folders.** Power off a persistent VM, open **VM → Shared folders** or **Machines → ⋯ → Shared folders** and choose **Add folder**. Browse or create a subdirectory on the hypervisor. Select a mounted data volume under `/mnt`, `/media` or `/srv`, or use a directory under `/srv` on the system disk. Keep shares separate from storage pools, VM disks and backup directories. Use a short unique mount tag such as `shared`. The host folder stays attached across restarts.

- **Read only** is the default. Write access lets a trusted guest modify and delete host files. Existing host ownership and permissions stay unchanged. When connected as root, a newly created folder grants the host’s `libvirt-qemu` group access if that account exists. Check UID and GID permissions for the intended guest user.
- [VirtioFS](https://libvirt.org/kbase/virtiofs.html) uses shared memory. VaultMonitor configures shared memfd backing when needed and preserves custom memory settings. Install the optional `virtiofsd` package from this panel where available. [Read-only VirtioFS](https://libvirt.org/formatdomain.html#filesystems) requires libvirt 11.0+ and virtiofsd 1.13+. [9p](https://docs.kernel.org/filesystems/9p.html) is an alternative for Linux guests. It uses mapped access and needs host filesystem permissions for QEMU and extended attributes for writes.
- Start Linux and select **Mount in Linux** to use QEMU Guest Agent with `guest-exec` enabled. The app creates an empty mount point under `/mnt/<tag>` if needed. **⋯ → Unmount in Linux** releases the mount. Without a guest agent, copy the mount command and run it in the guest terminal. The VaultMonitor monitoring agent is optional.
- Mounting lasts until unmount or reboot. To mount on boot, create the destination first and review **⋯ → Copy /etc/fstab entry** before adding the line inside Linux. Remove that line before renaming or detaching the folder. The app never edits the guest’s startup files.
- For a Windows guest, select VirtioFS. Follow the [virtio-win guide](https://virtio-win.github.io/Knowledge-Base/Virtiofs-qs) to install WinFsp and configure the driver and service inside Windows. The automatic mount button and copied shell commands are for Linux.
- **Detach folder** removes access from the powered-off VM and keeps host files. Back up these files separately. Snapshots and disk backups exclude their contents. Clones, templates and restored guests receive no host folders. Detach folders before live migration. A snapshot revert requires the same folder settings. VaultMonitor checks directory identity when starting a VM. Libvirt autostart and launches outside the app bypass this check, so arrange host volume mounting before automatic guest startup.

**QEMU Guest Agent.** Open **VM → Guest Agent**, the VM inspector or **Machines → ⋯ → QEMU Guest Agent**. This service runs inside each guest. The optional VaultMonitor Agent on the host collects monitoring history separately. New VMs have a VirtIO serial channel. For an existing VM with no channel, power it off, choose **Add agent channel**, then start it again. The panel checks the live port and requests the version and enabled features with [guest-info](https://www.qemu.org/docs/master/interop/qemu-ga-ref.html). A disconnected port can mean a missing package, driver or stopped service.

- **Debian, Ubuntu and Fedora** with systemd. In **Guest SSH settings**, save a root or sudo account for the VM. Set its IP manually if detection fails. Choose **Install or update**, review the guest name and confirm. Check the SSH fingerprint and enter any password in the terminal. The command checks the guest SMBIOS UUID against libvirt before changing packages or services. A missing or mismatched UUID stops the operation. Installation needs access to the guest distribution's repositories. The agent lets the host run enabled guest commands. Install it only on a trusted hypervisor.
- **Start**, **Stop** and **Restart** control the service over guest SSH. A stopped service may return on reboot. **Diagnostics** displays the package, port, service state and the last 40 journal entries. **Uninstall** runs the guest package manager interactively. Review its proposed changes. Removing the package keeps the channel and affects features including guest OS detection, TRIM and shared folder mounting.
- **Cloud-init**. Select **Install QEMU Guest Agent on first boot** in the creation wizard or a template. Choose a network with access to the package repositories. Cloud-init installs the package and starts the service on first boot. Check the result in **Guest Agent** after startup.
- **Windows**. Select the Windows tab and a storage pool. **Download VirtIO ISO** fills in the [stable VirtIO Windows ISO URL](https://github.com/virtio-win/virtio-win-pkg-scripts#downloads). You can also upload a trusted ISO in **Images**. With the VM off, select the image and CD/DVD drive and choose **Attach VirtIO ISO**. This can add a SATA CD/DVD drive to a compatible VM. Start Windows, install the VirtIO serial driver if needed, and run `guest-agent\qemu-ga-x86_64.msi` on 64-bit Windows as administrator. Use Windows Services to control the service and Installed apps to remove it. See [Windows guest agent installation](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/configuring_and_managing_virtualization/installing-and-managing-windows-virtual-machines-on-rhel_configuring-and-managing-virtualization).

**SSH into a guest.** Click **SSH** next to a running VM in **Machines** or its inspector, or choose **Console → Connect via SSH**. An independent guest tab opens in the built-in terminal. The Mac uses the existing hypervisor connection for [SSH forwarding](https://man.openbsd.org/ssh#W). The host must allow TCP forwarding and be able to reach the guest’s SSH service. This works with a private NAT address, without publishing a port or forwarding the Mac’s SSH agent.

- Set the guest user and port once under **⋯ → Guest SSH settings**. New cloud-init VMs provide the account name automatically. Leaving the IP empty looks up the current address at each connection from [libvirt](https://libvirt.org/html/libvirt-libvirt-domain.html#virDomainInterfaceAddresses) using DHCP leases, QEMU Guest Agent or the host ARP table. Select a detected address or enter an IPv4 or IPv6 address to pin it. For an existing host-side port forward you can explicitly enter loopback and its nonstandard port.
- By default, OpenSSH uses the Mac’s standard key files and SSH agent and can prompt for a guest password in the terminal if the guest allows it. Guest logins skip custom SSH configuration. You can also choose a VaultMonitor key from Keychain. An encrypted imported key prompts for its passphrase on each login. Passwords and passphrases are never saved.
- Compare the guest host key fingerprint with a trusted console before accepting it in the terminal. The [host key alias](https://man.openbsd.org/ssh_config#HostKeyAlias) in VaultMonitor’s separate `vm_known_hosts` file identifies the host profile, VM UUID and SSH port. A changed guest key blocks login. After a session ends, **New Session** checks the VM and resolves its address again.

In **Console**, choose **Open VNC** for a resizable display with keyboard and mouse input. The embedded viewer uses the existing SSH connection directly, with no listener on the Mac. It asks for the VM’s VNC password only if the display requires one. Use the toolbar to send Esc, F12 or Ctrl+Alt+Del. The built-in terminal also supports a guest serial port.

Use the **Full screen** button or the green window control. Move the pointer to the top edge to reveal the toolbar, or choose **VNC · SSH → Keep toolbar visible**. **Display settings** are saved locally for each server profile and VM.

- **Fit** shows the entire display and leaves the VM resolution alone. **1:1** maps one guest pixel to one physical screen pixel. **Zoom** adjusts that ratio from 25% to 300%. Hold ⌘ and scroll to pan.
- **Dynamic** requests the window's current size through VNC. **Request Retina resolution** uses the display's physical pixels. Requests fit within [QEMU's 5120 × 2160 VNC limits](https://github.com/qemu/qemu/blob/master/ui/vnc.h) and use widths divisible by eight. The viewer keeps the image fitted and reports the actual resolution. If the guest keeps its previous size, check its graphics driver, log into a compatible desktop and click **Retry**. [QEMU can forward the request](https://github.com/qemu/qemu/blob/master/ui/vnc.c) before the guest changes modes.
- VGA remains the default. Choose **VirtIO-GPU** during creation or shut down an existing VM and select **Console → Use VirtIO-GPU**. Only simple, single-head VGA and VirtIO configurations can be switched. [Video adapter support](https://libvirt.org/formatdomain.html#video-devices) is checked on the host. Prepare a compatible driver in the guest, especially on Windows. To revert, power the VM off and choose **Use VGA**. Installing QEMU Guest Agent alone does not enable display resizing.
- **Image quality** and **Compression** set [noVNC encoding preferences](https://novnc.com/noVNC/docs/API.html). The server and encoding determine their effect. **FPS limit** paces update requests from the viewer. **Show FPS and transfer rates** counts pixel-bearing framebuffer updates per second and VNC bytes before SSH overhead. A static desktop can show 0 FPS.
- The camera saves a PNG on the Mac. **VNC · SSH → Copy screenshot** puts it on the Mac clipboard. Both capture the guest framebuffer at its original resolution, excluding viewer controls and overlays.

**File transfers in VNC.** Click **SFTP** in the viewer toolbar. In a narrow window, look for the folder icon. The VM needs an SSH server with SFTP enabled and an account with access to the selected folders. VaultMonitor connects through the hypervisor using the VM’s **Guest SSH settings** and saved host key. Verify the fingerprint on first login. You can use an SSH key or the guest account password if allowed. Neither QEMU Guest Agent nor a separate SFTP client is required.

- Browse the Mac on the left and the VM on the right. Select files or folders and use **Upload to VM** or **Download to Mac**. You can also drag between panes or use Finder. An existing item with the same name blocks the copy. A folder containing a symbolic link or a special file cannot be copied as a whole.
- Use the queue to pause, resume or cancel a transfer. **Hide** returns to the VM while copies continue. Reopen **SFTP** to check progress or disconnect the file session. Closing the viewer, losing the connection or locking VaultMonitor stops the transfers. After reconnecting, check the destination for files already copied before starting a new transfer.

Choose **Keyboard** to show the on-screen keyboard below the display. Click Ctrl, Alt, Shift, AltGr or Super, then click a key to send the combination once. Select a modifier again to deselect it. **Send keys** sends just the selected modifiers together, useful for shortcuts such as Alt+Shift. The Russian interface shows both Latin and Cyrillic legends. The active keyboard layout in the guest determines what you type. The keyboard works in installers without a guest agent.

**VNC · SSH → Automatically reconnect VNC** is enabled by default for each window. After a dropped channel, the viewer checks the VM’s UUID, name and current display again. It retries after 1, 2, 4, 8, 15 and 30 seconds. Choose **Retry now** or **Stop** during the countdown. If the SSH connection drops, the window can resume after the app’s automatic SSH recovery reconnects to the same server. A new VNC connection clears selected modifiers and clipboard synchronization. Passwords are never replayed, and a rejected login stops automatic retries.

For **VNC clipboard**, enable the [QEMU clipboard channel](https://libvirt.org/formatdomain.html#channel) when creating a VM or under **Console** while the existing VM is powered off. This requires libvirt 8.4 or newer and QEMU 6.1 or newer. In a Debian or Ubuntu guest, run `sudo apt install spice-vdagent` and sign back into a [supported graphical session](https://manpages.debian.org/trixie/spice-vdagent/spice-vdagent.1.en.html). Other VNC clients connected to the same display may also receive shared text.

Choose **Clipboard** in the viewer to send text from the Mac or retrieve text copied in the guest. The limit is 64 KiB of plain text. Automatic sharing is off by default. When enabled for a session, the active viewer exchanges newly copied text in both directions. Bringing it to the front can send text copied in another Mac app. Closing the window or locking VaultMonitor clears the viewer’s copy. For an installer or a text console without an agent, **Type one line** sends up to 256 printable ASCII characters as keystrokes with no Enter. Use a US keyboard layout in the guest.

**Open tunnel** is available for external VNC and SPICE clients. New guests listen on the server’s loopback interface without a display password. Local users on the server, and users on the Mac while an external tunnel is open, can potentially access the display. Use these settings only on trusted hosts. Closing the viewer or tunnel sheet ends its connection. Locking VaultMonitor, switching servers or manually disconnecting SSH closes all viewers and tunnels and cancels pending retries.

**Snapshots** manages offline internal snapshots of standalone qcow2 disks. **Backups** creates full disk copies and a basic hardware manifest. Live backups are crash-consistent. For application consistency, shut down the guest first. Cloning and restoring create a new guest with new identifiers and omit TPM state and UEFI variables. Keep recovery keys separately. Review the new guest’s identity before connecting it to the network.

Daily backups require root and systemd. The app installs a per-VM worker in `/var/lib/vaultmonitor/vm-jobs` and a matching `vaultmonitor-vm-<UUID>` service and timer in `/etc/systemd/system`. The timer runs in server time while the Mac is disconnected. It checks the configured mount and device before writing. Recreate the schedule if the device changes. Backups accumulate until you remove them. Check free space and the systemd journal regularly. Removing a schedule retains existing copies.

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

You’ll need Xcode 26 or later, Go 1.26 or later, Python 3 and an Apple silicon Mac running macOS Tahoe 26.0 or later. Xcode runs [Agent/build.py](Agent/build.py) to cross-compile both Linux agents and package their license notices. The first build downloads the pinned Go modules. The server needs no Go toolchain.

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

Xcode packages the local [noVNC](https://github.com/novnc/noVNC/tree/v1.7.0) client and its [notices](VaultMonitor/Resources/Licenses/noVNC-LICENSE.txt). To regenerate the viewer after changing [the WebKit bridge](Scripts/VNC/viewer.js) or updating the pinned npm dependencies, run `bash Scripts/VNC/build.sh` with Node.js and npm. Normal builds and the server do not require Node.js for VNC.

### Tests

Run `(cd Agent && go test ./... && go vet ./...)` for the collector and SQLite storage. With Docker running, `bash Integration/agent.sh amd64` and `bash Integration/agent.sh arm64` each boot an isolated Debian 13 systemd guest in QEMU. The tests cover installation, monitoring, sudo, updates, rollback, shutdown and both removal options. The guest has no network adapter or access to host folders.

Run `make test` for the macOS suite and `python3 -I Integration/SiteReportTests.py` for local server-side tests. With Docker running, `bash Integration/projects.sh` exercises Nginx, PHP-FPM, MariaDB and PostgreSQL in a disposable Debian container. It uses a local test certificate and publishes no ports.

Run `bash Integration/guest-agent.sh` to test the guest service script with systemd, a VirtIO serial port and an offline package repository in an isolated Debian VM. This covers the UUID check, sudo installation, diagnostics, stop, start, restart and removal.

Run `bash Integration/usb.sh` to boot a disposable Debian hypervisor with two identical USB tablets and a USB disk emulated by QEMU. The test uses an inner libvirt guest. It needs no physical USB hardware or host mounts. Use `VM_TEST_PCI=1 bash Integration/usb.sh` to test a virtual IOMMU, GPU, audio and Ethernet devices with Linux VFIO. This test checks the actual QEMU device addresses and the return of the network interface to its host driver after shutdown.

Run `bash Integration/vm.sh` to test package detection, the libvirt test driver, ISO catalog parsing, offline HTTP downloads, template management, disk compaction, compression and booting a disposable QEMU guest after conversion in both directions. The suite also checks VGA and VirtIO-GPU switching, libvirt shared folder definitions, directory identity and snapshot guards. Use `VM_TEST_TRIM=1 bash Integration/vm.sh` for guest-side file exchange, read-only and unmount checks, and to measure space reclaimed by a guest running Debian with ext4 and QEMU Guest Agent. It also sends a VNC resize request, uses `modetest` in the headless guest to select the mode and verifies the new framebuffer size reported by QEMU. These tests use CPU emulation inside Docker with no host volumes, published ports or access to the host hypervisor.

Set `VM_TEST_LARAVEL=1` to install Laravel via Composer and check SQLite, MariaDB and PostgreSQL through Nginx. Set `VM_TEST_WORDPRESS=1` to download and verify WP-CLI and install WordPress in the container. Set `VM_TEST_RUNTIME=1` to verify the generated units with `systemd-analyze`, run Node.js behind Nginx and exercise process controls, logs and rollback with a running Supervisor daemon. These tests run without booting systemd.

## Architecture

VaultMonitor uses Swift 6, SwiftUI, and MVVM. Each [feature directory](VaultMonitor/Features) groups its views, view models, and server commands. [SessionModels](VaultMonitor/App/SessionModels.swift) owns each connection’s state. [SSHRequests](VaultMonitor/Core/SSH/SSHRequests.swift) limits concurrency, shares identical reads, and cancels work when the last subscriber leaves.
