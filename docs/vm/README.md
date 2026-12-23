[VaultMonitor](../../README.md#english) · [All guides](../README.md) · [Русский](README.ru.md)

# Virtual machines

Open **VM** in the sidebar. Start with the host’s list of machines, then open a guest to work with its console, recovery points or hardware.

![Machines on the hypervisor with status, live measurements and quick SSH, VNC and settings actions](../screenshots/vm.png)

**Machines**, **Storage**, **Networks**, **Templates** and **Backups** apply to the host. Click a machine name to open **Overview**, **Console**, **Snapshots**, **Backups** and **Settings** for that VM. Use the name menu to switch machines while keeping the current page. Click **Machines** to return to the filtered list. The status in each row opens the inspector, and the gear opens **CPU and memory** directly.

| Task | Jump to |
| --- | --- |
| Prepare a host | [KVM and the first VM](#kvm-and-the-first-vm) · [ISO downloads](#download-an-iso) · [Import](#import-a-vm) · [Templates](#templates) |
| Inspect or recover a guest | [Overview](#guest-overview) · [Snapshots and backups](#snapshots-and-backups) |
| Configure the guest | [Settings](#guest-settings) · [CPU and memory](#cpu-and-memory) · [Disks](#disk-tools) · [GPU and PCIe](#gpu-and-pcie) · [USB](#usb) |
| Integrate and connect | [Shared folders](#shared-folders) · [QEMU Guest Agent](#qemu-guest-agent) · [SSH](#guest-ssh) · [Console and VNC](#console-and-vnc) · [SFTP](#sftp-in-vnc) |

## Guest overview

![Overview of a running VM with agent state, IP address, CPU, RSS, disk activity and network rates](../screenshots/vm-overview.png)

The VM information panel shows available IP addresses, the reported guest OS and QEMU process uptime. OS detection needs a connected QEMU Guest Agent inside the VM. An in-guest reboot may leave QEMU running. **Show preview** requests the current display through libvirt while the panel is open. It refreshes every 20 seconds and stores no images in the database.

For chart intervals and collection when the Mac is disconnected, see [Overview](../overview/README.md). Use the host’s VaultMonitor Agent for history and the guest’s QEMU Guest Agent for in-guest operations.

## KVM and the first VM

1. Open **VM → Install KVM** on an x86-64 Debian or Ubuntu host with AMD-V or Intel VT-x. Review the missing packages and confirm. Answer any APT or sudo prompts in the terminal and select **Done**. On a partially configured host, use **VM tools** to add missing utilities. VaultMonitor checks the system libvirt connection and KVM acceleration after installation.
2. Select a directory pool in **Storage → Pools** or create one on the system disk or a mounted volume under `/mnt`, `/srv` or `/media`. In **Server directory**, browse the server and choose **New folder** to create and open a directory immediately. It stays on the server even if you cancel pool creation. Click **Select this folder** to use it. You can also type a path and let VaultMonitor create missing folders when you confirm the pool. The default is `/var/lib/libvirt/images` on the system disk or `VirtualMachines/images` on a separate volume. On the system disk, choose a subfolder of `/var/lib/libvirt` or `/srv`. The SSH account needs access to the files and the libvirt system socket. QEMU must be able to traverse the path.
3. Use **Storage → Images and disks → Upload image** to transfer a trusted ISO, qcow2, IMG or RAW file over SFTP. The transfer bar shows confirmed bytes and the current rate. Uploads keep up to 64 writes in flight and publish the file after the server acknowledges every block and closes the temporary file. In **Networks**, start an existing network or create a NAT or isolated network with optional DHCP. Bridge mode uses an existing Linux bridge. Check for overlaps with LAN, VPN and Docker subnets first.
4. Choose **Machines → New VM**. Start from an installer ISO or copy a standalone disk. Cloud-init adds a Linux user with passwordless sudo and an SSH public key. The Windows preset uses UEFI, an emulated TPM, SATA and e1000e. Review the network, disk location and boot options before confirming.

### Download an ISO

**Storage → Images and disks → Download ISO** saves the installer directly on the selected server. Choose a directory pool, then select an x86-64 image or use **From URL**. Review the file name and choose **Download to server**. Keep the SSH session connected. You can switch sections during the download. Both pages in Storage show progress, speed and a cancel button. One download can run per session. The monitoring agent is optional.

The server reads the current [Debian](https://cdimage.debian.org/debian-cd/current/amd64/) Netinst and DVD 1 lists, the two newest [Ubuntu](https://releases.ubuntu.com/) LTS series for Server and Desktop, or the latest stable [Fedora](https://fedoraproject.org/releases.json) Server DVD, Server Netinst and Workstation Live release. The catalog checks the image against the publisher’s SHA-256 obtained over HTTPS. This does not verify a separate release signature.

For a custom URL, use a direct public HTTP or HTTPS link without embedded credentials. Supply a trusted SHA-256 when available. Without it, the app displays the calculated digest and marks it as unverified. Local and private addresses and redirects from HTTPS to HTTP are blocked. The SSH account needs write permission in the pool. The server checks free space, image format and any advertised size. It publishes the verified temporary file using a hard link, so the pool filesystem must support hard links. Existing files are preserved. Cancelling or disconnecting ends the transfer and discards the partial file. Start a new download to retry.

## Import a VM

Open **VM → Machines → Import VM**. Start with a trusted offline export of one x86 VM. Shut down the source, consolidate snapshots and keep an independent backup. Select an active directory pool and browse the server or choose **Upload from Mac**. Select the archive, or upload the configuration together with its disks in one selection. Uploaded files remain in the selected folder after import.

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

## Templates

**VM → Templates** offers built-in settings for Debian, Ubuntu Server, Fedora Workstation, Windows 11 and Linux Cloud-init. Choose **New VM** beside a template or select one in the first step of the VM wizard. Give the guest a unique name, review its resources, select the destination pool and confirm. The built-in presets require your own installer or cloud image.

- **New template** saves CPU, RAM, guest and firmware settings, disk capacity for ISO installations, network, display and clipboard settings. Select an ISO or standalone disk now or when creating a VM. A saved reference is checked against the current file. Cloud-init asks for a public key for each new VM. **Save as template** on the last wizard step saves the settings under the entered name without creating a VM.
- **From VM** or **Machines → ⋯ → Save VM as template** copies a powered-off guest’s current standalone RAW or qcow2 disks. Each deployment creates independent qcow2 disks and fresh libvirt identifiers. Network access and automatic startup are initially off. Check guest identities, stored credentials, SSH host keys and network configuration before connecting a copy. Attached ISOs, snapshots, TPM state and UEFI variables are excluded. Encrypted guests may need recovery keys.
- Server templates live in a private `.vaultmonitor-templates` directory in the selected active pool, accessible to the same SSH account. Keep SSH connected while disks are copied. Use **⋯** to edit settings or delete a template. Existing guests and source images remain independent. You can customize and save a built-in preset as a separate server template.

## Guest settings

![CPU and memory editor in the selected VM with General, Devices and Integration groups](../screenshots/vm-settings.png)

| Group | Controls |
| --- | --- |
| General | General (autostart), CPU and memory, disks and the network adapter |
| Devices | USB, GPU / PCIe and display |
| Integration | Shared folders, Guest Agent and SSH |

Select a machine to inspect CPU, resident memory, disk and network rates, IP addresses and devices. Use **Settings → General** for autostart and **⋯** for cloning, saving templates and migration. Shut the guest down before changing its hardware. Removing a VM definition keeps its disk files. Live migration requires compatible hosts, shared storage, matching networks and preconfigured SSH from the source hypervisor to the destination. Disable autostart and remove snapshots and backup schedules before migrating. A successful migration removes the source definition.

### CPU and memory

**Settings → CPU and memory** shows the persistent libvirt configuration. You can inspect a running VM. To save changes, shut it down fully and make sure it has no managed save image. The editor checks the guest and host capabilities again before saving. Unsupported advanced settings are preserved. The monitoring agent is optional.

- **CPU and memory** selects the number of vCPUs, RAM in MiB and the [CPU model](https://libvirt.org/formatdomaincaps.html#cpu-configuration). The list includes supported host modes and usable named models reported by libvirt. For live migration, choose a model available on both hosts.
- **CPU pinning** groups online logical CPU IDs by socket and physical core. Select a vCPU or all vCPUs, then click a core to toggle its threads together or choose threads individually. An underline marks a partial selection. **One core per vCPU** assigns consecutive physical cores, including their online siblings. **Reset all** restores unrestricted scheduling. [CPU affinity](https://libvirt.org/formatdomain.html#cpu-tuning) leaves those cores available to other processes.
- **Priorities and limits** controls relative CPU and disk I/O weights under contention. Zero selects the host default. The total CPU limit covers the entire VM, including QEMU threads. For example, 150% gives a two-vCPU VM up to 1.5 logical CPUs of time. The soft memory limit is a reclaim target under memory pressure. Support depends on the host’s [cgroup controllers](https://docs.kernel.org/admin-guide/cgroup-v2.html) and I/O scheduler.
- **Disks → Disk limits** sets individual read and write limits in MiB/s and IOPS. **Network adapter → Network limits** sets [inbound and outbound averages](https://libvirt.org/formatnetwork.html#quality-of-service) per adapter in KiB/s and requires tc from iproute2. Set a limit to zero to clear it.

The same options are available for new VMs and saved templates. Set the adapter limits under **Network and boot** in the wizard. Templates captured from a VM start with the network disconnected and omit its adapter limits. Review CPU assignments before deploying a template after a hardware change.

### Disk tools

**Disk tools** are available under **Settings → Disks → ⋯** beside a device and in the file menu in **Storage → Images and disks**. The disk must be a standalone RAW or QCOW2 file in an active directory pool. Shut down the VM completely first. Shared disks, encrypted images, backing chains, snapshots and tracked changes are unsupported. Keep a backup and avoid editing the disk with other tools while a job runs.

- **Compact** rewrites a RAW or QCOW2 image and skips zero-filled blocks. **Compress** also compresses QCOW2 data. Later writes can grow the image again. Both operations preserve the capacity visible to the guest. The app replaces the original atomically only if the verified image occupies less space on the host.
- **Convert** writes a new RAW or QCOW2 file in the same pool. You can compress the QCOW2 output. The original stays in the pool. For an attached disk, clear the connection checkbox to leave the VM on the original. The pool must support hard links. Existing files are never overwritten by conversion.
- Leave space for a temporary copy. **On disk** shows actual allocated storage, which can differ from the length of a sparse file. The panel shows an estimate, and the final allocation depends on the data and host filesystem. The server uses [qemu-img](https://www.qemu.org/docs/master/tools/qemu-img.html) to check QCOW2 structures, match virtual sizes and compare guest-visible contents. Keep SSH connected. The progress bar allows cancellation before the final save.

To reclaim space from files deleted inside the guest, use **Settings → Disks → Reclaim space with TRIM** on a running VM with QEMU Guest Agent. [TRIM](https://www.libvirt.org/manpages/virsh.html#domfstrim) applies to all supported mounted guest filesystems. It may make deleted data unrecoverable. VaultMonitor enables [discard forwarding](https://libvirt.org/formatdomain.html#hard-drives-floppy-disks-cdroms) when adding disk devices. To change it on an existing disk, power off the VM, choose **Settings → Disks → ⋯ → Enable TRIM** or **Disable TRIM**, then start the VM again. The VaultMonitor monitoring agent is optional for all disk tools.

### GPU and PCIe

Open **Settings → GPU / PCIe** for a VM to inspect the hypervisor’s hardware. Expand a row to see the addresses, IDs and drivers of its devices. Search by name, address, driver or group number. Install `pciutils` on the host if you want `lspci` model names. Numeric PCI IDs work without it.

1. Check that the host provides KVM, active IOMMU groups and [libvirt VFIO support](https://libvirt.org/formatdomaincaps.html). If no groups appear, check AMD IOMMU or Intel VT-d in the firmware and host kernel settings. **Load VFIO** runs `modprobe vfio-pci` as root after confirmation using the host’s existing module options. VaultMonitor leaves firmware, bootloader settings and startup files unchanged.
2. Shut down the VM completely and disable libvirt autostart. Select a spare device and inspect the entire [IOMMU group](https://docs.kernel.org/driver-api/vfio.html). **Assign group** reserves all listed functions for this VM, including a GPU’s audio function when grouped together. The app checks for bridges, system devices, boot graphics, displays in use, active network interfaces, attached drives, connected USB devices, visible open device files and other libvirt assignments. It requires visibility into host process descriptors to check device use. These checks cannot identify all hardware and driver conflicts. Keep independent access to the host.
3. Start the VM from VaultMonitor. It rechecks the group and devices before handing control to libvirt. An external start such as `virsh start` bypasses these checks. The host cannot use the assigned hardware while the VM runs. The virtual display remains available via VNC. Install guest GPU drivers separately and use the physical GPU output or a remote desktop inside the guest for accelerated graphics.
4. Shut down the VM to release its devices. [Libvirt manages driver detachment and reattachment](https://libvirt.org/formatdomain.html#usb-pci-scsi-devices). Devices previously bound to `vfio-pci` keep that driver. A physical GPU’s reset support depends on its hardware, firmware and driver. Use **Detach group** to remove a reservation, including one whose hardware is no longer present.

Remove assignments before snapshots or live migration. Host hardware is excluded from disk backups, clones and templates. VaultMonitor does not split groups, enable ACS overrides or disable IOMMU protections.

### USB

![Host USB devices and their availability for the selected guest](../screenshots/vm-usb.png)

Open **Settings → USB** for a VM. The list shows devices on the selected server, including their physical port, vendor and product IDs, and link speed. Search by name, ID, port or owner. New VMs have a virtual USB 3.0 controller. For a VM with USB disabled, power it off and choose **Enable USB 3.0**. Guest drivers are required.

- Use **Connect USB** on a running VM to hand the whole device to the guest until disconnection or shutdown. The host loses access, including any keyboard, network or storage functions on the same device. Use **Disconnect USB** to release it. Finish writes and safely eject storage inside the guest first.
- Choose **Connect at startup** while powered off or from **⋯** while running. The rule reserves the device for this VM. On starts initiated from VaultMonitor, it checks the port, vendor and product IDs and the serial number when present. Without a serial number, an identical replacement on that port can match. **Remove auto-connect** cancels future connections independently of the current session.
- The [USB host device](https://libvirt.org/formatdomain.html#usb-pci-scsi-devices) is attached to the live VM using its freshly resolved address. A [metadata entry](https://libvirt.org/html/libvirt-libvirt-domain.html#virDomainSetMetadata) stores the rule separately from the transient address. Libvirt autostart and launches by other tools skip these rules. USB is attached after startup, so do not depend on it for boot. Missing or busy devices are skipped and the VM stays running.
- The app checks for mounted volumes, swap, storage holders, active host network interfaces and existing libvirt assignments. It never unmounts a host volume or stops a service for you. Close applications using the device first. USB hubs and host controllers are excluded. Assignments from other tools are protected. Remove active connections and saved rules before live migration. Cloning and restoring disk backups do not transfer USB assignments.

### Shared folders

Power off a persistent VM, open **Settings → Shared folders** and choose **Add folder**. Browse or create a subdirectory on the hypervisor. Select a mounted data volume under `/mnt`, `/media` or `/srv`, or use a directory under `/srv` on the system disk. Keep shares separate from storage pools, VM disks and backup directories. Use a short unique mount tag such as `shared`. The host folder stays attached across restarts.

- **Read only** is the default. Write access lets a trusted guest modify and delete host files. Existing host ownership and permissions stay unchanged. When connected as root, a newly created folder grants the host’s `libvirt-qemu` group access if that account exists. Check UID and GID permissions for the intended guest user.
- [VirtioFS](https://libvirt.org/kbase/virtiofs.html) uses shared memory. VaultMonitor configures shared memfd backing when needed and preserves custom memory settings. Install the optional `virtiofsd` package from this panel where available. [Read-only VirtioFS](https://libvirt.org/formatdomain.html#filesystems) requires libvirt 11.0+ and virtiofsd 1.13+. [9p](https://docs.kernel.org/filesystems/9p.html) is an alternative for Linux guests. It uses mapped access and needs host filesystem permissions for QEMU and extended attributes for writes.
- Start Linux and select **Mount in Linux** to use QEMU Guest Agent with `guest-exec` enabled. The app creates an empty mount point under `/mnt/<tag>` if needed. **⋯ → Unmount in Linux** releases the mount. Without a guest agent, copy the mount command and run it in the guest terminal. The VaultMonitor monitoring agent is optional.
- Mounting lasts until unmount or reboot. To mount on boot, create the destination first and review **⋯ → Copy /etc/fstab entry** before adding the line inside Linux. Remove that line before renaming or detaching the folder. The app never edits the guest’s startup files.
- For a Windows guest, select VirtioFS. Follow the [virtio-win guide](https://virtio-win.github.io/Knowledge-Base/Virtiofs-qs) to install WinFsp and configure the driver and service inside Windows. The automatic mount button and copied shell commands are for Linux.
- **Detach folder** removes access from the powered-off VM and keeps host files. Back up these files separately. Snapshots and disk backups exclude their contents. Clones, templates and restored guests receive no host folders. Detach folders before live migration. A snapshot revert requires the same folder settings. VaultMonitor checks directory identity when starting a VM. Libvirt autostart and launches outside the app bypass this check, so arrange host volume mounting before automatic guest startup.

### QEMU Guest Agent

Open **Settings → Guest Agent** or click the agent status in **Overview** or the VM inspector. This service runs inside each guest. The optional VaultMonitor Agent on the host collects monitoring history separately. New VMs have a VirtIO serial channel. For an existing VM with no channel, power it off, choose **Add agent channel**, then start it again. The panel checks the live port and requests the version and enabled features with [guest-info](https://www.qemu.org/docs/master/interop/qemu-ga-ref.html). A disconnected port can mean a missing package, driver or stopped service.

- **Debian, Ubuntu and Fedora** with systemd. In **Guest SSH settings**, save a root or sudo account for the VM. Set its IP manually if detection fails. Choose **Install or update**, review the guest name and confirm. Check the SSH fingerprint and enter any password in the terminal. The command checks the guest SMBIOS UUID against libvirt before changing packages or services. A missing or mismatched UUID stops the operation. Installation needs access to the guest distribution's repositories. The agent lets the host run enabled guest commands. Install it only on a trusted hypervisor.
- **Start**, **Stop** and **Restart** control the service over guest SSH. A stopped service may return on reboot. **Diagnostics** displays the package, port, service state and the last 40 journal entries. **Uninstall** runs the guest package manager interactively. Review its proposed changes. Removing the package keeps the channel and affects features including guest OS detection, TRIM and shared folder mounting.
- **Cloud-init**. Select **Install QEMU Guest Agent on first boot** in the creation wizard or a template. Choose a network with access to the package repositories. Cloud-init installs the package and starts the service on first boot. Check the result in **Guest Agent** after startup.
- **Windows**. Select the Windows tab and a storage pool. **Download VirtIO ISO** fills in the [stable VirtIO Windows ISO URL](https://github.com/virtio-win/virtio-win-pkg-scripts#downloads). You can also upload a trusted ISO in **Storage → Images and disks**. With the VM off, select the image and CD/DVD drive and choose **Attach VirtIO ISO**. This can add a SATA CD/DVD drive to a compatible VM. Start Windows, install the VirtIO serial driver if needed, and run `guest-agent\qemu-ga-x86_64.msi` on 64-bit Windows as administrator. Use Windows Services to control the service and Installed apps to remove it. See [Windows guest agent installation](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/configuring_and_managing_virtualization/installing-and-managing-windows-virtual-machines-on-rhel_configuring-and-managing-virtualization).

## Guest SSH

Click **SSH** next to a running VM in **Machines** or its inspector, or choose **Console → Connect via SSH**. An independent guest tab opens in the built-in terminal. The Mac uses the existing hypervisor connection for [SSH forwarding](https://man.openbsd.org/ssh#W). The host must allow TCP forwarding and be able to reach the guest’s SSH service. This works with a private NAT address, without publishing a port or forwarding the Mac’s SSH agent.

- Set the guest user and port once under **Settings → SSH → Guest SSH settings**. New cloud-init VMs provide the account name automatically. Leaving the IP empty looks up the current address at each connection from [libvirt](https://libvirt.org/html/libvirt-libvirt-domain.html#virDomainInterfaceAddresses) using DHCP leases, QEMU Guest Agent or the host ARP table. Select a detected address or enter an IPv4 or IPv6 address to pin it. For an existing host-side port forward you can explicitly enter loopback and its nonstandard port.
- By default, OpenSSH uses the Mac’s standard key files and SSH agent and can prompt for a guest password in the terminal if the guest allows it. Guest logins skip custom SSH configuration. You can also choose a VaultMonitor key from Keychain. An encrypted imported key prompts for its passphrase on each login. Passwords and passphrases are never saved.
- Compare the guest host key fingerprint with a trusted console before accepting it in the terminal. The [host key alias](https://man.openbsd.org/ssh_config#HostKeyAlias) in VaultMonitor’s separate `vm_known_hosts` file identifies the host profile, VM UUID and SSH port. A changed guest key blocks login. After a session ends, **New Session** checks the VM and resolves its address again.

## Console and VNC

![Guest SSH, serial console, VNC and external tunnel controls](../screenshots/vm-console.png)

In **Console**, choose **Open VNC** for a resizable display with keyboard and mouse input. The embedded viewer uses the existing SSH connection directly, with no listener on the Mac. It asks for the VM’s VNC password only if the display requires one. Use the toolbar to send Esc, F12 or Ctrl+Alt+Del. The built-in terminal also supports a guest serial port.

Use the **Full screen** button or the green window control. Move the pointer to the top edge to reveal the toolbar, or choose **VNC · SSH → Keep toolbar visible**. **Display settings** are saved locally for each server profile and VM.

- **Fit** shows the entire display and leaves the VM resolution alone. **1:1** maps one guest pixel to one physical screen pixel. **Zoom** adjusts that ratio from 25% to 300%. Hold ⌘ and scroll to pan.
- **Dynamic** requests the window's current size through VNC. **Request Retina resolution** uses the display's physical pixels. Requests fit within [QEMU's 5120 × 2160 VNC limits](https://github.com/qemu/qemu/blob/master/ui/vnc.h) and use widths divisible by eight. The viewer keeps the image fitted and reports the actual resolution. If the guest keeps its previous size, check its graphics driver, log into a compatible desktop and click **Retry**. [QEMU can forward the request](https://github.com/qemu/qemu/blob/master/ui/vnc.c) before the guest changes modes.
- VGA remains the default. Choose **VirtIO-GPU** during creation or shut down an existing VM and select **Settings → Display → Use VirtIO-GPU**. Only simple, single-head VGA and VirtIO configurations can be switched. [Video adapter support](https://libvirt.org/formatdomain.html#video-devices) is checked on the host. Prepare a compatible driver in the guest, especially on Windows. To revert, power the VM off and choose **Use VGA**. Installing QEMU Guest Agent alone does not enable display resizing.
- **Image quality** and **Compression** set [noVNC encoding preferences](https://novnc.com/noVNC/docs/API.html). The server and encoding determine their effect. **FPS limit** paces update requests from the viewer. **Show FPS and transfer rates** counts pixel-bearing framebuffer updates per second and VNC bytes before SSH overhead. A static desktop can show 0 FPS.
- The camera saves a PNG on the Mac. **VNC · SSH → Copy screenshot** puts it on the Mac clipboard. Both capture the guest framebuffer at its original resolution, excluding viewer controls and overlays.

### SFTP in VNC

Click **SFTP** in the viewer toolbar. In a narrow window, look for the folder icon. The VM needs an SSH server with SFTP enabled and an account with access to the selected folders. VaultMonitor connects through the hypervisor using the VM’s **Guest SSH settings** and saved host key. Verify the fingerprint on first login. You can use an SSH key or the guest account password if allowed. Neither QEMU Guest Agent nor a separate SFTP client is required.

- Browse the Mac on the left and the VM on the right. Select files or folders and use **Upload to VM** or **Download to Mac**. You can also drag between panes or use Finder. An existing item with the same name blocks the copy. A folder containing a symbolic link or a special file cannot be copied as a whole.
- Use the queue to pause, resume or cancel a transfer. **Hide** returns to the VM while copies continue. Reopen **SFTP** to check progress or disconnect the file session. Closing the viewer, losing the connection or locking VaultMonitor stops the transfers. After reconnecting, check the destination for files already copied before starting a new transfer.

### Keyboard and reconnection

Choose **Keyboard** to show the on-screen keyboard below the display. Click Ctrl, Alt, Shift, AltGr or Super, then click a key to send the combination once. Select a modifier again to deselect it. **Send keys** sends just the selected modifiers together, useful for shortcuts such as Alt+Shift. The Russian interface shows both Latin and Cyrillic legends. The active keyboard layout in the guest determines what you type. The keyboard works in installers without a guest agent.

**VNC · SSH → Automatically reconnect VNC** is enabled by default for each window. After a dropped channel, the viewer checks the VM’s UUID, name and current display again. It retries after 1, 2, 4, 8, 15 and 30 seconds. Choose **Retry now** or **Stop** during the countdown. If the SSH connection drops, the window can resume after the app’s automatic SSH recovery reconnects to the same server. A new VNC connection clears selected modifiers and clipboard synchronization. Passwords are never replayed, and a rejected login stops automatic retries.

### Clipboard and external tunnels

For **VNC clipboard**, enable the [QEMU clipboard channel](https://libvirt.org/formatdomain.html#channel) when creating a VM or under **Settings → Display** while the existing VM is powered off. This requires libvirt 8.4 or newer and QEMU 6.1 or newer. In a Debian or Ubuntu guest, run `sudo apt install spice-vdagent` and sign back into a [supported graphical session](https://manpages.debian.org/trixie/spice-vdagent/spice-vdagent.1.en.html). Other VNC clients connected to the same display may also receive shared text.

Choose **Clipboard** in the viewer to send text from the Mac or retrieve text copied in the guest. The limit is 64 KiB of plain text. Automatic sharing is off by default. When enabled for a session, the active viewer exchanges newly copied text in both directions. Bringing it to the front can send text copied in another Mac app. Closing the window or locking VaultMonitor clears the viewer’s copy. For an installer or a text console without an agent, **Type one line** sends up to 256 printable ASCII characters as keystrokes with no Enter. Use a US keyboard layout in the guest.

**Open tunnel** is available for external VNC and SPICE clients. New guests listen on the server’s loopback interface without a display password. Local users on the server, and users on the Mac while an external tunnel is open, can potentially access the display. Use these settings only on trusted hosts. Closing the viewer or tunnel sheet ends its connection. Locking VaultMonitor, switching servers or manually disconnecting SSH closes all viewers and tunnels and cancels pending retries.

## Snapshots and backups

**Snapshots** manages offline internal snapshots of standalone qcow2 disks. **Backups** creates full disk copies and a basic hardware manifest. The VM page lists copies and schedules for that UUID. **VM → Backups** shows the entire host archive, including copies of removed VMs and older copies without a source UUID. Live backups are crash-consistent. For application consistency, shut down the guest first. Cloning and restoring create a new guest with new identifiers and omit TPM state and UEFI variables. Keep recovery keys separately. Review the new guest’s identity before connecting it to the network.

Daily backups require root and systemd. The app installs a per-VM worker in `/var/lib/vaultmonitor/vm-jobs` and a matching `vaultmonitor-vm-<UUID>` service and timer in `/etc/systemd/system`. The timer runs in server time while the Mac is disconnected. It checks the configured mount and device before writing. Recreate the schedule if the device changes. Backups accumulate until you remove them. Check free space and the systemd journal regularly. Removing a schedule retains existing copies.

## Related guides

[Overview](../overview/README.md) · [Settings](../settings/README.md) · [Storage](../storage/README.md) · [Network](../network/README.md) · [Files](../files/README.md) · [Terminal](../terminal/README.md)
