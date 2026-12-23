import SwiftUI

extension VMView {
    @ViewBuilder func diskCommands(_ drive: VMDrive, guest: VMGuest) -> some View {
        if let enabled = drive.discard {
            Button(tr("Disk tools")) {
                let parent = (drive.path as NSString).deletingLastPathComponent
                guard let pool = vm.feed.value?.availablePools.first(where: { $0.path == parent }) else {
                    model.error = tr("This disk must be in an active directory pool.")
                    return
                }
                vm.diskTarget = VMDiskTarget(pool: pool, image: drive.path, guest: guest, device: drive.device)
            }
            Button(enabled ? tr("Disable TRIM") : tr("Enable TRIM")) {
                var r = VMRequest(.discard, guest)
                r.device = drive.device
                r.image = drive.path
                r.mode = enabled ? "ignore" : "unmap"
                submit(r)
            }
        }
        Button(tr("Expand disk")) {
            vm.open(.resize, guest: guest) { $0.device = drive.device; $0.image = drive.path }
        }
        Button(tr("Detach disk")) {
            var r = VMRequest(.detach, guest)
            r.device = drive.device
            r.image = drive.path
            submit(r)
        }.disabled(guest.disks.filter { $0.kind == "disk" }.count < 2)
    }

    func displaySettings(_ guest: VMGuest, _ data: VMInventory) -> some View {
        VStack(alignment: .leading, spacing: Spacing.panel) {
            if guest.videoModel == nil && (guest.vncClipboard == nil || data.supportsClipboard != true) {
                Text(tr("No entries")).foregroundStyle(Palette.muted)
            }
            if let video = guest.videoModel {
                HStack {
                    Glyph(name: "rectangle.connected.to.line.below")
                    VStack(alignment: .leading) {
                        Text(video == "virtio" ? "VirtIO-GPU" : "VGA").font(.groupHeading)
                        Text(video == "virtio" ? tr("Dynamic resolution requires support from QEMU and the guest graphics driver.") :
                             guest.off ? tr("For dynamic resolution, choose VirtIO-GPU and install a compatible driver in the VM.") :
                             tr("Shut down the VM to switch to VirtIO-GPU for dynamic resolution."))
                            .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button(video == "virtio" ? tr("Use VGA") : tr("Use VirtIO-GPU")) {
                        submit(VMRequest(.video, guest))
                    }.buttonStyle(ActionStyle()).disabled(!guest.off || !guest.persistent || blocked)
                }
            }
            if let enabled = guest.vncClipboard, data.supportsClipboard == true {
                Divider()
                HStack {
                    Glyph(name: "clipboard")
                    VStack(alignment: .leading) {
                        Text(tr("VNC clipboard")).font(.groupHeading)
                        Text(!guest.off && !enabled ? tr("Shut down the VM to enable clipboard sharing.") :
                             tr("Requires a guest desktop with the SPICE agent. On Debian or Ubuntu, install spice-vdagent inside the VM."))
                            .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button(enabled ? tr("Disable") : tr("Enable")) {
                        submit(VMRequest(.clipboard, guest))
                    }.buttonStyle(ActionStyle()).disabled(!guest.off || !guest.persistent || blocked)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(Spacing.section).panel()
    }
}
