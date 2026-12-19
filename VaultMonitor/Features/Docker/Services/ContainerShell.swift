import Foundation

extension Workspace {
    func openShell(in item: ContainerRow, bash: Bool = false) {
        do { newTab(title: item.name, command: try Debian.containerShell(id: item.id, bash: bash)) }
        catch { self.error = error.localizedDescription }
    }
}
