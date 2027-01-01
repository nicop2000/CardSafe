import SwiftUI

struct CardListItem: View {
    let card: Card

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(card.cardBranding.gradient)
                .frame(width: 48, height: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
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
        return [card.brandName, card.paymentInfo.shortMaskedNumber, bank].filter { !$0.isEmpty }.joined(separator: " · ")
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
