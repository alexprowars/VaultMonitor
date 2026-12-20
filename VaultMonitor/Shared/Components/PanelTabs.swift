import SwiftUI

struct PanelTabs: View {
    @Binding var section: Int
    let titles: [String]
    var body: some View {
        Picker(tr("Category"), selection: $section) {
            ForEach(titles.indices, id: \.self) { Text(titles[$0]).tag($0) }
        }.panelTabStyle().fixedSize()
    }
}

extension View {
    func panelTabStyle() -> some View {
        // Keep the row aligned when the adjacent search field or actions disappear.
        pickerStyle(.segmented).labelsHidden().controlSize(.large)
            .frame(minHeight: LayoutMetrics.buttonHeight)
    }
}
