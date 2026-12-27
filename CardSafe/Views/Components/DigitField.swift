import SwiftUI
import UIKit

/// A text field that formats digits while they are typed.
///
/// SwiftUI's `TextField` only takes a reformatted text back after a render pass. Digits typed in the meantime get lost
/// or end up in the wrong place, so this field formats every edit before the next one can arrive.
struct DigitField: UIViewRepresentable {
    @Binding var text: String
    let format: DigitFormat
    var isSecure = false

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.delegate = context.coordinator
        field.keyboardType = .numberPad
        field.setContentHuggingPriority(.required, for: .vertical)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        if field.text != text {
            field.text = text
        }
        field.placeholder = format.prompt
        field.isSecureTextEntry = isSecure
        let font = context.environment.font ?? .body
        field.font = font.resolve(in: context.environment.fontResolutionContext).ctFont as UIFont
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: DigitField

        init(parent: DigitField) {
            self.parent = parent
        }

        func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
            let edit = parent.format.replacing(range, of: field.text ?? "", with: string)
            field.text = edit.text
            if let caret = field.position(from: field.beginningOfDocument, offset: edit.caret) {
                field.selectedTextRange = field.textRange(from: caret, to: caret)
            }
            parent.text = edit.text
            return false
        }
    }
}
