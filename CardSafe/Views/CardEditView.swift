import SwiftUI

struct CardEditView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: CardDraft
    @State private var brandingFollowsNumber: Bool
    @State private var showSaveError = false
    private let original: CardDraft
    private let onSave: (Card) -> Bool

    /// - Parameter onSave: Stores the card and returns whether that worked.
    init(draft: CardDraft, onSave: @escaping (Card) -> Bool) {
        _draft = State(initialValue: draft)
        _brandingFollowsNumber = State(initialValue: draft.isNew)
        original = draft
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Karte") {
                    FieldRow(label: "Name der Karte", text: $draft.name)
                        .capitalizesWords()
                        .accessibilityIdentifier("card.name")
                    FieldRow(label: "Bank", text: $draft.bank)
                        .textContentType(.organizationName)
                        .capitalizesWords()
                    FieldRow(label: "Karteninhaber:in", text: $draft.cardHolderName)
                        .textContentType(.name)
                        .capitalizesWords()
                        .accessibilityIdentifier("card.holder")
                    Picker("Kartentyp", selection: $draft.cardType) {
                        ForEach(CardType.allCases, id: \.self) { type in
                            Text(type.display).tag(type)
                        }
                    }
                }
                Section {
                    FieldRow(label: "Kartennummer", text: $draft.cardNumber, digits: .cardNumber)
                        .font(.body.monospaced())
                        .accessibilityIdentifier("card.number")
                        .onChange(of: draft.cardNumber) {
                            if brandingFollowsNumber {
                                draft.cardBranding = CardBranding.from(number: draft.cardNumber)
                            }
                        }
                    Picker("Zahlungsanbieter", selection: manualBranding) {
                        ForEach(CardBranding.allCases, id: \.self) { branding in
                            Text(branding.display).tag(branding)
                        }
                    }
                    if draft.cardBranding == .other {
                        FieldRow(label: "Name des Zahlungsanbieters", text: $draft.customBranding)
                    }
                    expirationRow
                    FieldRow(label: "CVV", text: $draft.cvv, isSecret: true, digits: .cvv)
                        .accessibilityIdentifier("card.cvv")
                    FieldRow(label: "PIN", text: $draft.pin, isSecret: true)
                        .digitKeyboard()
                } header: {
                    Text("Zahlungsdaten")
                } footer: {
                    if draft.cardNumberLooksWrong {
                        Label("Die Kartennummer besteht die Prüfziffer nicht. Bitte prüfe sie noch einmal.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
                Section("Konditionen") {
                    FieldRow(label: "Gebühr für Bargeldabhebung in eigener Währung", text: $draft.cashWithdrawalChargeOwnCurrency, prompt: "z. B. 1,75 %")
                    FieldRow(label: "Gebühr für Bargeldabhebung in Fremdwährung", text: $draft.cashWithdrawalChargeForeignCurrency, prompt: "z. B. 1,75 %")
                    FieldRow(label: "Gebühr für Zahlungen in Fremdwährung", text: $draft.paymentForeignCurrencyCharge, prompt: "z. B. 1,75 %")
                    FieldRow(label: "Jahresgebühr", text: $draft.annualFee, prompt: "z. B. 0 €")
                    FieldRow(label: "Rückzahlungsinformationen", text: $draft.payoffInfo)
                }
                Section("Notizen") {
                    TextEditor(text: $draft.notes)
                        .frame(minHeight: 100)
                }
            }
            .navigationTitle(draft.isNew ? "Neue Karte" : "Karte bearbeiten")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") {
                        dismiss()
                    }
                    .accessibilityIdentifier("card.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") {
                        if onSave(draft.makeCard()) {
                            dismiss()
                        } else {
                            showSaveError = true
                        }
                    }
                    .disabled(!draft.canSave)
                    .accessibilityIdentifier("card.save")
                }
            }
            .alert("Die Karte konnte nicht gespeichert werden", isPresented: $showSaveError) {
                Button("OK", role: .cancel) { }
            }
        }
        .formStyle(.grouped)
        .sheetSize()
        .interactiveDismissDisabled(draft != original)
    }

    /// Picking a provider by hand stops the number from overriding it.
    private var manualBranding: Binding<CardBranding> {
        Binding {
            draft.cardBranding
        } set: { newValue in
            draft.cardBranding = newValue
            brandingFollowsNumber = false
        }
    }

    private var expirationRow: some View {
        HStack {
            Text("Gültig bis")
            Spacer()
            Picker("Monat", selection: $draft.expirationMonth) {
                ForEach(1...12, id: \.self) { month in
                    Text(String(format: "%02d", month)).tag(month)
                }
            }
            .labelsHidden()
            Text("/")
                .foregroundStyle(.secondary)
            Picker("Jahr", selection: $draft.expirationYear) {
                ForEach(years, id: \.self) { year in
                    Text(String(year)).tag(year)
                }
            }
            .labelsHidden()
        }
    }

    private var years: [Int] {
        let currentYear = Calendar.current.component(.year, from: .now)
        let range = (currentYear - 10)...(currentYear + 20)
        return range.contains(original.expirationYear) ? Array(range) : ([original.expirationYear] + range).sorted()
    }
}

/// A text field whose label stays visible above the value.
private struct FieldRow: View {
    let label: LocalizedStringKey
    @Binding var text: String
    var prompt: LocalizedStringKey = ""
    var isSecret = false
    var digits: DigitFormat?
    @State private var isRevealed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                if let digits {
                    DigitField(text: $text, format: digits, isSecure: isSecret && !isRevealed)
                } else if isSecret && !isRevealed {
                    SecureField("", text: $text)
                } else {
                    TextField("", text: $text, prompt: Text(prompt))
                }
                if isSecret {
                    Button {
                        isRevealed.toggle()
                    } label: {
                        Image(systemName: isRevealed ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(isRevealed ? "Verbergen" : "Anzeigen")
                }
            }
            // A form on the Mac would put the value to the right, away from its label.
            .labelsHidden()
            .textFieldStyle(.plain)
            .multilineTextAlignment(.leading)
        }
    }
}

#Preview {
    CardEditView(draft: CardDraft(card: .amex)) { _ in true }
}
