import AVFoundation
import SwiftUI
import VisionKit

/// Stands on the lock screen in place of the password field while this device lacks the vault's secret:
/// it is scanned from another device or the recovery sheet, or its words are typed in.
struct SecretEntryView: View {
    @EnvironmentObject private var vault: Vault
    @State private var entry = PhraseEntry()
    @State private var rejection: Vault.SecretRejection?
    @State private var showScanner = false
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(spacing: 12) {
            if CodeScanner.isSupported {
                MainActionButton(title: "QR-Code scannen", systemImage: "qrcode.viewfinder") {
                    showScanner = true
                }
                .accessibilityIdentifier("lock.secret.scan")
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
                .accessibilityIdentifier("lock.secret.words")
                .toolbar {
                    // Above the keyboard, because anything below the field is behind it while typing.
                    ToolbarItemGroup(placement: .keyboard) {
                        ForEach(entry.suggestions, id: \.self) { word in
                            Button(word) {
                                entry.complete(with: word)
                            }
                            .accessibilityIdentifier("lock.secret.suggestion")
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
                .accessibilityIdentifier("lock.secret.count")
            if let rejection {
                SecretRejectionLabel(rejection: rejection)
                    .accessibilityIdentifier("lock.secret.error")
            }
            Button(action: submit) {
                Text("Wörter prüfen")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .disabled(entry.enteredCount < VaultSecret.wordCount)
            .accessibilityIdentifier("lock.secret.submit")
        }
        .sheet(isPresented: $showScanner) {
            CodeScannerSheet()
        }
    }

    private func submit() {
        // The field keeps the keyboard after a rejection, so the word that is wrong can be corrected right away.
        rejection = vault.enterSecret(phrase: entry.phrase)
        if rejection == nil {
            entry = PhraseEntry()
        }
    }
}

private struct SecretRejectionLabel: View {
    let rejection: Vault.SecretRejection

    var body: some View {
        Label(message, systemImage: "exclamationmark.circle.fill")
            .font(.footnote)
            .foregroundStyle(.red)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var message: LocalizedStringKey {
        switch rejection {
            case .unreadable: "Das ist kein Tresorschlüssel. Prüfe die Wörter und ihre Reihenfolge."
            case .ofAnotherVault: "Dieser Tresorschlüssel gehört zu einem anderen CardSafe."
            case .notStored: "Der Tresorschlüssel konnte nicht gespeichert werden. Versuch es noch einmal."
        }
    }
}

private struct CodeScannerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var vault: Vault
    @State private var cameraAllowed: Bool?
    @State private var rejection: Vault.SecretRejection?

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
                    SecretRejectionLabel(rejection: rejection)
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
        rejection = vault.enterSecret(phrase: scanned)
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
