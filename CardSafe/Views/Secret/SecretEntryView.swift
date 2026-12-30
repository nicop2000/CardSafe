import AVFoundation
import SwiftUI
import VisionKit

/// Where a secret is entered: it is scanned from another device or the recovery sheet, or its words are typed in.
/// It stands on the lock screen in place of the password field while this device lacks the vault's secret,
/// and in the open app where the secret of a separate vault is asked for.
struct SecretEntryView: View {
    /// What the accessibility identifiers of the parts begin with.
    let identifier: String
    /// Takes the words that were scanned or typed. Says what is wrong with them, or nothing once they are taken.
    let take: (String) -> LocalizedStringKey?
    @State private var rejection: LocalizedStringKey?
    @State private var showScanner = false
    @StateObject private var keyboard: WordKeyboard

    init(identifier: String, take: @escaping (String) -> LocalizedStringKey?) {
        self.identifier = identifier
        self.take = take
        _keyboard = StateObject(wrappedValue: WordKeyboard(suggestionIdentifier: identifier + ".suggestion"))
    }

    private var entry: PhraseEntry { keyboard.entry }

    /// As many in a row as the recovery sheet has, so a field stands where its word stands there.
    private static let columns = 3

    var body: some View {
        VStack(spacing: 12) {
            if CodeScanner.isSupported {
                MainActionButton(title: "QR-Code scannen", systemImage: "qrcode.viewfinder") {
                    showScanner = true
                }
                .accessibilityIdentifier(identifier + ".scan")
            }
            Text("Tippe jedes Wort in das Feld mit seiner Nummer. Das Leerzeichen springt ins nächste Feld, und du kannst auch alle 24 Wörter auf einmal einfügen.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(identifier + ".instruction")
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(Array(stride(from: 0, to: entry.words.count, by: Self.columns)), id: \.self) { first in
                    GridRow {
                        ForEach(first..<min(first + Self.columns, entry.words.count), id: \.self) { index in
                            wordField(index)
                        }
                    }
                }
            }
            .privacySensitive()
            Text("\(entry.enteredCount) von \(VaultSecret.wordCount) Wörtern")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityIdentifier(identifier + ".count")
            if let rejection {
                SecretRejectionLabel(message: rejection)
                    .accessibilityIdentifier(identifier + ".error")
            }
            Button(action: submit) {
                Text("Wörter prüfen")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .disabled(!entry.isComplete)
            .accessibilityIdentifier(identifier + ".submit")
        }
        .sheet(isPresented: $showScanner) {
            CodeScannerSheet(take: take)
        }
    }

    private func wordField(_ index: Int) -> some View {
        let isMarked = entry.isMarked(index)
        return HStack(spacing: 4) {
            Text(verbatim: "\(index + 1)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(isMarked ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                .frame(minWidth: 16, alignment: .trailing)
                .accessibilityHidden(true)
            WordField(
                text: entry.words[index],
                index: index,
                isLast: index == entry.words.count - 1,
                label: isMarked ? String(localized: "Wort \(index + 1), kein Wort der Liste") : String(localized: "Wort \(index + 1)"),
                identifier: identifier + ".word.\(index)",
                keyboard: keyboard,
                onType: { text in
                    // A field that is typed in has the cursor, whatever was known of it before.
                    keyboard.change {
                        $0.moveFocus(to: index)
                        $0.edit(index, to: text)
                    }
                    keyboard.moveToFocus()
                },
                onLeave: { text in
                    keyboard.change { $0.edit(index, to: text) }
                },
                onFocus: { hasFocus in
                    keyboard.change {
                        if hasFocus {
                            $0.moveFocus(to: index)
                        } else if $0.focus == index {
                            $0.moveFocus(to: nil)
                        }
                    }
                },
                onReturn: { text in
                    keyboard.change {
                        $0.edit(index, to: text)
                        $0.moveFocus(to: index)
                        $0.advance()
                    }
                    keyboard.moveToFocus()
                    if index == entry.words.count - 1, entry.isComplete {
                        submit()
                    }
                },
                onDeleteWhenEmpty: {
                    keyboard.change {
                        $0.moveFocus(to: index)
                        $0.stepBack()
                    }
                    keyboard.moveToFocus()
                }
            )
        }
        .padding(.horizontal, 8)
        .frame(height: 38)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isMarked ? AnyShapeStyle(.red) : AnyShapeStyle(Color(.separator).opacity(0.6)), lineWidth: isMarked ? 1.5 : 1)
        )
    }

    private func submit() {
        keyboard.takeWhatIsTyped()
        // The fields keep their words and the cursor after a rejection, so the word that is wrong can be corrected right away.
        rejection = take(entry.phrase)
        if rejection == nil {
            keyboard.change { $0 = PhraseEntry() }
        }
    }
}

/// One word of the secret. A UIKit field, because the delete key in an empty field and what is pasted
/// both have to be seen before the field takes them, and SwiftUI's field tells of neither.
private struct WordField: UIViewRepresentable {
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

    func makeUIView(context: Context) -> UITextField {
        let field = Field()
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.smartInsertDeleteType = .no
        field.keyboardType = .asciiCapable
        field.returnKeyType = isLast ? .done : .next
        field.font = .monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .footnote).pointSize, weight: .regular)
        field.adjustsFontSizeToFitWidth = true
        field.minimumFontSize = 9
        field.inputAccessoryView = keyboard.bar
        field.accessibilityIdentifier = identifier
        field.setContentHuggingPriority(.required, for: .vertical)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.text = text
        keyboard.register(field, at: index)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        (field as? Field)?.onDeleteWhenEmpty = onDeleteWhenEmpty
        field.accessibilityLabel = label
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    private final class Field: UITextField {
        var onDeleteWhenEmpty: () -> Void = {}

        override func deleteBackward() {
            if text?.isEmpty ?? true {
                onDeleteWhenEmpty()
            } else {
                super.deleteBackward()
            }
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: WordField

        init(parent: WordField) {
            self.parent = parent
        }

        /// The field tells of a letter only after it has taken it, and under a burst of keys later than
        /// that. By then it may have been left, and its word is no longer for it to say.
        @objc func changed(_ field: UITextField) {
            guard field.isFirstResponder else { return }
            parent.onType(field.text ?? "")
        }

        /// Letters are left to the field, which keeps the cursor where it is. Everything else ends a word
        /// or brings several, and where those go is not for this field to say.
        func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
            guard !string.allSatisfy(\.isLetter) else {
                // Under a burst of keys the field does not always tell of the change it then makes.
                DispatchQueue.main.async { [weak self, weak field] in
                    if let self, let field {
                        self.changed(field)
                    }
                }
                return true
            }
            let current = field.text ?? ""
            guard let range = Range(range, in: current) else { return false }
            parent.onType(current.replacingCharacters(in: range, with: string))
            return false
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            parent.onReturn(field.text ?? "")
            return false
        }

        func textFieldDidBeginEditing(_ field: UITextField) {
            parent.onFocus(true)
        }

        func textFieldDidEndEditing(_ field: UITextField) {
            parent.onLeave(field.text ?? "")
            parent.onFocus(false)
        }
    }
}

/// What the word fields share: the words as they are typed, the keyboard, which is handed from field to
/// field before the next key arrives, and the bar above it with the words the typed beginning can become
/// and the number of words that are in. The bar is above the keyboard because anything below the fields is
/// behind it while typing.
///
/// The words are kept here and not in the view's state: keys also arrive while the page is being laid out,
/// when the keyboard comes up or the page scrolls to the next row, and a view's state takes nothing then.
/// For the same reason a word that the entry changes is written into its field here and not by the next
/// render, which could put an older word over letters the field has taken since.
@MainActor
private final class WordKeyboard: ObservableObject {
    private final class Slot {
        weak var field: UITextField?
    }

    private(set) var entry = PhraseEntry()
    let suggestionIdentifier: String
    private lazy var host = UIHostingController(rootView: SuggestionBar(keyboard: self))
    private var slots: [Int: Slot] = [:]

    init(suggestionIdentifier: String) {
        self.suggestionIdentifier = suggestionIdentifier
    }

    var bar: UIView {
        if !host.isViewLoaded {
            host.view.backgroundColor = .clear
            host.view.frame = CGRect(x: 0, y: 0, width: 320, height: 48)
            host.view.autoresizingMask = .flexibleWidth
        }
        return host.view
    }

    func register(_ field: UITextField, at index: Int) {
        let slot = Slot()
        slot.field = field
        slots[index] = slot
    }

    func change(_ edit: (inout PhraseEntry) -> Void) {
        let before = entry
        edit(&entry)
        guard entry != before else { return }
        for (index, word) in entry.words.enumerated() where word != before.words[index] {
            if let field = slots[index]?.field, field.text != word {
                field.text = word
            }
        }
        // Told after the layout that may be under way, which would not hear of it.
        DispatchQueue.main.async { [weak self] in
            self?.objectWillChange.send()
        }
    }

    /// Gives the keyboard to the field the entry is in. Waiting for the next render would let fast typing
    /// put letters into the field that was just left.
    func moveToFocus() {
        if let focus = entry.focus {
            guard let field = slots[focus]?.field, !field.isFirstResponder else { return }
            field.becomeFirstResponder()
            reveal(field)
        } else {
            slots.values.compactMap(\.field).first(where: \.isFirstResponder)?.resignFirstResponder()
        }
    }

    /// The field with the cursor may hold letters it has not told of yet.
    func takeWhatIsTyped() {
        guard let focus = entry.focus, let field = slots[focus]?.field, field.isFirstResponder else { return }
        change { $0.edit(focus, to: field.text ?? "") }
    }

    /// The page follows a tap into a field by itself, but not the cursor that is handed on here.
    private func reveal(_ field: UITextField) {
        var above = field.superview
        while let view = above, !(view is UIScrollView) {
            above = view.superview
        }
        guard let page = above as? UIScrollView else { return }
        page.scrollRectToVisible(field.convert(field.bounds, to: page).insetBy(dx: 0, dy: -24), animated: true)
    }

    func pick(_ word: String) {
        change { $0.complete(with: word) }
        moveToFocus()
    }
}

private struct SuggestionBar: View {
    @ObservedObject var keyboard: WordKeyboard

    var body: some View {
        HStack(spacing: 8) {
            ForEach(keyboard.entry.suggestions, id: \.self) { word in
                Button(word) {
                    keyboard.pick(word)
                }
                .buttonStyle(.glass)
                .accessibilityIdentifier(keyboard.suggestionIdentifier)
            }
            Spacer(minLength: 0)
            Text(verbatim: "\(keyboard.entry.enteredCount) / \(VaultSecret.wordCount)")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The fields scroll beneath the bar and would show through it.
        .background(.bar)
    }
}

extension Vault.SecretRejection {
    var message: LocalizedStringKey {
        switch self {
            case .unreadable: "Das ist kein Tresorschlüssel. Prüfe die Wörter und ihre Reihenfolge."
            case .ofAnotherVault: "Dieser Tresorschlüssel gehört zu einem anderen CardSafe."
            case .notStored: "Der Tresorschlüssel konnte nicht gespeichert werden. Versuch es noch einmal."
        }
    }
}

private struct SecretRejectionLabel: View {
    let message: LocalizedStringKey

    var body: some View {
        Label(message, systemImage: "exclamationmark.circle.fill")
            .font(.footnote)
            .foregroundStyle(.red)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct CodeScannerSheet: View {
    let take: (String) -> LocalizedStringKey?
    @Environment(\.dismiss) private var dismiss
    @State private var cameraAllowed: Bool?
    @State private var rejection: LocalizedStringKey?

    var body: some View {
        NavigationStack {
            Group {
                switch cameraAllowed {
                    case true?:
                        CodeScanner(onCode: take)
                            .ignoresSafeArea(edges: .bottom)
                    case false?:
                        ContentUnavailableView(
                            "Kein Zugriff auf die Kamera", systemImage: "camera",
                            description: Text("Erlaube CardSafe in den Einstellungen den Zugriff auf die Kamera, oder tippe die Wörter ein."))
                    case nil:
                        ProgressView()
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let rejection {
                    SecretRejectionLabel(message: rejection)
                        .padding(12)
                        .background(.regularMaterial, in: Capsule())
                        .padding()
                }
            }
            .navigationTitle("QR-Code scannen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen", systemImage: "xmark") {
                        dismiss()
                    }
                }
            }
            .task {
                // The scanner reports itself unavailable until the user has been asked for the camera.
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                cameraAllowed = granted && DataScannerViewController.isAvailable
            }
        }
    }

    private func take(_ scanned: String) {
        rejection = take(scanned)
        if rejection == nil {
            dismiss()
        }
    }
}

/// The camera, looking for QR codes and handing on what each one says.
private struct CodeScanner: UIViewControllerRepresentable {
    /// False where there is no camera to scan with, as in the simulator. Only typing is left then.
    static var isSupported: Bool { DataScannerViewController.isSupported }

    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.onCode = onCode
        if !scanner.isScanning {
            try? scanner.startScanning()
        }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onCode: onCode)
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onCode: (String) -> Void

        init(onCode: @escaping (String) -> Void) {
            self.onCode = onCode
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let barcode) in addedItems {
                if let payload = barcode.payloadStringValue {
                    onCode(payload)
                }
            }
        }
    }
}
