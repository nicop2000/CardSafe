import SwiftUI

/// The two fields, the strength meter and the consent to a weak password.
struct NewPasswordFields: View {
    enum Field {
        case password
        case confirmation
    }

    @Binding var entry: NewPassword
    var focus: FocusState<Field?>.Binding
    let onSubmit: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            SecureField("Passwort eingeben", text: $entry.password)
                .textContentType(.newPassword)
                .submitLabel(.next)
                .focused(focus, equals: .password)
                .onSubmit { focus.wrappedValue = .confirmation }
                .inputField()
                .accessibilityIdentifier("setup.password")
            SecureField("Passwort wiederholen", text: $entry.confirmation)
                .textContentType(.newPassword)
                .submitLabel(.done)
                .focused(focus, equals: .confirmation)
                .onSubmit(onSubmit)
                .inputField()
                .accessibilityIdentifier("setup.confirm")
            PasswordStrengthMeter(strength: entry.strength)
            if entry.needsConsent {
                Button {
                    entry.acceptsWeakness.toggle()
                } label: {
                    Label {
                        Text("Mir ist bewusst, dass dieses Passwort leicht zu erraten ist und meine Karten damit schlechter geschützt sind.")
                            .multilineTextAlignment(.leading)
                    } icon: {
                        Image(systemName: entry.acceptsWeakness ? "checkmark.square.fill" : "square")
                            .imageScale(.large)
                            .foregroundStyle(entry.acceptsWeakness ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    }
                }
                .buttonStyle(.plain)
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("setup.acceptWeak")
                .accessibilityAddTraits(entry.acceptsWeakness ? .isSelected : [])
            }
        }
    }
}

extension View {
    func newPasswordAlert(_ problem: Binding<NewPassword.Problem?>) -> some View {
        alert(problem.wrappedValue?.display ?? "",
              isPresented: Binding(get: { problem.wrappedValue != nil }, set: { _ in problem.wrappedValue = nil })) {
            Button("Erneut versuchen", role: .cancel) { }
        }
    }
}

private struct PasswordStrengthMeter: View {
    let strength: PasswordStrength?

    private var color: Color {
        switch strength {
            case .strong: .green
            case .fair: .orange
            case .weak, .tooShort: .red
            case nil: .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                ForEach(1...3, id: \.self) { level in
                    Capsule()
                        .fill(level <= (strength?.rawValue ?? 0) ? color : Color.secondary.opacity(0.25))
                        .frame(height: 5)
                }
            }
            .accessibilityHidden(true)
            if let strength {
                Text(strength.display)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(color)
                    .accessibilityIdentifier("setup.strength")
                Text(strength.hint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text("Mindestens \(Vault.minimumPasswordLength) Zeichen")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.default, value: strength)
    }
}
