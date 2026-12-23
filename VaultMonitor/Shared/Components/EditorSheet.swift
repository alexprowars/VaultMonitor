import SwiftUI

struct EditorHeader: View {
    let title: String
    let symbol: String
    let context: String

    var body: some View {
        HStack(spacing: Spacing.row) {
            Glyph(name: symbol)
            VStack(alignment: .leading, spacing: Spacing.tight) {
                Text(title).font(.dialogTitle).lineLimit(2)
                if !context.isEmpty {
                    Text(context).foregroundStyle(Palette.muted).lineLimit(1)
                        .truncationMode(.middle).help(context)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

/// A pending navigation is only committed when the user confirms discarding the draft.
@MainActor @Observable
final class DraftNavigation {
    var pending: (() -> Void)?

    func request(dirty: Bool, perform: @escaping () -> Void) {
        if dirty { pending = perform } else { perform() }
    }

    func selection<T: Equatable>(_ value: Binding<T>, dirty: Bool) -> Binding<T> {
        Binding(get: { value.wrappedValue }, set: { next in
            guard next != value.wrappedValue else { return }
            self.request(dirty: dirty) { value.wrappedValue = next }
        })
    }
}

extension View {
    func confirmDiscard(_ navigation: DraftNavigation) -> some View {
        alert(tr("Discard changes?"), isPresented: Binding(
            get: { navigation.pending != nil }, set: { if !$0 { navigation.pending = nil } }
        ), presenting: navigation.pending) { proceed in
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Discard"), role: .destructive) { proceed() }
        }
        .onDisappear { navigation.pending = nil }
    }
}

struct DraftCancel: View {
    let dirty: Bool
    var title = tr("Cancel")
    var onCancel: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var navigation = DraftNavigation()

    var body: some View {
        Button(title) {
            navigation.request(dirty: dirty, perform: close)
        }
        .buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
        .interactiveDismissDisabled(dirty)
        .confirmDiscard(navigation)
    }

    private func close() {
        if let onCancel { onCancel() } else { dismiss() }
    }
}

/// Keep navigation and actions outside the scrolling content, even with long localized errors.
struct EditorSheet<Content: View, Actions: View>: View {
    let title: String
    let symbol: String
    let context: String
    var width = LayoutMetrics.editorWidth
    var height = LayoutMetrics.editorHeight
    var page = 0
    var dirty = false
    var readOnly = false
    var message: String?
    var reveal: (() -> Void)?
    @ViewBuilder let content: () -> Content
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(spacing: Spacing.section) {
            EditorHeader(title: title, symbol: symbol, context: context)
            Hairline()
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.section, content: content)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Spacing.tight)
                        .environment(\.editorReader, reader)
                }.padding(-Spacing.tight)
            }.id(page)
            if let message {
                if let reveal {
                    Button(action: reveal) {
                        HStack {
                            FieldError(message: message).lineLimit(3).help(message)
                            Spacer()
                            Image(systemName: "arrow.up.forward.circle").foregroundStyle(Palette.red)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                } else {
                    FieldError(message: message).lineLimit(3).help(message)
                }
            }
            Hairline()
            HStack(spacing: Spacing.compact) {
                DraftCancel(dirty: dirty, title: readOnly ? tr("Close") : tr("Cancel"))
                Spacer(minLength: Spacing.compact)
                actions()
            }
        }
        .font(.panelText).foregroundStyle(Palette.text)
        .padding(.horizontal, Spacing.sheet).padding(.vertical, Spacing.workspace)
        .frame(minWidth: min(width, LayoutMetrics.formWidth), idealWidth: width, maxWidth: width)
        .frame(height: min(height, LayoutMetrics.editorHeight))
        .background(Palette.canvas).modifier(AppTheme())
        .interactiveDismissDisabled(dirty)
    }
}

struct WizardSteps: View {
    let titles: [String]
    let current: Int
    var invalid: Int?

    var body: some View {
        HStack(spacing: Spacing.control) {
            ForEach(titles.indices, id: \.self) { i in
                let color = invalid == i ? Palette.red : i <= current ? Palette.accent : Palette.muted
                HStack(spacing: Spacing.small) {
                    Image(systemName: invalid == i ? "exclamationmark.circle.fill" :
                          i < current ? "checkmark.circle.fill" : "\(i + 1).circle.fill")
                        .font(.system(size: 20)).foregroundStyle(color)
                    Text(titles[i]).font(.controlLabel)
                        .foregroundStyle(current == i || invalid == i ? color : i < current ? Palette.text : Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .ignore)
                .layoutPriority(1)
                .accessibilityLabel("\(i + 1) · " + titles[i] + (invalid == i ? " · " + tr("Error") : ""))
                .accessibilityAddTraits(i == current ? .isSelected : [])
                if i < titles.count - 1 {
                    (i < current ? Palette.accent.opacity(0.45) : Palette.border)
                        .frame(minWidth: 8, maxWidth: .infinity).frame(height: 1)
                }
            }
        }
    }
}
