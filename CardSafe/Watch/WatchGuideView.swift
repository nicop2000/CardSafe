import SwiftUI

/// Explains what switching the watch on means, and switches it on once the app's password was entered.
struct WatchGuideView: View {
    @ObservedObject var watch: WatchShare
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var vault: Vault
    @State private var password = ""
    @State private var isWorking = false
    @State private var failure: WatchShare.SwitchOnResult?
    @State private var wasSwitchedOnHere = false

    var body: some View {
        NavigationStack {
            GuardianPage(spacing: 16, alignment: .top) {
                GuardianSpeech(mood: mood, size: 96, line: line)
                PageTitle(
                    title: "Hidden Pocket auf der Apple Watch",
                    message: "Von sich aus zeigt die Watch nichts. Lies kurz, was sich ändert, wenn du sie einschaltest.")
                point("applewatch", "Was die Watch zeigt",
                      "Nur die Karten und Notizen, bei denen du „Auf der Watch zeigen“ einschaltest. Alles andere bleibt auf dem iPhone. Von einer Karte bekommt die Watch auch CVV und PIN. Nummer, CVV und PIN sind dort verdeckt, bis du sie antippst. Es ist immer nur eines davon zu sehen.")
                point("iphone.radiowaves.left.and.right", "Die Watch speichert nichts",
                      "Sie liest die freigegebenen Einträge jedes Mal frisch vom iPhone und vergisst sie, sobald du den Arm senkst. Ist das iPhone nicht in Reichweite, zeigt die Watch nichts.")
                point("lock.open", "Was die freigegebenen Einträge schützt",
                      "Für jeden freigegebenen Eintrag legt das iPhone eine Kopie an, die nur deine Watch öffnen kann. Diese Kopie hängt nicht an deinem App-Passwort, sondern am Code deiner Watch und an der Handgelenkerkennung. Wer deine entsperrte Watch trägt und dein iPhone in der Nähe hat, kann die freigegebenen Einträge lesen, bei Karten samt CVV und PIN. Ein Antippen genügt, Face ID wird dort nicht verlangt.")
                point("power", "So schaltest du sie wieder aus",
                      "Mit demselben Schalter in den Einstellungen. Das iPhone löscht dann sofort alle Kopien für die Watch, und die Watch zeigt nichts mehr.")
                if watch.isOn {
                    switchedOn
                } else {
                    switchOn
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen", systemImage: "xmark") {
                        dismiss()
                    }
                    .accessibilityIdentifier("watch.close")
                }
            }
        }
        .interactiveDismissDisabled(isWorking)
        .accessibilityIdentifier("watch.guide")
    }

    private var mood: GuardianMood {
        if failure != nil { return .worried }
        return wasSwitchedOnHere ? .happy : .watching
    }

    private var line: LocalizedStringKey {
        if failure != nil { return "Das hat noch nicht geklappt." }
        return wasSwitchedOnHere ? "Die Watch gehört jetzt dazu." : "Ich gebe der Watch nur, was du freigibst."
    }

    private func point(_ systemImage: String, _ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: systemImage)
                .font(.headline)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .panel()
    }

    private var switchOn: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Einschalten")
                .font(.headline)
            Text("Öffne jetzt Hidden Pocket auf deiner Apple Watch und lass es geöffnet. Gib dann hier dein App-Passwort ein: Ab dem Einschalten lassen sich freigegebene Einträge ohne dieses Passwort lesen.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SecureField("App-Passwort", text: $password)
                .textContentType(.password)
                .submitLabel(.go)
                .onSubmit(switchWatchOn)
                .inputField()
                .accessibilityIdentifier("watch.password")
            if let failure {
                Label(Self.explanation(of: failure), systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("watch.failure")
            }
            MainActionButton(title: "Watch einschalten", systemImage: "applewatch", isBusy: isWorking, action: switchWatchOn)
                .disabled(password.isEmpty)
                .accessibilityIdentifier("watch.switchOn")
        }
        .panel()
    }

    private var switchedOn: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Die Watch ist eingeschaltet.", systemImage: "checkmark.seal.fill")
                .font(.headline)
                .foregroundStyle(.green)
                .accessibilityIdentifier("watch.isOn")
            Text(watch.sharedIDs.isEmpty
                 ? "Noch zeigt sie nichts. Öffne eine Karte oder Notiz und schalte dort „Auf der Watch zeigen“ ein."
                 : "Sie zeigt die Einträge, die du freigegeben hast. Weitere gibst du frei, indem du eine Karte oder Notiz öffnest und dort „Auf der Watch zeigen“ einschaltest.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if wasSwitchedOnHere {
                MainActionButton(title: "Fertig") {
                    dismiss()
                }
                .accessibilityIdentifier("watch.done")
            }
        }
        .panel()
    }

    private func switchWatchOn() {
        guard !password.isEmpty, !isWorking else { return }
        isWorking = true
        Task {
            let result = await vault.switchOnWatch(password: password)
            isWorking = false
            password = ""
            withAnimation {
                failure = result == .on ? nil : result
                wasSwitchedOnHere = result == .on
            }
        }
    }

    private static func explanation(of failure: WatchShare.SwitchOnResult) -> LocalizedStringKey {
        switch failure {
            case .on: ""
            case .wrongPassword: "Falsches Passwort. Bitte versuche es erneut."
            case .noWatch: "Mit diesem iPhone ist keine Apple Watch gekoppelt."
            case .noWatchApp: "Hidden Pocket ist auf deiner Apple Watch nicht installiert. Installiere es in der Watch-App auf dem iPhone unter „Verfügbare Apps“ und versuche es noch einmal."
            case .notInReach: "Ich erreiche die Watch nicht. Öffne Hidden Pocket auf der Watch, lass sie am Handgelenk und versuche es noch einmal."
            case .noPasscode: "Deine Watch hat keinen Code. Ohne Code könnte jeder die Einträge lesen, der die Watch in die Hand bekommt. Lege in den Einstellungen der Watch einen Code fest und versuche es noch einmal."
            case .failed: "Das hat nicht geklappt. Versuche es bitte noch einmal."
        }
    }
}
