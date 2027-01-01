import Testing
@testable import CardSafe

@Suite("CardDraft")
struct CardDraftTests {

    @Test("An untouched draft turns back into the same card")
    func roundTrip() {
        for card in [Card.amex, .visa, .mastercard, .discover] {
            #expect(CardDraft(card: card).makeCard() == card)
        }
    }

    @Test("A new card can be saved once it has a name or a number")
    func canSave() {
        var draft = CardDraft.newCard()
        #expect(!draft.canSave)

        draft.name = "  "
        #expect(!draft.canSave)

        draft.name = "Reise"
        #expect(draft.canSave)

        draft.name = ""
        draft.cardNumber = "4242"
        #expect(draft.canSave)
    }

    @Test("The checksum hint only shows for complete numbers that fail it")
    func checksumHint() {
        var draft = CardDraft.newCard()
        draft.cardNumber = "4242 4242"
        #expect(!draft.cardNumberLooksWrong)

        draft.cardNumber = "4242 4242 4242 4242"
        #expect(!draft.cardNumberLooksWrong)

        draft.cardNumber = "4242 4242 4242 4243"
        #expect(draft.cardNumberLooksWrong)
    }

    @Test("A custom brand name is only kept for other providers")
    func customBranding() {
        var draft = CardDraft(card: Card.visa)
        draft.customBranding = "Girocard"
        #expect(draft.makeCard().customBranding == nil)
        #expect(draft.makeCard().brandName == "Visa")

        draft.cardBranding = .other
        #expect(draft.makeCard().customBranding == "Girocard")
        #expect(draft.makeCard().brandName == "Girocard")

        draft.customBranding = ""
        #expect(draft.makeCard().brandName == CardBranding.other.display)
    }

    @Test("Card numbers are grouped like on the card", arguments: [
        ("4242424242424242", "4242 4242 4242 4242"),
        ("371449635398431", "3714 496353 98431"),
        ("42 42-42x", "4242 42"),
        ("6304000000000000000999", "6304 0000 0000 0000 000"),
    ])
    func formatting(input: String, expected: String) {
        #expect(PaymentInfo.formattedCardNumber(input) == expected)
    }

    @Test("Masking keeps the last four digits")
    func masking() {
        #expect(Card.visa.paymentInfo.maskedCardNumber == "•••• •••• •••• 0035")
        #expect(Card.visa.paymentInfo.shortMaskedNumber == "•••• 0035")
        #expect(PaymentInfo().shortMaskedNumber == "")
    }
}
