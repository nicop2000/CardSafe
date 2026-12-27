import CoreImage.CIFilterBuiltins
import SwiftUI

/// The secret as a camera and as a reader take it: a QR code and, below it, the same code as text.
struct SecretCodeView: View {
    let secret: VaultSecret
    @State private var didCopy = false

    var body: some View {
        VStack(spacing: 14) {
            if let image = QRCode.image(for: secret.code) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 220)
                    .padding(10)
                    .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityLabel("QR-Code mit dem Tresorschlüssel")
            }
            Text(verbatim: secret.codeInLines)
                .font(.footnote.monospaced())
                .multilineTextAlignment(.center)
                .fixedSize()
                .privacySensitive()
                .accessibilityIdentifier("secret.code")
            Button(action: copy) {
                Label(didCopy ? "Kopiert" : "Code kopieren", systemImage: didCopy ? "checkmark" : "doc.on.doc")
            }
            .font(.footnote.weight(.medium))
            .tint(.accentInk)
            .accessibilityIdentifier("secret.copy")
        }
        .frame(maxWidth: .infinity)
    }

    private func copy() {
        Clipboard.copy(secret.code)
        didCopy = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            didCopy = false
        }
    }
}

extension VaultSecret: Identifiable {
    /// The code in three lines of five groups, as it fits a phone and a sheet of paper.
    var codeInLines: String {
        let groups = code.split(separator: "-")
        return stride(from: 0, to: groups.count, by: 5)
            .map { groups.dropFirst($0).prefix(5).joined(separator: "-") }
            .joined(separator: "\n")
    }
}

extension Vault {
    /// The secret for showing, once whoever holds the device has proven to be its owner.
    func secretAfterConfirmation() async -> VaultSecret? {
        let reason = String(localized: "Bestätige, um den Tresorschlüssel zu sehen")
        guard await DeviceAuthentication.confirm(reason: reason, orPasswordOf: self) else { return nil }
        return secretToShow
    }
}

enum QRCode {
    /// One pixel per module. Whoever draws it scales it up without smoothing.
    static func image(for text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let rendered = CIContext().createCGImage(output, from: output.extent) else {
            return nil
        }
        return UIImage(cgImage: rendered)
    }
}
