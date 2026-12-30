import CoreGraphics
import CoreImage
import Testing
@testable import CardSafe

@Suite("Recovery sheet")
@MainActor
struct RecoverySheetTests {
    @Test("The code on the sheet stays sharp when it is enlarged and leads back to the secret")
    func codeIsSharp() throws {
        let secret = VaultSecret()
        let sheet = RecoverySheet.pdf(secret: secret, date: .now)
        let provider = try #require(CGDataProvider(data: sheet as CFData))
        let page = try #require(CGPDFDocument(provider)?.page(at: 1))
        let scale: CGFloat = 6
        let size = page.getBoxRect(.mediaBox).size
        let context = try #require(CGContext(
            data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.interpolationQuality = .high
        context.scaleBy(x: scale, y: scale)
        context.drawPDFPage(page)
        let rendered = try #require(context.makeImage())

        let detector = try #require(CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        let code = try #require(detector.features(in: CIImage(cgImage: rendered)).first as? CIQRCodeFeature)
        #expect(code.messageString == secret.phrase)

        // The detector counts rows from the bottom, the bitmap from the top.
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        let bounds = code.bounds.integral
        var blurred = 0
        for row in Int(bounds.minY)..<Int(bounds.maxY) {
            for column in Int(bounds.minX)..<Int(bounds.maxX) {
                let value = pixels[(context.height - 1 - row) * context.bytesPerRow + column]
                blurred += (30...225).contains(value) ? 1 : 0
            }
        }
        let share = Double(blurred) / Double(bounds.width * bounds.height)
        #expect(share < 0.1, "Only the edges of the squares may be neither black nor white")
    }
}
