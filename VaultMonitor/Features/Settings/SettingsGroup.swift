import SwiftUI

struct SettingsGroup<Content: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.control) {
            Text(title).font(.groupHeading)
            VStack(alignment: .leading, spacing: Spacing.row) { content() }
                .frame(maxWidth: .infinity, alignment: .leading).padding(15).panel()
            if let detail {
                Text(detail).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true).lineSpacing(2)
            }
        }
    }
}
