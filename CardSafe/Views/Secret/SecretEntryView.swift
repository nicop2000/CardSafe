import AVFoundation
import SwiftUI
import VisionKit

/// Stands on the lock screen in place of the password field while this device lacks the vault's secret:
/// the code is scanned from another device or the recovery sheet, or typed in.
struct SecretEntryView: View {
    @EnvironmentObject private var vault: Vault
    @State private var code = ""
    @State private var rejection: Vault.SecretRejection?
    @State private var showScanner = false

    var body: some View {
        VStack(spacing: 12) {
            if CodeScanner.isSupported {
                MainActionButton(title: "QR-Code scannen", systemImage: "qrcode.viewfinder") {
                    showScanner = true
                }
                .accessibilityIdentifier("lock.secret.scan")
            }
            TextField("Code eintippen", text: $code, axis: .vertical)
                .lineLimit(3...)
                .font(.callout.monospaced())
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .privacySensitive()
                .inputField()
                .accessibilityIdentifier("lock.secret.code")
            if let rejection {
                SecretRejectionLabel(rejection: rejection)
                    .accessibilityIdentifier("lock.secret.error")
            }
            Button(action: submit) {
                Text("Code prüfen")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .disabled(code.isEmpty)
            .accessibilityIdentifier("lock.secret.submit")
        }
        .sheet(isPresented: $showScanner) {
            CodeScannerSheet()
        }
    }

    private func submit() {
        rejection = vault.enterSecret(code: code)
        if rejection == nil {
            code = ""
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
    }

    private var message: LocalizedStringKey {
        switch rejection {
            case .unreadable: "Das ist kein Tresorschlüssel. Prüfe den Code auf Tippfehler."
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
                            description: Text("Erlaube CardSafe in den Einstellungen den Zugriff auf die Kamera, oder tippe den Code ein."))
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
        rejection = vault.enterSecret(code: scanned)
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
