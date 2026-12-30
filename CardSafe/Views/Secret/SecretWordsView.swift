import CoreImage.CIFilterBuiltins
import SwiftUI

/// The secret as a camera and as a reader take it: a QR code and, below it, the same 24 words numbered.
struct SecretWordsView: View {
    let secret: VaultSecret
    @State private var didCopy = false

    var body: some View {
        VStack(spacing: 14) {
            if let image = QRCode.image(for: secret.phrase) {
                Image(decorative: image, scale: 1)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 220)
                    .padding(10)
                    .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityElement()
                    .accessibilityAddTraits(.isImage)
                    .accessibilityLabel("QR-Code mit dem Tresorschlüssel")
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                ForEach(secret.numberedRows, id: \.self) { row in
                    GridRow {
                        ForEach(row, id: \.self) { word in
                            Text(verbatim: word)
                        }
                    }
                }
            }
            .font(.footnote.monospaced())
            .privacySensitive()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: secret.numberedRows.joined().joined(separator: " ")))
            .accessibilityIdentifier("secret.words")
            Button(action: copy) {
                Label(didCopy ? "Kopiert" : "Wörter kopieren", systemImage: didCopy ? "checkmark" : "doc.on.doc")
            }
            .font(.footnote.weight(.medium))
            .tint(.accentInk)
            .accessibilityIdentifier("secret.copy")
        }
        .frame(maxWidth: .infinity)
    }

    private func copy() {
        Clipboard.copy(secret.phrase)
        didCopy = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            didCopy = false
        }
    }
}

extension VaultSecret: Identifiable {
    /// The words with their numbers, three to a row, as the screen and the printed sheet show them.
    var numberedRows: [[String]] {
        let numbered = words.enumerated().map { "\($0 + 1). \($1)" }
        return stride(from: 0, to: numbered.count, by: 3).map { Array(numbered[$0..<min($0 + 3, numbered.count)]) }
    }
}

extension Vault {
    /// The secret for showing, once whoever holds the device has proven to be its owner.
    func secretAfterConfirmation() async -> VaultSecret? {
        let reason = String(localized: "Bestätige, um den Tresorschlüssel zu sehen")
        guard await DeviceAuthentication.confirm(reason: reason, for: self) else { return nil }
        return secretToShow
    }
}

enum QRCode {
    /// One pixel per module. Whoever draws it scales it up without smoothing.
    static func image(for text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }

    /// The dark squares as shapes, with the first row at the top of a frame whose origin is at the top left.
    /// A PDF viewer smooths a small image when it enlarges it, however it was drawn.
    static func squares(of image: CGImage, in frame: CGRect) -> CGPath {
        let path = CGMutablePath()
        let width = image.width, height = image.height
        guard let bitmap = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return path }
        bitmap.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let pixels = bitmap.data?.assumingMemoryBound(to: UInt8.self) else { return path }
        let side = CGSize(width: frame.width / CGFloat(width), height: frame.height / CGFloat(height))
        for row in 0..<height {
            for column in 0..<width where pixels[row * width + column] < 128 {
                path.addRect(CGRect(
                    x: frame.minX + CGFloat(column) * side.width, y: frame.minY + CGFloat(row) * side.height,
                    width: side.width, height: side.height))
            }
        }
        return path
    }
}
