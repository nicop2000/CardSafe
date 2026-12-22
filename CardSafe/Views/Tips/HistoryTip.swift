import TipKit

struct AddTip: Tip {
    var title: Text {
        Text("Karten und Notizen hinzufügen")
    }

    var message: Text? {
        Text("Deine Einträge werden verschlüsselt gespeichert und auf Wunsch über iCloud auf deine anderen Geräte synchronisiert.")
    }
}
