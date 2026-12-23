import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Workspace.self) private var model
    @Bindable var vm: SettingsViewModel

    var body: some View {
        HStack(spacing: 0) {
            navigation.frame(width: LayoutMetrics.settingsSidebarWidth).background(Palette.sidebar)
            Divider()
            VStack(spacing: 0) {
                if let current = vm.current {
                    ScrollView {
                        VStack(alignment: .leading, spacing: Spacing.panel) {
                            Text(current.title).font(.settingsTitle).tracking(-0.4)
                                .accessibilityAddTraits(.isHeader)
                            pane(current)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Spacing.sheet)
                        .padding(.vertical, Spacing.section)
                    }.id(current)
                } else {
                    EmptyMessage(icon: "magnifyingglass", title: tr("No matching settings"), detail: tr("Try a different search."))
                }
                Hairline()
                HStack {
                    Text(tr("Changes are saved automatically.")).font(.detailText).foregroundStyle(Palette.muted)
                    Spacer()
                    Button(tr("Done")) { close(.done) }
                        .buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                        .disabled(model.access.busy).accessibilityIdentifier("settings.done")
                }.padding(.horizontal, Spacing.sheet).frame(height: LayoutMetrics.settingsFooterHeight)
            }
        }
        .font(.panelText).foregroundStyle(Palette.text)
        .frame(width: LayoutMetrics.settingsWindow.width, height: LayoutMetrics.settingsWindow.height)
        .background(Palette.canvas)
        .modifier(AppTheme())
        .onExitCommand { close(.escape) }
        .onChange(of: Localization.shared.selection.language) { vm.section = .general; vm.query = "" }
        .interactiveDismissDisabled(model.access.busy || !vm.query.isEmpty)
    }

    private func close(_ source: SettingsViewModel.Exit) {
        if vm.requestClose(source, busy: model.access.busy) { dismiss() }
    }

    private var navigation: some View {
        VStack(alignment: .leading, spacing: Spacing.section) {
            HStack(spacing: Spacing.control) {
                Image(systemName: "gearshape").font(.featureSymbol).foregroundStyle(Palette.accent)
                Text(tr("Settings")).font(.dialogTitle)
            }.padding(.leading, Spacing.small)
            SearchBox(query: $vm.query, hint: tr("Search settings"))
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(vm.results) { item in
                        SidebarItem(title: item.title, icon: item.icon, selected: vm.current == item) { vm.section = item }
                    }
                }
            }
        }
        .padding(.horizontal, Spacing.row).padding(.top, Spacing.sheet).padding(.bottom, Spacing.row)
    }

    @ViewBuilder private func pane(_ section: SettingsSection) -> some View {
        switch section {
        case .general:
            LanguageSettings()
            #if VAULTMONITOR_UPDATES
            UpdateSettings()
            #endif
            EditorSettings()
        case .appearance: AppearanceSettings()
        case .sidebar: SidebarSettings()
        case .monitoring: MonitoringSettings()
        case .terminal: TerminalSettings()
        case .security: AccessSettings()
        }
    }
}
