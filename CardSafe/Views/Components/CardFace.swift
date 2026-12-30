import SwiftUI

/// The card drawn the way it looks in a wallet. Shows nothing secret.
struct CardFace: View {
    let card: Card

    var body: some View {
        VStack(alignment: .leading) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.name.isEmpty ? card.cardType.display : card.name)
                        .font(.headline)
                    if !card.bank.isEmpty {
                        Text(card.bank)
                            .font(.subheadline)
                            .opacity(0.85)
                    }
                }
                Spacer()
                Text(brandName)
                    .font(.subheadline.weight(.semibold))
            }
            Spacer(minLength: 24)
            Text(card.paymentInfo.maskedCardNumber)
                .font(.system(.title3, design: .monospaced).weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Spacer(minLength: 16)
            HStack(alignment: .bottom) {
                Text(card.cardHolderName)
                    .font(.footnote.weight(.medium))
                    .textCase(.uppercase)
                    .lineLimit(1)
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text("Gültig bis")
                        .font(.caption2)
                        .opacity(0.85)
                    Text(card.paymentInfo.expirationDate.shortDisplay)
                        .font(.footnote.monospacedDigit().weight(.medium))
                }
            }
        }
        .foregroundStyle(.white)
        .padding(20)
        // The width is limited outside the shape. Inside, only the width would stop and the height go on growing.
        .aspectRatio(1.586, contentMode: .fit)
        .frame(maxWidth: 420)
        .background(
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
        .accessibilityElement(children: .combine)
    }

    private var brandName: String {
        if card.cardBranding == .other, let custom = card.customBranding, !custom.isEmpty {
            return custom
        }
        return card.cardBranding.display
    }

    private var colors: [Color] {
        switch card.cardBranding {
            case .visa: [Color(red: 0.10, green: 0.20, blue: 0.55), Color(red: 0.20, green: 0.40, blue: 0.80)]
            case .mastercard: [Color(red: 0.75, green: 0.25, blue: 0.10), Color(red: 0.90, green: 0.55, blue: 0.10)]
            case .amex: [Color(red: 0.00, green: 0.40, blue: 0.45), Color(red: 0.10, green: 0.60, blue: 0.60)]
            case .discover: [Color(red: 0.35, green: 0.20, blue: 0.10), Color(red: 0.85, green: 0.45, blue: 0.10)]
            case .other: [Color(red: 0.20, green: 0.22, blue: 0.28), Color(red: 0.40, green: 0.43, blue: 0.50)]
        }
    }
}

#Preview {
    VStack(spacing: 20) {
        CardFace(card: .visa)
        CardFace(card: .amex)
    }
    .padding()
}
