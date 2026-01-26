import SwiftUI

struct CardEditView: View {
    @State var cardHolderName: String = ""
    @State var name: String = ""
    @State var bank: String = ""
    @State var pin: String = ""
    @State var freetext: String = ""
    @State var cardType: CardType = .credit
    @State var cardBranding: CardBranding = .visa
    @State var cardNumber: String
    @State var expirationDate: String
    @State var cvv: String
    @State var cashWithdrawalChargeOwnCurrency: String
    @State var cashWithdrawalChargeForeignCurrency: String
    @State var paymentForeignCurrencyCharge: String
    @State var annualFee: String
    @State var payoffInfo: String
    @State var cardBrandingOther: String = ""
    @State private var currentCard: Card
    let keychainAccessor = KeychainAccessor()
    @State private var isEditing = false
    @EnvironmentObject private var settingsAccessor: SettingsAccessor

    @Binding var cardBinding: Card
    @State private var isNew = false


    init(card: Binding<Card>, isNew: Bool = false) {
        self._cardBinding = card
        self._isNew = State(initialValue: isNew)
        _cardHolderName = State(initialValue: card.wrappedValue.cardHolderName)
        _name = State(initialValue: card.wrappedValue.name)
        _bank = State(initialValue: card.wrappedValue.bank)
        _pin = State(initialValue: card.wrappedValue.additionals.pin)
        _freetext = State(initialValue: card.wrappedValue.additionals.freeText)
        _cardType = State(initialValue: card.wrappedValue.cardType)
        _cardBranding = State(initialValue: card.wrappedValue.cardBranding)
        if card.wrappedValue.cardBranding == .other {
            _cardBrandingOther = State(initialValue: card.wrappedValue.customBranding ?? "")
        }
        self.currentCard = card.wrappedValue

        self._isEditing = State(initialValue: isNew)
        self._cardNumber = State(initialValue: card.wrappedValue.paymentInfo.cardNumber)
        self._expirationDate = State(initialValue: card.wrappedValue.paymentInfo.expirationDate.asString())
        self._cvv = State(initialValue: card.wrappedValue.paymentInfo.cvv)

        self._cashWithdrawalChargeOwnCurrency = State(initialValue: card.wrappedValue.conditions.cashWithdrawalChargeOwnCurrency)
        self._cashWithdrawalChargeForeignCurrency = State(initialValue: card.wrappedValue.conditions.cashWithdrawalChargeForeignCurrency)
        self._paymentForeignCurrencyCharge = State(initialValue: card.wrappedValue.conditions.paymentForeignCurrencyCharge)
        self._annualFee = State(initialValue: card.wrappedValue.conditions.annualFee)
        self._payoffInfo = State(initialValue: card.wrappedValue.conditions.payoffInfo)
    }

    var body: some View {
        List {
            Section {
                LabeledTextField(
                    label: "Karteninhaber:in",
                    text: $cardHolderName,
                    isDisabled: !isEditing)
                .textContentType(.name)
                .autocapitalization(.words)
                LabeledTextField(
                    label: "Name der Karte",
                    text: $name,
                    isDisabled: !isEditing)
                .textContentType(.name)
                .autocapitalization(.words)
                LabeledTextField(
                    label: "Bank",
                    text: $bank,
                    isDisabled: !isEditing)
                .textContentType(.organizationName)
                .autocapitalization(.words)
                Picker("Kartentyp", selection: $cardType) {
                    Text(CardType.credit.display).tag(CardType.credit)
                    Text(CardType.debit.display).tag(CardType.debit)
                    Text(CardType.prepaid.display).tag(CardType.prepaid)
                    Text(CardType.gift.display).tag(CardType.gift)
                    Text(CardType.other.display).tag(CardType.other)
                }
                .pickerStyle(.automatic)
                .disabled(!isEditing)
                HStack {
                    Picker("Zahlungsanbieter", selection: $cardBranding) {
                        Text(CardBranding.visa.display).tag(CardBranding.visa)
                        Text(CardBranding.mastercard.display).tag(CardBranding.mastercard)
                        Text(CardBranding.amex.display).tag(CardBranding.amex)
                        Text(CardBranding.discover.display).tag(CardBranding.discover)
                        Text(CardBranding.other.display).tag(CardBranding.other)
                    }
                    .pickerStyle(.automatic)
                    if cardBranding == .other {
                        TextField("Name des Zahlungsanbieters", text: $cardBrandingOther)
                    }
                }
                .disabled(!isEditing)
                .onChange(of: cardBranding) { _, newValue in
                    if newValue != .other {
                        cardBrandingOther = ""
                    }
                }
            } footer: {
                if settingsAccessor.globalSyncIndicator == false {
                    Text("Die Synchronisierung auf andere iCloud-Geräte ist global in den App-Einstellungen ausgeschaltet")
                }
            }
            PaymentInfoView(
                cardNumber: $cardNumber, expirationDate: $expirationDate, cvv: $cvv,
                isDisabled: !isEditing) { cardNumber in
                    // Update card branding based on card number
                    cardBranding = CardBranding.from(number: cardNumber)
                }
            LabeledTextField(
                label: "PIN",
                text: $pin,
                isSecure: true,
                withToggle: true,
                isDisabled: !isEditing)
            .keyboardType(.numberPad)
            ConditionsView(
                cashWithdrawalChargeOwnCurrency: $cashWithdrawalChargeOwnCurrency,
                cashWithdrawalChargeForeignCurrency: $cashWithdrawalChargeForeignCurrency,
                paymentForeignCurrencyCharge: $paymentForeignCurrencyCharge,
                annualFee: $annualFee,
                payoffInfo: $payoffInfo)
            .disabled(!isEditing)
            Section {
                if !isEditing {
                    Text(freetext)
                } else {
                    TextEditor(text: $freetext)
                        .textContentType(.none)
                }
            } header: {
                Text("Zusatzinformationen")
            }
        }
        .toolbar {
            if isEditing {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        reset()
                    } label: {
                        Image(systemName: "xmark")
                            .foregroundColor(.red)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        save()
                        isNew = false
                    } label: {
                        Image(systemName: "checkmark")
                            .foregroundColor(.green)
                    }
                }
            } else {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        isEditing = true
                    } label: {
                        Image(systemName: "pencil")
                            .foregroundColor(.blue)
                    }
                }
            }
        }
        .navigationBarBackButtonHidden(isEditing)
        .navigationTitle(getTitle())
    }

    func getTitle() -> String {
        //TODO: Localize
        if isNew {
            return "Add Card"
        } else {
            if isEditing {
                return "Edit Card"
            }
            return "Card Details"
        }
    }
    func reset() {
        isEditing = false
        cardHolderName = currentCard.cardHolderName
        name = currentCard.name
        bank = currentCard.bank
        pin = currentCard.additionals.pin
        freetext = currentCard.additionals.freeText
        cardType = currentCard.cardType
        cardBranding = currentCard.cardBranding
        if currentCard.cardBranding == .other {
            cardBrandingOther = currentCard.customBranding ?? ""
        } else {
            cardBrandingOther = ""
        }
    }

    func save() {
        isEditing = false
        let expComponents = expirationDate.split(separator: "/")
        let month = Int(expComponents[0]) ?? 01
        let year = Int(expComponents[1]) ?? 1970
        let updatedCard = Card(
            id: currentCard.id,
            name: name,
            cardHolderName: cardHolderName,
            bank: bank,
            paymentInfo: .init(
                cardNumber: cardNumber,
                expirationDate: .init(month: month, year: year),
                cvv: cvv
            ),
            cardType: cardType,
            cardBranding: cardBranding,
            customBranding: cardBranding == .other ? cardBrandingOther : nil,
            conditions: .init(
                cashWithdrawalChargeOwnCurrency: cashWithdrawalChargeOwnCurrency,
                cashWithdrawalChargeForeignCurrency: cashWithdrawalChargeForeignCurrency,
                paymentForeignCurrencyCharge: paymentForeignCurrencyCharge,
                annualFee: annualFee,
                payoffInfo: payoffInfo
            ),
            additionals: .init(
                pin: pin,
                freeText: freetext
            )
        )
        keychainAccessor.save(card: updatedCard, sync: settingsAccessor.globalSyncIndicator)
        self.currentCard = updatedCard
        self.cardBinding = updatedCard
    }
}

#Preview {
    NavigationStack {
        CardEditView(card: .constant(Card.amex))
    }
}
