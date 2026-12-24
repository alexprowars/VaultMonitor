import SwiftUI
import AppKit

struct CodeText: NSViewRepresentable {
    @Binding var text: String
    let nginx: Bool
    var tools: Tools?
    var variables: Set<String> = []

    @MainActor final class Tools {
        weak var editor: NSTextView?

        func insert(_ text: String) {
            guard let editor else { return }
            editor.window?.makeFirstResponder(editor)
            editor.insertText(text, replacementRange: editor.selectedRange())
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let editor = scroll.documentView as! NSTextView
        editor.delegate = context.coordinator
        editor.isRichText = false
        editor.allowsUndo = true
        editor.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        editor.textColor = .labelColor
        editor.drawsBackground = false
        scroll.drawsBackground = false
        editor.textContainerInset = NSSize(width: 8, height: 10)
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.usesFindBar = true
        if let tools {
            tools.editor = editor
            let numbers = CodeLineNumbers(scrollView: scroll, orientation: .verticalRuler)
            numbers.clientView = editor
            numbers.ruleThickness = 46
            scroll.verticalRulerView = numbers
            scroll.hasVerticalRuler = true
            scroll.hasHorizontalRuler = false
            scroll.rulersVisible = true
        }
        editor.textLayoutManager?.renderingAttributesValidator = { [weak coordinator = context.coordinator] layout, fragment in
            coordinator?.highlight(layout, fragment: fragment)
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? NSTextView else { return }
        editor.isEditable = context.environment.isEnabled
        guard !editor.string.utf8.elementsEqual(text.utf8) else { return }
        editor.string = text
        scroll.verticalRulerView?.needsDisplay = true
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        let owner: CodeText
        private var rules: [(NSRegularExpression, NSColor)] = []
        private let placeholder = try? NSRegularExpression(pattern: #"\{\{([^{}\r\n]*)\}\}"#)
        init(_ owner: CodeText) {
            self.owner = owner
            let patterns: [(String, NSColor)] = [
                (#"\b\d+(\.\d+)?\b"#, .systemOrange),
                (#"\b(if|elif|then|else|fi|for|in|do|done|return|var|let|func|class|function|const|switch|break|import|from|def|try|except|true|false|null|on|off|yes|no|export|include|server|location|listen|proxy_pass|server_name|root|ssl_certificate)\b"#, .systemPurple),
                (#"(?m)^\s*[\w.-]+(?=\s*[:=])|\$[\w{}]+"#, .systemBlue),
                (#""[^"\r\n]*"|'[^'\r\n]*'"#, .systemRed),
                (#"(?m)(?:^|\s)(?:#|//).*$"#, .systemGreen)
            ]
            for (pattern, color) in patterns {
                if let regex = try? NSRegularExpression(pattern: pattern) { rules.append((regex, color)) }
            }
            if owner.nginx, let regex = try? NSRegularExpression(pattern: #"(?m)^\s*[a-z_]+\b"#) {
                rules.insert((regex, .systemBlue), at: 0)
            }
        }

        func textDidChange(_ notification: Notification) {
            if let editor = notification.object as? NSTextView {
                owner.text = editor.string
                editor.enclosingScrollView?.verticalRulerView?.needsDisplay = true
            }
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard owner.tools != nil, selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            let range = textView.selectedRange()
            let text = textView.string as NSString
            let start = text.lineRange(for: range).location
            let line = text.substring(with: NSRange(location: start, length: range.location - start))
            var indent = String(line.prefix { $0 == " " || $0 == "\t" })
            if line.trimmingCharacters(in: .whitespaces).hasSuffix("{") { indent += "    " }
            textView.insertText("\n" + indent, replacementRange: range)
            return true
        }

        // TextKit validates the paragraphs being displayed, including on scroll.
        // Rendering attributes stay out of the text, pasteboard and undo history.
        func highlight(_ layout: NSTextLayoutManager, fragment: NSTextLayoutFragment) {
            guard let content = layout.textContentManager,
                  let paragraph = fragment.textElement as? NSTextParagraph,
                  let origin = paragraph.elementRange?.location else { return }
            let source = paragraph.attributedString.string
            let full = NSRange(location: 0, length: source.utf16.count)
            layout.removeRenderingAttribute(.foregroundColor, for: fragment.rangeInElement)
            for (rule, color) in rules {
                for match in rule.matches(in: source, range: full) {
                    guard let from = content.location(origin, offsetBy: match.range.location),
                          let to = content.location(from, offsetBy: match.range.length),
                          let range = NSTextRange(location: from, end: to) else { continue }
                    layout.addRenderingAttribute(.foregroundColor, value: color, for: range)
                }
            }
            if owner.tools != nil, let placeholder {
                for match in placeholder.matches(in: source, range: full) {
                    guard let from = content.location(origin, offsetBy: match.range.location),
                          let to = content.location(from, offsetBy: match.range.length),
                          let range = NSTextRange(location: from, end: to) else { continue }
                    let name = (source as NSString).substring(with: match.range(at: 1))
                    let color: NSColor = owner.variables.contains(name) ? .systemTeal : .systemRed
                    layout.addRenderingAttribute(.foregroundColor, value: color, for: range)
                }
            }
        }
    }
}

private final class CodeLineNumbers: NSRulerView {
    override var isFlipped: Bool { true }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let editor = clientView as? NSTextView, let layout = editor.textLayoutManager,
              let visible = layout.textViewportLayoutController.viewportRange,
              let content = layout.textContentManager else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor
        ]
        let source = editor.string as NSString
        var index: Int?
        layout.enumerateTextLayoutFragments(from: visible.location, options: []) { fragment in
            let y = self.convert(fragment.layoutFragmentFrame.origin, from: editor).y + editor.textContainerOrigin.y
            guard y < rect.maxY else { return false }
            if index == nil {
                let offset = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
                index = source.substring(to: offset).filter(\.isNewline).count + 1
            }
            let number = String(index ?? 1) as NSString
            number.draw(at: NSPoint(x: self.ruleThickness - number.size(withAttributes: attributes).width - 4, y: y),
                        withAttributes: attributes)
            index? += 1
            return true
        }
    }
}
