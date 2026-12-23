import SwiftUI

extension VMView {
    @ViewBuilder func sharedFolders(_ data: VMInventory) -> some View {
        if let guest = vm.current, let support = data.shareSupport {
            let folders = guest.shares ?? []
            let editable = !blocked && guest.persistent && guest.off
            PanelToolbar {
                Text(tr("Shared folders")).font(.groupHeading)
            } trailing: {
                CreateButton(tr("Add folder")) {
                    vm.shareEditor = VMShareDraft(guest: guest, mounts: data.mounts, support: support)
                }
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
                let grid = RecordGrid(columns: [
                    .init(tr("Directory"), weight: 64, minimum: 144),
                    .init(tr("Driver"), weight: 15, minimum: 68),
                    .init(tr("Access"), weight: 21, minimum: 76)
                ], actionsWidth: LayoutMetrics.rowActionsWidth(3))
                RecordList(rows: folders, error: nil, loading: vm.feed.loading, header: { grid.header }) { share in
                    shareRow(share, guest: guest, data: data, support: support, editable: editable, grid: grid)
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
                          support: VMShareSupport, editable: Bool, grid: RecordGrid) -> some View {
        let canMount = !blocked && share.canMount(in: guest)
        return grid.row {
            HStack(spacing: Spacing.small) {
                Glyph(name: share.readonly ? "folder" : "folder.badge.person.crop")
                VStack(alignment: .leading, spacing: Spacing.tight) {
                    Text(share.managed ? share.destination : share.tag).font(.rowTitle).help(share.tag)
                    Text(share.path).font(.detailText).foregroundStyle(Palette.muted).help(share.path)
                }.truncationMode(.middle)
            }
            Text(share.driver).foregroundStyle(Palette.muted)
            Text(share.access).foregroundStyle(share.readonly ? Palette.muted : Palette.amber).help(share.access)
        } commands: {
            HStack(spacing: Spacing.tight) {
                if let command = share.mountCommand, let fstab = share.fstab {
                    if canMount {
                        IconButton("externaldrive.badge.plus", tr("Mount in Linux"), subject: share.tag) {
                            changeShare(.mountShare, share, guest)
                        }
                    }
                    IconButton("doc.on.doc", tr("Copy Linux mount command"), subject: share.tag) { copyShareText(command) }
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
                    Text(tr("Managed externally")).font(.detailText).foregroundStyle(Palette.muted)
                        .lineLimit(2).multilineTextAlignment(.trailing).help(tr("Managed externally"))
                }
            }.frame(maxWidth: .infinity, alignment: .trailing)
        }.recordInsets(.detail)
    }

    private func copyShareText(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func changeShare(_ op: VMShareRequest.Operation, _ share: VMShare, _ guest: VMGuest) {
        model.propose { try VMShareRequest(op, guest: guest, share: share).change(for: guest) }
    }
}
