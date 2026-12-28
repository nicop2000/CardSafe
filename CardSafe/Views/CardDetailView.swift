import SwiftUI

struct CardDetailView: View {
    let card: Card
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        List {
            Section {
                CardFace(card: card)
                    .frame(maxWidth: .infinity)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            Section("Zahlungsdaten") {
                if !card.paymentInfo.cardNumber.isEmpty {
                    SecretRow(
                        label: "Kartennummer",
                        value: card.paymentInfo.cardNumber,
                        hidden: card.paymentInfo.maskedCardNumber,
                        needsAuthentication: false
                    )
                    .accessibilityIdentifier("detail.number")
                }
                ValueRow(label: "Gültig bis", value: card.paymentInfo.expirationDate.shortDisplay)
                if !card.paymentInfo.cvv.isEmpty {
                    SecretRow(label: "CVV", value: card.paymentInfo.cvv, hidden: "•••", needsAuthentication: true)
                        .accessibilityIdentifier("detail.cvv")
                }
                if !card.additionals.pin.isEmpty {
                    SecretRow(label: "PIN", value: card.additionals.pin, hidden: "••••", needsAuthentication: true)
                        .accessibilityIdentifier("detail.pin")
                }
            }
            Section("Karte") {
                ValueRow(label: "Karteninhaber:in", value: card.cardHolderName)
                ValueRow(label: "Bank", value: card.bank)
                ValueRow(label: "Kartentyp", value: card.cardType.display)
            }
            if hasConditions {
                Section("Konditionen") {
                    ValueRow(label: "Gebühr für Bargeldabhebung in eigener Währung", value: card.conditions.cashWithdrawalChargeOwnCurrency)
                    ValueRow(label: "Gebühr für Bargeldabhebung in Fremdwährung", value: card.conditions.cashWithdrawalChargeForeignCurrency)
                    ValueRow(label: "Gebühr für Zahlungen in Fremdwährung", value: card.conditions.paymentForeignCurrencyCharge)
                    ValueRow(label: "Jahresgebühr", value: card.conditions.annualFee)
                    ValueRow(label: "Rückzahlungsinformationen", value: card.conditions.payoffInfo)
                }
            }
            if !card.additionals.freeText.isEmpty {
                Section("Notizen") {
                    Text(card.additionals.freeText)
                        .textSelection(.enabled)
                }
            }
            WatchShareSection(
                entryID: card.id,
                footer: "Die Watch kann diese Karte lesen, solange dein iPhone in Reichweite ist: Nummer, Ablaufdatum, CVV und PIN. Dort genügt dafür ein Antippen.")
            Section {
                Button("Karte löschen", role: .destructive, action: onDelete)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("detail.delete")
            }
        }
        .navigationTitle(card.name.isEmpty ? card.cardType.display : card.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Bearbeiten", action: onEdit)
                    .accessibilityIdentifier("card.edit")
            }
        }
    }

    private var hasConditions: Bool {
        let conditions = card.conditions
        return [
            conditions.cashWithdrawalChargeOwnCurrency,
            conditions.cashWithdrawalChargeForeignCurrency,
            conditions.paymentForeignCurrencyCharge,
            conditions.annualFee,
            conditions.payoffInfo,
        ].contains { !$0.isEmpty }
    }
}

/// Label above value. Hidden when there is no value, so empty fields do not clutter the card.
private struct ValueRow: View {
    let label: LocalizedStringKey
    let value: String

    var body: some View {
        if !value.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
            }
            .accessibilityElement(children: .combine)
            .contextMenu {
                Button {
                    Clipboard.copy(value)
                } label: {
                    Label("Kopieren", systemImage: "doc.on.doc")
                }
            }
        }
    }
}

#Preview {
    NavigationStack {
        CardDetailView(card: .mastercard, onEdit: {}, onDelete: {})
    }
}
