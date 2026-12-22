import SwiftUI

struct CardListItem: View {
    let card: Card

    var body: some View {
        HStack(spacing: 14) {
            card.cardBranding.logo(card.customBranding)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                switch card.paymentInfo.expirationDate.status() {
                    case .valid:
                        EmptyView()
                    case .expiringSoon:
                        Label("Läuft bald ab (\(card.paymentInfo.expirationDate.shortDisplay))", systemImage: "clock")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    case .expired:
                        Label("Abgelaufen (\(card.paymentInfo.expirationDate.shortDisplay))", systemImage: "exclamationmark.circle")
                            .font(.caption)
                            .foregroundStyle(.red)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var title: String {
        if !card.name.isEmpty { return card.name }
        if !card.bank.isEmpty { return card.bank }
        return card.cardType.display
    }

    private var subtitle: String {
        let bank = card.name.isEmpty ? "" : card.bank
        return [bank, card.paymentInfo.shortMaskedNumber].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

#Preview {
    List {
        CardListItem(card: Card.amex)
        CardListItem(card: Card.visa)
        CardListItem(card: Card.mastercard)
        CardListItem(card: Card.discover)
        CardListItem(card: Card.other)
    }
}
