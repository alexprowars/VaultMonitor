import SwiftUI

struct ContainerControls: View {
    let item: ContainerRow
    let isAvailable: @MainActor () -> Bool
    @Environment(Workspace.self) private var model

    var body: some View {
        HStack(spacing: Spacing.tight) {
            if item.isRunning {
                control(.stop, "stop.fill")
                control(.restart, "arrow.triangle.2.circlepath")
            } else { control(.start, "play.fill") }
        }.disabled(model.changing)
    }

    private func control(_ action: Debian.ContainerAction, _ icon: String) -> some View {
        IconButton(icon, action.title, subject: item.name) {
            model.propose {
                RemoteChange(title: "\(action.title) \(item.name)?", detail: "Docker · \(item.image)",
                             command: try action.command(id: item.id), destructive: action != .start)
                    .requiring(isAvailable)
            }
        }
    }
}
