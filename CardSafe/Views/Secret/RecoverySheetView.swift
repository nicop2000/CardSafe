import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// The recovery sheet: the secret in a form that outlasts every device, to print or to keep as a PDF.
/// Until the user has named some of its words, it leads on to the check that asks for them.
/// The secret is read from the open vault and given up when the vault locks. The page and the check stay,
/// so the user can leave the app to look at the sheet and come back to the words already typed.
/// Showing the secret again then takes the same confirmation as showing it the first time.
/// A check that was passed ends on a page that says so, and that page is the way out.
struct RecoverySheetView: View {
    /// Called when the user goes on from the page that confirms the check.
    var onFinished: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var vault: Vault
    @State private var secret: VaultSecret?
    @State private var wasOpened = false
    @State private var date = Date.now
    @State private var check: RecoveryCheck?
    @State private var isConfirmed = false

    var body: some View {
        NavigationStack {
            GuardianPage(spacing: 16) {
                VStack(spacing: 6) {
                    Text("Wiederherstellungsbogen")
                        .font(.title.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(RecoverySheet.purpose)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                if let secret {
                    shown(secret)
                } else if wasOpened {
                    hidden
                }
                if vault.recoverySheetIsKept {
                    Label("Du hast bestätigt, dass du diesen Bogen hast.", systemImage: "checkmark.seal.fill")
                        .font(.footnote)
                        .foregroundStyle(.green)
                        .accessibilityIdentifier("recovery.kept")
                } else {
                    Button {
                        check = vault.makeRecoveryCheck()
                    } label: {
                        Text("Weiter: Bogen prüfen")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .accessibilityIdentifier("recovery.check")
                }
            }
            .navigationDestination(item: $check) { check in
                RecoveryCheckView(check: check) {
                    isConfirmed = true
                }
            }
            .navigationDestination(isPresented: $isConfirmed) {
                RecoverySheetConfirmation {
                    dismiss()
                    onFinished()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen", systemImage: "xmark") {
                        dismiss()
                    }
                    .accessibilityIdentifier("recovery.close")
                }
            }
        }
        .sheetSize()
        .interactiveDismissDisabled(isConfirmed)
        .sensoryFeedback(.success, trigger: isConfirmed) { _, new in new }
        .onAppear {
            guard !wasOpened else { return }
            wasOpened = true
            secret = vault.secretToShow
        }
        .onChange(of: vault.state) {
            if vault.state != .unlocked {
                secret = nil
            }
        }
    }

    @ViewBuilder
    private func shown(_ secret: VaultSecret) -> some View {
        VStack(spacing: 12) {
            SecretWordsView(secret: secret)
            Text("Erstellt am \(date.formatted(date: .long, time: .omitted))")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .panel()
        Label(RecoverySheet.keeping, systemImage: "archivebox")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
        Group {
            #if os(macOS)
            // The share menu of the Mac neither prints nor saves. Its print panel does both.
            Button {
                SheetPrinter.print(RecoverySheet.pdf(secret: secret, date: date))
            } label: {
                printLabel
            }
            #else
            ShareLink(
                item: RecoverySheet(pdf: RecoverySheet.pdf(secret: secret, date: date)),
                preview: SharePreview("Wiederherstellungsbogen")
            ) {
                printLabel
            }
            #endif
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .tint(.accentInk)
        .accessibilityIdentifier("recovery.share")
    }

    private var printLabel: some View {
        Label("Drucken oder als PDF sichern", systemImage: "printer")
            .fontWeight(.semibold)
            .foregroundStyle(Color.onAccentInk)
            .frame(maxWidth: .infinity)
    }

    private var hidden: some View {
        VStack(spacing: 12) {
            Label("CardSafe war zwischendurch gesperrt. Deshalb ist der Tresorschlüssel ausgeblendet.", systemImage: "eye.slash")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Tresorschlüssel wieder anzeigen", systemImage: "qrcode") {
                Task {
                    secret = await vault.secretAfterConfirmation()
                }
            }
            .frame(maxWidth: .infinity)
            .tint(.accentInk)
            .accessibilityIdentifier("recovery.showAgain")
        }
        .panel()
    }
}

/// Says that the check was passed, and once more what the sheet is for, before the user is back in the app.
private struct RecoverySheetConfirmation: View {
    let onContinue: () -> Void

    var body: some View {
        GuardianPage {
            GuardianSpeech(mood: .happy, size: 130, line: "Das stimmt. Dein Bogen ist gesichert.")
            PageTitle(title: "Bogen gesichert", message: "Du hast gezeigt, dass du deinen Wiederherstellungsbogen hast.")
            VStack(alignment: .leading, spacing: 14) {
                ExplainedPoint(systemImage: "iphone.gen3", text: "Auf einem neuen Gerät öffnest du CardSafe mit diesem Bogen und deinem Passwort.")
                ExplainedPoint(systemImage: "archivebox", text: "Bewahre ihn getrennt von deinen Geräten auf, am besten ausgedruckt.")
                ExplainedPoint(systemImage: "exclamationmark.triangle", text: "Ohne den Bogen und ohne ein anderes Gerät lassen sich deine Einträge nicht wiederherstellen.")
            }
            .panel()
            .accessibilityIdentifier("recovery.confirmed")
            MainActionButton(title: "Weiter", action: onContinue)
                .accessibilityIdentifier("recovery.continue")
        }
        .navigationBarBackButtonHidden()
    }
}

/// The sheet as a PDF. It only ever exists in memory: where it goes is up to the share sheet the user opens.
struct RecoverySheet: Transferable {
    static let purpose: LocalizedStringResource =
        "Mit diesem Bogen und deinem Passwort öffnest du CardSafe auf einem neuen Gerät, auch wenn du kein anderes Gerät mehr hast."
    static let keeping: LocalizedStringResource =
        "Bewahre den Bogen getrennt von deinen Geräten auf, am besten ausgedruckt. Wer ihn findet, braucht zusätzlich dein Passwort."

    let pdf: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { $0.pdf }
            .suggestedFileName(String(localized: "CardSafe Wiederherstellungsbogen") + ".pdf")
    }

    static func pdf(secret: VaultSecret, date: Date) -> Data {
        // A4 in points.
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let margin: CGFloat = 56
        let width = page.width - 2 * margin
        return PDFPage.draw(page) { context in
            var top = margin

            func draw(_ text: String, font: PlatformFont, alignment: NSTextAlignment = .natural, spacingAfter: CGFloat) {
                let style = NSMutableParagraphStyle()
                style.alignment = alignment
                style.lineSpacing = 3
                let attributed = NSAttributedString(
                    string: text, attributes: [.font: font, .foregroundColor: PlatformColor.black, .paragraphStyle: style])
                let height = ceil(attributed.boundingRect(
                    with: CGSize(width: width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin, context: nil).height)
                attributed.draw(with: CGRect(x: margin, y: top, width: width, height: height), options: .usesLineFragmentOrigin, context: nil)
                top += height + spacingAfter
            }

            draw(String(localized: "CardSafe Wiederherstellungsbogen"), font: .boldSystemFont(ofSize: 24), spacingAfter: 6)
            draw(String(localized: "Erstellt am \(date.formatted(date: .long, time: .omitted))"),
                 font: .systemFont(ofSize: 11), spacingAfter: 22)
            draw(String(localized: purpose), font: .systemFont(ofSize: 13), spacingAfter: 28)
            if let code = QRCode.image(for: secret.phrase) {
                let side: CGFloat = 200
                let frame = CGRect(x: page.midX - side / 2, y: top, width: side, height: side)
                context.saveGState()
                context.interpolationQuality = .none
                // Core Graphics draws images bottom up.
                context.translateBy(x: 0, y: frame.maxY + frame.minY)
                context.scaleBy(x: 1, y: -1)
                context.draw(code, in: frame)
                context.restoreGState()
                top += side + 24
            }
            // Every cell is equally wide, so that the centred rows line up in columns.
            let rows = secret.numberedRows.map { row in
                row.map { cell in
                    let number = cell.prefix(while: { $0 != " " })
                    return (String(repeating: " ", count: 3 - number.count) + cell).padding(toLength: 16, withPad: " ", startingAt: 0)
                }
                .joined()
            }
            draw(rows.joined(separator: "\n"), font: .monospacedSystemFont(ofSize: 13, weight: .medium), alignment: .center, spacingAfter: 28)
            draw(String(localized: "So öffnest du CardSafe auf einem neuen Gerät"), font: .boldSystemFont(ofSize: 13), spacingAfter: 6)
            draw(String(localized: "Installiere CardSafe und wähle „Ich nutze CardSafe schon“. Sobald deine Einträge über iCloud angekommen sind, scannst du diesen Code oder tippst die 24 Wörter ein. Danach gibst du dein Passwort ein."),
                 font: .systemFont(ofSize: 13), spacingAfter: 18)
            draw(String(localized: keeping), font: .systemFont(ofSize: 13), spacingAfter: 0)
        }
    }
}
