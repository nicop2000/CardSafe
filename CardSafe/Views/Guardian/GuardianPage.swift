import SwiftUI

extension Color {
    /// The accent colour, dark enough in light mode to carry or to be text.
    static let accentInk = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(displayP3Red: 1, green: 0.573, blue: 0.918, alpha: 1)
            : UIColor(displayP3Red: 0.77, green: 0.13, blue: 0.6, alpha: 1)
    })
    /// Text on top of `accentInk`.
    static let onAccentInk = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(displayP3Red: 0.24, green: 0.04, blue: 0.2, alpha: 1) : .white
    })
}

struct GuardianBackdrop: View {
    var body: some View {
        LinearGradient(
            stops: [
                .init(color: .accentColor.opacity(0.22), location: 0),
                .init(color: .accentColor.opacity(0.04), location: 0.45),
                .init(color: .clear, location: 0.7)
            ],
            startPoint: .top, endPoint: .bottom
        )
        .background(Color(.systemGroupedBackground))
        .ignoresSafeArea()
    }
}

/// A scrolling page. Pages with input fields align to the top: centred content jumps when the keyboard
/// comes or goes, and a tap meant for a button lands beside it.
struct GuardianPage<Content: View>: View {
    var spacing: CGFloat = 20
    var alignment: Alignment = .center
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: spacing) {
                    content
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: alignment)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }
        .background(GuardianBackdrop())
    }
}

/// Bo with what it has to say.
struct GuardianSpeech: View {
    let mood: GuardianMood
    var size: CGFloat = 120
    let line: LocalizedStringKey
    /// For VoiceOver, where the line alone would make no sense without seeing Bo.
    var spokenLine: LocalizedStringKey?

    var body: some View {
        VStack(spacing: 6) {
            GuardianView(mood: mood, size: size)
            Text(line)
                .font(.callout.weight(.medium))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color(.secondarySystemGroupedBackground), in: SpeechBubble())
                .accessibilityLabel(Text(spokenLine ?? line))
                .accessibilityIdentifier("guardian.line")
        }
        .animation(.smooth(duration: 0.25), value: mood)
    }
}

private struct SpeechBubble: Shape {
    func path(in rect: CGRect) -> Path {
        var tail = Path()
        tail.move(to: CGPoint(x: rect.midX - 9, y: rect.minY + 1))
        tail.addLine(to: CGPoint(x: rect.midX, y: rect.minY - 8))
        tail.addLine(to: CGPoint(x: rect.midX + 9, y: rect.minY + 1))
        tail.closeSubpath()
        return RoundedRectangle(cornerRadius: 18, style: .continuous).path(in: rect).union(tail)
    }
}

struct PageTitle: View {
    let title: LocalizedStringKey
    var message: LocalizedStringKey?

    var body: some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)
            if let message {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// One of a few equally weighted ways to go on.
struct ChoiceLabel: View {
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    let systemImage: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Color.primary)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color(.tertiaryLabel))
        }
        .panel()
        .contentShape(Rectangle())
    }
}

/// One point of an explanation, with a symbol in front of it.
struct ExplainedPoint: View {
    let systemImage: String
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: systemImage)
                .foregroundStyle(.tint)
                .frame(width: 26)
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The one main action of a page. Shows progress in place, because deriving a key takes a moment.
struct MainActionButton: View {
    let title: LocalizedStringKey
    var systemImage: String?
    var role: ButtonRole?
    var isBusy = false
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(role: role, action: action) {
            ZStack {
                HStack(spacing: 8) {
                    if let systemImage {
                        Image(systemName: systemImage)
                    }
                    Text(title)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .opacity(isBusy ? 0 : 1)
                if isBusy {
                    ProgressView()
                }
            }
            .fontWeight(.semibold)
            .foregroundStyle(isEnabled ? AnyShapeStyle(role == .destructive ? .white : Color.onAccentInk) : AnyShapeStyle(.tertiary))
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .tint(!isEnabled ? .accentColor : role == .destructive ? .red : .accentInk)
        .allowsHitTesting(!isBusy)
    }
}

extension View {
    func panel() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    func inputField() -> some View {
        padding(14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color(.separator).opacity(0.6)))
    }
}
