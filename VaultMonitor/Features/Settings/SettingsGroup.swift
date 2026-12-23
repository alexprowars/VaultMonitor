import SwiftUI

struct SettingsGroup<Content: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.compact) {
            Text(title).font(.groupHeading).accessibilityAddTraits(.isHeader)
            Group(subviews: content()) { rows in
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Hairline() }
                        row
                    }
                }
            }
            .font(.fieldText).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.row).panel()
            if let detail {
                Text(detail).font(.detailText).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true).lineSpacing(2)
            }
        }
    }
}

struct SettingsRow<Label: View, Control: View>: View {
    @ViewBuilder let label: () -> Label
    @ViewBuilder let control: () -> Control
    @Namespace private var group

    var body: some View {
        AdaptivePairLayout(minimumLabelWidth: 148) {
            VStack(alignment: .leading, spacing: Spacing.tight, content: label)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabeledPair(role: .label, id: "setting", in: group)
            HStack(spacing: Spacing.compact, content: control)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabeledPair(role: .content, id: "setting", in: group)
        }
        .padding(.vertical, Spacing.small)
        .frame(minHeight: LayoutMetrics.settingsRowHeight.upperBound)
    }
}

struct SettingsLabel: View {
    let title: String
    var detail: String?
    var symbol: String?

    var body: some View {
        HStack(spacing: Spacing.compact) {
            if let symbol {
                Image(systemName: symbol).font(.smallSymbol).frame(width: LayoutMetrics.rowIconWidth)
                    .foregroundStyle(Palette.accent).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: Spacing.tight) {
                Text(title)
                if let detail { Text(detail).font(.detailText).foregroundStyle(Palette.muted) }
            }
        }
    }
}

struct SettingsToggle: View {
    let title: String
    var detail: String?
    var symbol: String?
    @Binding var isOn: Bool

    var body: some View {
        SettingsRow {
            SettingsLabel(title: title, detail: detail, symbol: symbol)
        } control: {
            Toggle(title, isOn: $isOn)
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                .accessibilityLabel(title).accessibilityHint(detail ?? "")
        }
    }
}
