import SwiftUI
import UIKit

/// Asks for a few words of the recovery sheet. Whoever can name them has the sheet, on paper or as a file,
/// and has not just tapped past it.
struct RecoveryCheckView: View {
    let check: RecoveryCheck
    let onPassed: () -> Void
    @EnvironmentObject private var vault: Vault
    @State private var answers: [String]
    @State private var isRejected = false

    init(check: RecoveryCheck, onPassed: @escaping () -> Void) {
        self.check = check
        self.onPassed = onPassed
        _answers = State(initialValue: Array(repeating: "", count: check.positions.count))
    }

    var body: some View {
        GuardianPage(alignment: .top) {
            GuardianSpeech(mood: isRejected ? .worried : .watching, size: 72,
                           line: isRejected ? "Das steht da nicht. Sieh noch einmal nach." : "Zeig mir, dass du den Bogen hast.")
            PageTitle(
                title: "Hast du den Bogen?",
                message: "Sieh auf deinem Ausdruck oder in deiner PDF nach und gib diese drei Wörter ein."
            )
            VStack(spacing: 12) {
                ForEach(Array(check.positions.enumerated()), id: \.offset) { index, position in
                    HStack(spacing: 12) {
                        Text("Wort \(position)")
                            .font(.callout.weight(.semibold))
                            .frame(width: 84, alignment: .leading)
                            .accessibilityIdentifier("recovery.check.position.\(index)")
                        UnpastableField(text: $answers[index])
                            .font(.body.monospaced())
                            .accessibilityIdentifier("recovery.check.word.\(index)")
                    }
                    .inputField()
                }
            }
            if isRejected {
                Label("Das stimmt nicht mit dem Bogen überein.", systemImage: "exclamationmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("recovery.check.error")
            }
            MainActionButton(title: "Prüfen", action: submit)
                .disabled(answers.contains { $0.isEmpty })
                .accessibilityIdentifier("recovery.check.submit")
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private func submit() {
        // The verdict appears below the fields, where the keyboard would cover it.
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        if vault.confirmRecoverySheet(check, answers: answers) {
            onPassed()
        } else {
            isRejected = true
        }
    }
}

/// A text field that takes typed letters only. What is pasted or dropped into it is refused, so the words
/// cannot be carried over from the place where the app itself shows them.
private struct UnpastableField: UIViewRepresentable {
    @Binding var text: String

    func makeUIView(context: Context) -> UITextField {
        let field = Field()
        field.delegate = context.coordinator
        field.textDropDelegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.keyboardType = .asciiCapable
        field.returnKeyType = .done
        field.setContentHuggingPriority(.required, for: .vertical)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        if field.text != text {
            field.text = text
        }
        let font = context.environment.font ?? .body
        field.font = font.resolve(in: context.environment.fontResolutionContext).ctFont as UIFont
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    private final class Field: UITextField {
        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            action == #selector(paste(_:)) ? false : super.canPerformAction(action, withSender: sender)
        }

        // Keyboard shortcuts and other callers reach paste without asking first.
        override func paste(_ sender: Any?) {}
    }

    final class Coordinator: NSObject, UITextFieldDelegate, UITextDropDelegate {
        var parent: UnpastableField

        init(parent: UnpastableField) {
            self.parent = parent
        }

        @objc func changed(_ field: UITextField) {
            parent.text = field.text ?? ""
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            field.resignFirstResponder()
            return true
        }

        func textDroppableView(_ view: UIView & UITextDroppable, proposalForDrop drop: UITextDropRequest) -> UITextDropProposal {
            UITextDropProposal(operation: .cancel)
        }
    }
}
