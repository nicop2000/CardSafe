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
    @State private var entry = PhraseEntry()
    @State private var rejection: LocalizedStringKey?
    @State private var showScanner = false
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(spacing: 12) {
            if CodeScanner.isSupported {
                MainActionButton(title: "QR-Code scannen", systemImage: "qrcode.viewfinder") {
                    showScanner = true
                }
                .accessibilityIdentifier(identifier + ".scan")
            }
            TextField("Die 24 Wörter eintippen", text: $entry.text, axis: .vertical)
                .lineLimit(4...)
                .font(.callout.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .privacySensitive()
                .inputField()
                .focused($isTyping)
                .accessibilityIdentifier(identifier + ".words")
                .toolbar {
                    // Above the keyboard, because anything below the field is behind it while typing.
                    ToolbarItemGroup(placement: .keyboard) {
                        ForEach(entry.suggestions, id: \.self) { word in
                            Button(word) {
                                entry.complete(with: word)
                            }
                            .accessibilityIdentifier(identifier + ".suggestion")
                        }
                        Spacer()
                        Text(verbatim: "\(entry.enteredCount) / \(VaultSecret.wordCount)")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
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
            .disabled(entry.enteredCount < VaultSecret.wordCount)
            .accessibilityIdentifier(identifier + ".submit")
        }
        .sheet(isPresented: $showScanner) {
            CodeScannerSheet(take: take)
        }
    }

    private func submit() {
        // The field keeps the keyboard after a rejection, so the word that is wrong can be corrected right away.
        rejection = take(entry.phrase)
        if rejection == nil {
            entry = PhraseEntry()
        }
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
