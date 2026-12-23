import SwiftUI

struct Glyph: View {
    @Environment(\.commandPlacement) private var placement
    let name: String
    var color = Palette.accent
    var size: CGFloat = 38
    var body: some View {
        if placement == .row {
            Image(systemName: name).font(.panelSymbol).foregroundStyle(color)
                .fixedSize().frame(width: LayoutMetrics.rowIconWidth)
        } else {
            Image(systemName: name).font(.system(size: size * 0.46, weight: .medium))
                .foregroundStyle(color).frame(width: size, height: size)
                .background(color.opacity(0.11), in: RoundedRectangle(cornerRadius: size * 0.28))
        }
    }
}

struct SectionLabel: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title.uppercased()).font(.system(size: 10, weight: .bold)).tracking(1.3).foregroundStyle(Palette.muted)
    }
}

extension VerticalAlignment {
    private enum FieldCenter: AlignmentID {
        static func defaultValue(in dimensions: ViewDimensions) -> CGFloat { dimensions[VerticalAlignment.center] }
    }

    /// Align neighboring actions to the control, even when its label wraps or an error appears below.
    static let fieldCenter = VerticalAlignment(FieldCenter.self)
}

struct RequiredMark: View {
    var body: some View {
        Text("*").font(.controlLabel).foregroundStyle(Palette.red)
            .help(tr("Required")).accessibilityHidden(true)
    }
}

struct RequiredToggle: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: Spacing.tight) {
                Text(title)
                RequiredMark()
            }
        }.toggleStyle(.checkbox).accessibilityLabel(title + " · " + tr("Required"))
    }
}

struct Field<Content: View>: View {
    let label: String
    var hint = ""
    var required = false
    @ViewBuilder let content: () -> Content
    @Namespace private var group
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            HStack(spacing: Spacing.tight) {
                Text(label).font(.controlLabel)
                    .accessibilityLabel(required ? label + " · " + tr("Required") : label)
                    .accessibilityLabeledPair(role: .label, id: "field", in: group)
                if required { RequiredMark() }
                if !hint.isEmpty {
                    Spacer(minLength: 0)
                    Text(hint).font(.detailText).monospacedDigit()
                }
            }.foregroundStyle(Palette.muted)
                .alignmentGuide(.fieldCenter) { $0.height + Spacing.small + LayoutMetrics.fieldHeight / 2 }
            content().accessibilityLabeledPair(role: .content, id: "field", in: group)
        }
    }
}

/// Keep the entire field clickable while AppKit presents the options and checkmark.
struct FieldMenu<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    let values: [Value]
    var height = LayoutMetrics.fieldHeight
    var wraps = false
    var unavailable: Set<Value> = []
    let title: (Value) -> String

    var body: some View {
        Menu {
            // An inline picker with hidden labels can also hide the menu item titles on macOS.
            ForEach(values, id: \.self) { value in
                Toggle(title(value), isOn: Binding(
                    get: { selection == value },
                    set: { if $0 { selection = value } }
                )).toggleStyle(.automatic).disabled(unavailable.contains(value))
            }
        } label: {
            HStack(spacing: Spacing.small) {
                Text(title(selection)).font(.fieldText).lineLimit(wraps ? nil : 1).truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, wraps ? Spacing.small : 0)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.detailLabel).foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, Spacing.row).frame(minHeight: height)
            .contentShape(Rectangle()).panel(Palette.field, radius: LayoutMetrics.fieldRadius)
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .accessibilityLabel(label).accessibilityValue(title(selection)).help(title(selection))
    }
}

struct FormSection<Content: View>: View {
    let title: String
    let symbol: String
    let summary: String
    @Binding var expanded: Bool
    var invalid = false
    @ViewBuilder let content: () -> Content
    @Environment(\.editorReader) private var reader
    @State private var sectionID = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { expanded.toggle() } label: {
                HStack(spacing: Spacing.control) {
                    Image(systemName: invalid ? "exclamationmark.circle.fill" : symbol)
                        .font(.panelSymbol).frame(width: LayoutMetrics.rowIconWidth)
                        .foregroundStyle(invalid ? Palette.red : expanded ? Palette.accent : Palette.muted)
                    Text(title).font(.groupHeading).fixedSize()
                    Spacer(minLength: 0)
                    Text(summary).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.detailLabel).foregroundStyle(Palette.muted).frame(width: 14)
                }.padding(.horizontal, Spacing.panel).frame(height: 40).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title + (invalid ? " · " + tr("Error") : ""))
            .accessibilityValue(summary)
            .accessibilityHint(expanded ? tr("Collapse") : tr("Expand"))
            if expanded {
                Hairline().padding(.horizontal, Spacing.panel)
                VStack(alignment: .leading, spacing: Spacing.row, content: content)
                    .padding(Spacing.panel).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.panel().id(sectionID)
        .task(id: expanded) {
            guard expanded, !invalid else { return }
            await Task.yield()
            if !Task.isCancelled { reader?.scrollTo(sectionID) }
        }
    }
}

/// Use the full row for errors so a short input (e.g. port) stays aligned with its neighbors.
struct InlineForm<Content: View>: View {
    let title: String
    let message: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.control) {
            Text(title).font(.groupHeading)
            content().environment(\.inlineForm, true)
            if let message { FieldError(message: message) }
        }.padding(Spacing.row).panel()
    }
}

struct FieldError: View {
    let message: String
    var body: some View {
        Label(message, systemImage: "exclamationmark.circle.fill")
            .font(.detailLabel).foregroundStyle(Palette.red)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension EnvironmentValues {
    @Entry var editorReader: ScrollViewProxy?
    @Entry fileprivate var inlineForm = false
}

extension View {
    func formTarget<T>(_ target: T, _ issue: FormIssue<T>?) -> some View {
        modifier(ValidatedControl(issue: issue?.target == target ? issue : nil))
    }
}

private struct ValidatedControl<T: Hashable & Sendable>: ViewModifier {
    let issue: FormIssue<T>?
    @FocusState private var focused: Bool
    @Environment(\.editorReader) private var reader
    @Environment(\.inlineForm) private var inline

    func body(content: Content) -> some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            content.focused($focused)
                .accessibilityHint(issue?.message ?? "")
                .overlay {
                    if issue != nil || focused {
                        RoundedRectangle(cornerRadius: LayoutMetrics.fieldRadius)
                            .strokeBorder(issue == nil ? Palette.accent : Palette.red, lineWidth: 1.5)
                            .allowsHitTesting(false)
                    }
                }
            if !inline, let issue { FieldError(message: issue.message).id(issue.id) }
        }
        .task(id: issue?.id) {
            guard let issue else { return }
            // The field may have just appeared after switching a tab or opening a disclosure.
            await Task.yield()
            guard !Task.isCancelled else { return }
            reader?.scrollTo(issue.id)
            focused = true
        }
    }
}
