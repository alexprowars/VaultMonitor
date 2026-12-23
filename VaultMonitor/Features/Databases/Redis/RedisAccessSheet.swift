import SwiftUI

struct RedisAccessSheet: View {
    let connection: SSHSession
    @State private var accounts = Feed<[RedisAccount]>()
    @State private var user = ""
    @State private var right = "get"
    @State private var pending: RemoteChange?
    @State private var issue: String?
    private var account: RedisAccount? { accounts.value?.first { $0.name == user } }

    var body: some View {
        EditorSheet(title: "Redis · " + tr("Privileges"), symbol: "person.badge.key.fill", context: connection.server.name,
                    width: LayoutMetrics.formWidth, height: 438, dirty: right != "get", message: issue) {
            if let error = accounts.error { Notice(text: error) }
            else if let account {
                HStack {
                    Picker(tr("User"), selection: $user) {
                        ForEach(accounts.value ?? []) { Text(verbatim: $0.name).tag($0.name) }
                    }
                    StateLabel(.enabled(account.enabled))
                }
                ScrollView {
                    Text(verbatim: account.commands).textSelection(.enabled).monospaced().frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 84).padding(Spacing.control).panel(Palette.field)
                Picker(tr("Command"), selection: $right) {
                    ForEach(RedisAccount.rights, id: \.self) { Text($0.uppercased()).tag($0) }
                }
                Text(tr("Redis ACL changes apply to all logical databases until configuration is reloaded."))
                    .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            } else if accounts.loading { ProgressView() }
            else { Text(tr("No editable Redis users. The current and default accounts are excluded.")) }
        } actions: {
            if let account {
                Button(tr("Revoke")) { prepare(account, true) }.buttonStyle(ActionStyle(destructive: true))
                Button(tr("Grant")) { prepare(account, false) }.buttonStyle(ActionStyle(primary: true))
            }
        }
        .modifier(ConfirmSheetAction(action: $pending, connection: connection))
        .task {
            await accounts.loadAccounts(on: connection)
            user = accounts.value?.first?.name ?? ""
        }
    }
    private func prepare(_ account: RedisAccount, _ revoke: Bool) {
        do { pending = try account.change(right, revoke: revoke) }
        catch { issue = error.localizedDescription }
    }
}
