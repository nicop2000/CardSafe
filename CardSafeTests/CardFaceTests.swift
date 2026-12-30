import SwiftUI
import Testing
@testable import CardSafe

@Suite("Card face")
@MainActor
struct CardFaceTests {
    @Test("The card keeps the shape of a bank card however much room there is", arguments: [280, 420, 700, 1400])
    func shape(width: Double) throws {
        let renderer = ImageRenderer(content: CardFace(card: .visa))
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        let image = try #require(renderer.cgImage)
        #expect(abs(Double(image.width) / Double(image.height) - 1.586) < 0.02)
        #expect(Double(image.width) <= 420)
    }
}
