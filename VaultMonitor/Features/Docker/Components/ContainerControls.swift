import SwiftUI

struct ContainerControls: View {
    let item: ContainerRow
    @Environment(Workspace.self) private var model

    var body: some View {
        HStack(spacing: 2) {
            if item.state == "running" {
                control(.restart, "arrow.clockwise")
                control(.stop, "stop.fill")
            } else { control(.start, "play.fill") }
        }.disabled(model.changing)
    }

    private func control(_ action: Debian.ContainerAction, _ icon: String) -> some View {
        IconButton(icon, action.title) {
            model.propose {
                RemoteChange(title: "\(action.title) \(item.name)?", detail: "Docker · \(item.image)",
                             command: try action.command(id: item.id), destructive: action != .start)
            }
        }
    }
}
