#if os(macOS)
import SwiftUI

/// A text field that formats digits while they are typed. See the field of the same name for iOS.
struct DigitField: View {
    @Binding var text: String
    let format: DigitFormat
    var isSecure = false

    var body: some View {
        // Whether a field hides what it holds is a matter of its class, so the two do not turn into each other.
        MacDigitField(text: $text, format: format, isSecure: isSecure)
            .id(isSecure)
    }
}

private struct MacDigitField: NSViewRepresentable {
    @Binding var text: String
    let format: DigitFormat
    let isSecure: Bool

    func makeNSView(context: Context) -> NSTextField {
        let field = isSecure ? NSSecureTextField() : NSTextField()
        field.delegate = context.coordinator
        field.setPlainLook()
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.typed.isFromOutside(text), field.stringValue != text {
            field.stringValue = text
            context.coordinator.shown = text
        }
        field.placeholderString = format.prompt
        field.font = (context.environment.font ?? .body).resolve(in: context.environment.fontResolutionContext).ctFont as NSFont
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: MacDigitField
        var typed = TypedTexts()
        /// What the field held before the edit it tells of.
        var shown = ""

        init(parent: MacDigitField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField, let editor = field.currentEditor() else { return }
            let edit = parent.format.following(shown, typed: editor.string, caret: editor.selectedRange.location)
            if editor.string != edit.text {
                editor.string = edit.text
            }
            editor.selectedRange = NSRange(location: edit.caret, length: 0)
            shown = edit.text
            typed.add(edit.text)
            parent.text = edit.text
        }
    }
}

/// A text field that takes typed letters only. See the field of the same name for iOS.
struct UnpastableField: NSViewRepresentable {
    @Binding var text: String

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.cell = Cell(textCell: "")
        field.isEditable = true
        field.isSelectable = true
        field.delegate = context.coordinator
        field.setPlainLook()
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text {
            field.stringValue = text
        }
        field.font = (context.environment.font ?? .body).resolve(in: context.environment.fontResolutionContext).ctFont as NSFont
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    private final class Cell: NSTextFieldCell {
        private lazy var editor: Editor = {
            let editor = Editor()
            editor.isFieldEditor = true
            return editor
        }()

        override func fieldEditor(for controlView: NSView) -> NSTextView? { editor }
    }

    /// Pasting, dropping and the services of other apps all go through what the editor can read.
    final class Editor: NSTextView {
        override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [] }
        override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [] }
        override func paste(_ sender: Any?) {}
        override func pasteAsPlainText(_ sender: Any?) {}
        override func pasteAsRichText(_ sender: Any?) {}
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: UnpastableField

        init(parent: UnpastableField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }
    }
}

/// A field that says when it gets the cursor. AppKit tells of that only once something is typed.
final class WordTextField: NSTextField {
    var onFocus: () -> Void = {}

    var text: String? {
        get { stringValue }
        set { stringValue = newValue ?? "" }
    }

    var isFirstResponder: Bool { currentEditor() != nil }

    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took {
            onFocus()
        }
        return took
    }

    func takeKeyboard() {
        window?.makeFirstResponder(self)
        scrollToVisible(bounds.insetBy(dx: 0, dy: -24))
    }

    func giveUpKeyboard() {
        window?.makeFirstResponder(nil)
    }
}

/// One word of the secret. See the field of the same name for iOS.
struct WordField: NSViewRepresentable {
    let text: String
    let index: Int
    let isLast: Bool
    let label: String
    let identifier: String
    let keyboard: WordKeyboard
    let onType: (String) -> Void
    let onLeave: (String) -> Void
    let onFocus: (Bool) -> Void
    let onReturn: (String) -> Void
    let onDeleteWhenEmpty: () -> Void

    func makeNSView(context: Context) -> WordTextField {
        let field = WordTextField()
        field.delegate = context.coordinator
        field.setPlainLook()
        field.isAutomaticTextCompletionEnabled = false
        field.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        field.setAccessibilityIdentifier(identifier)
        field.stringValue = text
        field.onFocus = { [weak coordinator = context.coordinator] in coordinator?.parent.onFocus(true) }
        keyboard.register(field, at: index)
        return field
    }

    func updateNSView(_ field: WordTextField, context: Context) {
        context.coordinator.parent = self
        field.setAccessibilityLabel(label)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: WordField

        init(parent: WordField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? WordTextField else { return }
            parent.onType(field.stringValue)
            // The space that ended the word, and the words that went to other fields, are still in this one.
            let word = parent.keyboard.entry.words[parent.index]
            if field.stringValue != word {
                field.stringValue = word
            }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? WordTextField else { return }
            parent.onLeave(field.stringValue)
            parent.onFocus(false)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
                case #selector(NSResponder.insertNewline(_:)):
                    parent.onReturn(textView.string)
                    return true
                case #selector(NSResponder.deleteBackward(_:)) where textView.string.isEmpty:
                    parent.onDeleteWhenEmpty()
                    return true
                default:
                    return false
            }
        }
    }
}

private extension NSTextField {
    /// The pages draw the frame around their fields themselves.
    func setPlainLook() {
        isBordered = false
        drawsBackground = false
        focusRingType = .none
        usesSingleLineMode = true
        lineBreakMode = .byTruncatingTail
        cell?.isScrollable = true
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }
}
#endif
