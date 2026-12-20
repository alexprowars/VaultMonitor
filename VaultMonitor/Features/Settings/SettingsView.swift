import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Workspace.self) private var model
    @Bindable var vm: SettingsViewModel

    var body: some View {
        HStack(spacing: 0) {
            navigation.frame(width: 207).background(Palette.sidebar)
            Palette.border.frame(width: 1)
            VStack(spacing: 0) {
                if let current = vm.current {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            Text(current.title).font(.system(size: 21, weight: .bold)).tracking(-0.4)
                            pane(current)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(Spacing.sheet)
                    }.id(current)
                } else {
                    EmptyMessage(icon: "magnifyingglass", title: tr("No matching settings"), detail: tr("Try a different search."))
                }
                Palette.border.frame(height: 1)
                HStack {
                    Text(tr("Changes are saved automatically.")).font(.detailText).foregroundStyle(Palette.muted)
                    Spacer()
                    Button(tr("Done")) { dismiss() }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                }.padding(.horizontal, 22).frame(height: 58)
            }
        }
        .font(.panelText).foregroundStyle(Palette.text)
        .frame(width: 718, height: 440).background(Palette.canvas)
        .modifier(AppTheme())
        .onExitCommand { if vm.query.isEmpty { dismiss() } else { vm.query = "" } }
        .onChange(of: Localization.shared.selection.language) { vm.section = .general; vm.query = "" }
        .interactiveDismissDisabled(model.access.busy)
    }

    private var navigation: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 9) {
                BrandMark().frame(width: 24, height: 24)
                Text(tr("Settings")).font(.dialogTitle)
            }.padding(.leading, Spacing.small)
            SearchBox(query: $vm.query, hint: tr("Search settings"))
            ScrollView {
                VStack(spacing: 3) {
                    ForEach(vm.results) { item in
                        Button { vm.section = item } label: {
                            HStack(spacing: Spacing.control) {
                                Image(systemName: item.icon).font(.smallSymbol).frame(width: 19)
                                Text(item.title).font(.itemLabel)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 11).frame(height: 34)
                            .foregroundStyle(vm.current == item ? Palette.onAccent : Palette.text)
                            .background { if vm.current == item { RoundedRectangle(cornerRadius: 8).fill(Palette.selection) } }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(vm.current == item ? .isSelected : [])
                    }
                }
            }
        }
        .padding(.horizontal, Spacing.row).padding(.top, 23).padding(.bottom, Spacing.row)
    }

    @ViewBuilder private func pane(_ section: SettingsSection) -> some View {
        switch section {
        case .general: LanguageSettings(); EditorSettings()
        case .appearance: AppearanceSettings()
        case .sidebar: SidebarSettings()
        case .monitoring: MonitoringSettings()
        case .terminal: TerminalSettings()
        case .security:
            SettingsGroup(title: tr("App Lock")) {
                AccessSettings()
                if model.access.enabled {
                    Divider()
                    HStack {
                        Button(tr("Lock VaultMonitor")) { model.lock() }.buttonStyle(ActionStyle())
                        Spacer()
                        Text("⇧⌘L").foregroundStyle(Palette.muted)
                    }
                }
            }
        }
    }
}
