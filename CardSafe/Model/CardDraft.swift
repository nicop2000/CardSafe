import Foundation

/// The editable form of a card. A `Card` only comes out of it through `makeCard()`.
struct CardDraft: Identifiable, Equatable {
    let id: String
    let isNew: Bool
    var name: String
    var cardHolderName: String
    var bank: String
    var cardType: CardType
    var cardBranding: CardBranding
    var customBranding: String
    var cardNumber: String
    var expirationMonth: Int
    var expirationYear: Int
    var cvv: String
    var pin: String
    var cashWithdrawalChargeOwnCurrency: String
    var cashWithdrawalChargeForeignCurrency: String
    var paymentForeignCurrencyCharge: String
    var annualFee: String
    var payoffInfo: String
    var notes: String

    init(card: Card, isNew: Bool = false) {
        id = card.id
        self.isNew = isNew
        name = card.name
        cardHolderName = card.cardHolderName
        bank = card.bank
        cardType = card.cardType
        cardBranding = card.cardBranding
        customBranding = card.customBranding ?? ""
        cardNumber = card.paymentInfo.cardNumber
        expirationMonth = card.paymentInfo.expirationDate.month
        expirationYear = card.paymentInfo.expirationDate.year
        cvv = card.paymentInfo.cvv
        pin = card.additionals.pin
        cashWithdrawalChargeOwnCurrency = card.conditions.cashWithdrawalChargeOwnCurrency
        cashWithdrawalChargeForeignCurrency = card.conditions.cashWithdrawalChargeForeignCurrency
        paymentForeignCurrencyCharge = card.conditions.paymentForeignCurrencyCharge
        annualFee = card.conditions.annualFee
        payoffInfo = card.conditions.payoffInfo
        notes = card.additionals.freeText
    }

    static func newCard() -> CardDraft {
        var draft = CardDraft(card: Card(synchronize: false), isNew: true)
        draft.cardType = .credit
        draft.cardBranding = .visa
        // Cards are usually issued for a few years; the current month would flag every new card as expiring.
        draft.expirationYear += 3
        return draft
    }

    private var digits: String {
        cardNumber.filter(\.isWholeNumber)
    }

    /// A card needs something to recognise it by in the list.
    var canSave: Bool {
        !digits.isEmpty || !name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Gift cards and the like often fail the checksum, so this is a hint and never blocks saving.
    var cardNumberLooksWrong: Bool {
        digits.count >= 12 && !PaymentInfo(cardNumber: cardNumber, expirationDate: expiration, cvv: cvv).isValidCardNumber()
    }

    private var expiration: Expiration {
        Expiration(month: expirationMonth, year: expirationYear)
    }

    func makeCard() -> Card {
        Card(
            id: id,
            name: name.trimmingCharacters(in: .whitespaces),
            cardHolderName: cardHolderName.trimmingCharacters(in: .whitespaces),
            bank: bank.trimmingCharacters(in: .whitespaces),
            paymentInfo: PaymentInfo(cardNumber: cardNumber, expirationDate: expiration, cvv: cvv),
            cardType: cardType,
            cardBranding: cardBranding,
            customBranding: cardBranding == .other ? customBranding : nil,
            conditions: Conditions(
                cashWithdrawalChargeOwnCurrency: cashWithdrawalChargeOwnCurrency,
                cashWithdrawalChargeForeignCurrency: cashWithdrawalChargeForeignCurrency,
                paymentForeignCurrencyCharge: paymentForeignCurrencyCharge,
                annualFee: annualFee,
                payoffInfo: payoffInfo
            ),
            additionals: Additionals(pin: pin, freeText: notes)
        )
    }
}
