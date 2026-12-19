import SwiftUI

struct PanelTabs: View {
    @Binding var section: Int
    let titles: [String]
    var body: some View {
        Picker(tr("Category"), selection: $section) {
            ForEach(titles.indices, id: \.self) { Text(titles[$0]).tag($0) }
        }.pickerStyle(.segmented).labelsHidden().fixedSize()
    }
}
