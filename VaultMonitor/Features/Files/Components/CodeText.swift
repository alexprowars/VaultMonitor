import SwiftUI
import AppKit

struct CodeText: NSViewRepresentable {
    @Binding var text: String
    let nginx: Bool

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
        editor.textLayoutManager?.renderingAttributesValidator = { [weak coordinator = context.coordinator] layout, fragment in
            coordinator?.highlight(layout, fragment: fragment)
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? NSTextView, !editor.string.utf8.elementsEqual(text.utf8) else { return }
        editor.string = text
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        let owner: CodeText
        private var rules: [(NSRegularExpression, NSColor)] = []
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
            }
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
        }
    }
}
