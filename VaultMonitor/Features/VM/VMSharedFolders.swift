import SwiftUI

extension VMView {
    @ViewBuilder func sharedFolders(_ data: VMInventory) -> some View {
        if let guest = vm.current, let support = data.shareSupport {
            let folders = guest.shares ?? []
            let editable = !blocked && guest.persistent && guest.off
            HStack(spacing: Spacing.control) {
                guestPicker(data)
                Spacer(minLength: 0)
                if guest.running { VMSSHButton(guest: guest) }
                Button {
                    vm.shareEditor = VMShareDraft(guest: guest, mounts: data.mounts, support: support)
                } label: {
                    Label(tr("Add folder"), systemImage: "folder.badge.plus")
                }
                .buttonStyle(ActionStyle(primary: true))
                .disabled(!editable || data.mounts.isEmpty || (!support.virtiofs && !support.nineP))
            }
            if !support.virtiofs, let plan = model.sections.inventory?.plan(for: .virtiofs) {
                HStack(spacing: Spacing.control) {
                    Text(tr("VirtioFS requires virtiofsd on the host.")).foregroundStyle(Palette.muted)
                    Spacer()
                    InstallSoftwareButton(plan: plan, label: tr("Install VirtioFS"))
                }
            } else if !support.virtiofs && !support.nineP {
                Notice(text: tr("No VirtioFS or 9p support detected on the host."))
            }
            if !guest.off {
                Text(tr("Shut down the VM to add, edit or detach folders."))
                    .foregroundStyle(Palette.muted)
            }
            if folders.isEmpty {
                EmptyMessage(icon: "folder.badge.person.crop", title: tr("No shared folders"),
                             detail: tr("Choose a host folder and give it a mount tag. After starting Linux, mount the folder here or copy the command."))
                    .panel()
            } else {
                RecordList(rows: folders, error: nil, loading: vm.feed.loading) { share in
                    shareRow(share, guest: guest, data: data, support: support, editable: editable)
                }
                if guest.running && guest.guestAgent != true {
                    Text(tr("QEMU Guest Agent must be running and allow guest-exec. You can also copy the mount command."))
                        .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(tr("VM snapshots and backups exclude the contents of shared folders."))
                .font(.detailText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        } else if data.machines.isEmpty {
            PanelMessage(message: tr("No virtual machines"))
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func shareRow(_ share: VMShare, guest: VMGuest, data: VMInventory,
                          support: VMShareSupport, editable: Bool) -> some View {
        let canMount = !blocked && share.canMount(in: guest)
        return HStack(spacing: Spacing.control) {
            Glyph(name: share.readonly ? "folder" : "folder.badge.person.crop", size: 35)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: Spacing.compact) {
                    Text(share.managed ? share.destination : share.tag).font(.headline)
                        .truncationMode(.middle).help(share.tag)
                    Text(share.driver).font(.detailText).foregroundStyle(Palette.muted)
                    Text(share.access).font(.detailText).foregroundStyle(share.readonly ? Palette.muted : Palette.amber)
                }
                Text(share.path).foregroundStyle(Palette.muted).truncationMode(.middle).help(share.path)
            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if let command = share.mountCommand, let fstab = share.fstab {
                if canMount {
                    Button(tr("Mount in Linux")) { changeShare(.mountShare, share, guest) }
                        .buttonStyle(ActionStyle()).fixedSize()
                }
                IconButton("doc.on.doc", tr("Copy Linux mount command")) { copyShareText(command) }
                MoreMenu(subject: share.tag) {
                    Button(tr("Copy Linux mount command")) { copyShareText(command) }
                    Button(tr("Copy /etc/fstab entry")) { copyShareText(fstab) }
                    Button(tr("Unmount in Linux")) { changeShare(.unmountShare, share, guest) }.disabled(!canMount)
                    Divider()
                    Button(tr("Open in Files")) {
                        model.files.remote.add(share.path)
                        model.page = .files
                    }
                    Button(tr("Edit shared folder")) {
                        vm.shareEditor = VMShareDraft(guest: guest, mounts: data.mounts, support: support, share: share)
                    }.disabled(!editable)
                    Button(tr("Detach folder"), role: .destructive) {
                        changeShare(.detachShare, share, guest)
                    }.disabled(!editable)
                }
            } else {
                Text(tr("Managed externally")).foregroundStyle(Palette.muted)
            }
        }.padding(Spacing.row)
    }

    private func copyShareText(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func changeShare(_ op: VMShareRequest.Operation, _ share: VMShare, _ guest: VMGuest) {
        model.propose { try VMShareRequest(op, guest: guest, share: share).change(for: guest) }
    }
}
