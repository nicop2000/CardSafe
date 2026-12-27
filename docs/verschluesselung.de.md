# Wie CardSafe verschlüsselt und speichert

Vier Bilder mit den Namen aus dem Code. Die Begründungen und Quellen stehen im [White-Paper](whitepaper.de.md).

Der Code dazu liegt in `CardSafe/IO/VaultCrypto.swift`, `CardSafe/IO/VaultSecret.swift`,
`CardSafe/IO/KeychainAccessor.swift`, `CardSafe/IO/BiometricKeyStore.swift` und `CardSafe/Vault.swift`.

## Das Wichtigste in fünf Sätzen

1. Dein App-Passwort wird nirgends gespeichert. Aus ihm wird bei jeder Eingabe ein **Passwortschlüssel** berechnet.
2. Der Passwortschlüssel öffnet allein nichts. Erst zusammen mit dem **Tresorschlüssel**, einem zufälligen Geheimnis, das nie in iCloud liegt, ergibt er den **Verpackungsschlüssel**.
3. Der Verpackungsschlüssel öffnet genau eine Sache: den **Datenschlüssel**, der verschlüsselt im Schlüsselbund liegt.
4. Der Datenschlüssel ver- und entschlüsselt alle Karten, Notizen und Geräteeinträge.
5. Face ID kürzt den Weg ab: Eine Kopie des Datenschlüssels liegt nur auf diesem Gerät, und iOS gibt sie nur nach Face ID oder Touch ID heraus.

Die Farben bedeuten in allen Bildern dasselbe:

| Farbe | Bedeutung |
| --- | --- |
| Orange | der Verpackungsschlüssel aus Passwort und Tresorschlüssel, oder mit ihm verschlüsselt |
| Blau | der Datenschlüssel oder mit ihm verschlüsselt |
| Violett | der neue Datenschlüssel nach einem Tausch |
| Grün | durch Face ID oder Touch ID geschützt |
| Grau | nicht von CardSafe verschlüsselt, oder nur im Arbeitsspeicher |

## Bild 1: Vom Passwort zur Karte

![Vom Passwort und dem Tresorschlüssel über den Verpackungsschlüssel und den Datenschlüssel zum lesbaren Eintrag](bilder/verschluesselung-1-schluesselkette.svg)

Links steht, was nur im Arbeitsspeicher existiert. Rechts steht, was im Schlüsselbund liegt. Die Pfeile von rechts
nach links zeigen, welches gespeicherte Feld in welchen Rechenschritt eingeht.

Der Tresorschlüssel entsteht zusammen mit dem Tresor. Ein neues Gerät bekommt ihn nicht über iCloud, sondern von dir:
als QR-Code oder als 24 Wörter, von einem anderen Gerät oder vom Wiederherstellungsbogen. Wer nur die synchronisierten
Daten hat, kann deshalb kein Passwort ausprobieren.

AES-GCM verschlüsselt nicht nur, es prüft auch die Echtheit. Beim Schlüsseldatensatz sind `id`, `replaces` und
`secretID` mitgesichert, bei einem Eintrag seine Kennung. Wer einen verschlüsselten Eintrag an die Stelle eines anderen kopiert,
erzeugt deshalb nur einen Eintrag, der sich nicht mehr öffnen lässt.

`EncryptedCard` hält trotz des Namens jede Art von Eintrag, also auch Notizen und Geräteeinträge.

## Bild 2: Was liegt wo

![Speicherorte: Kopf, Papier, Arbeitsspeicher, Schlüsselbund mit und ohne iCloud, UserDefaults](bilder/verschluesselung-2-speicherorte.svg)

Alles, was Inhalte oder den Datenschlüssel enthält, liegt im Schlüsselbund und ist dort zusätzlich von CardSafe
verschlüsselt. Der Tresorschlüssel ist die Ausnahme: Er liegt unverschlüsselt im Schlüsselbund dieses Geräts und auf
dem Wiederherstellungsbogen. Allein öffnet er nichts, dazu braucht es auch das Passwort und den Schlüsseldatensatz.
Die übrigen unverschlüsselten Angaben öffnen ebenfalls nichts: welches Gerät ausgeschlossen wurde, wie viele
Fehlversuche es gab und welchem Schlüssel dieses Gerät vertraut.

## Bild 3: Entsperren und Sperren

![Tresorschlüssel auf einem neuen Gerät, Entsperren mit Passwort oder Face ID, Prüfung gegen den Pin, Sperren](bilder/verschluesselung-3-entsperren.svg)

Ein neues Gerät braucht zuerst den Tresorschlüssel. Vorher zeigt es kein Passwortfeld. Danach enden beide Wege beim
selben Datenschlüssel. Danach prüft das Gerät, ob es der Schlüssel ist, den es sich beim
ersten Entsperren gemerkt hat. So fällt auf, wenn jemand im Schlüsselbund einen fremden Schlüsseldatensatz
untergeschoben hat.

## Bild 4: Ein Gerät ausschließen und das Passwort ersetzen

![Schlüsseltausch: Zustand vorher und nachher, Reihenfolge der Schritte, Folgen für die Geräte](bilder/verschluesselung-4-schluesseltausch.svg)

Beim Ausschluss eines unbekannten Geräts entstehen ein neues Passwort und ein neuer Datenschlüssel. Der Handover ist
der Beleg dafür, dass der neue Schlüssel vom alten eingesetzt wurde. Deine anderen Geräte können ihn prüfen, ohne
entsperrt zu sein, weil sie dafür nur den öffentlichen Teil ihres bisherigen Schlüssels brauchen.

Der Ausschluss wirkt nur nach vorn. Was das ausgeschlossene Gerät vorher lesen konnte, kennt sein Besitzer weiterhin.
Auch der Tresorschlüssel bleibt gleich. Gegen das ausgeschlossene Gerät schützt danach allein das neue Passwort.

## Die Bilder ändern

Die vier SVG-Dateien erzeugt `docs/bilder/erzeugen.py`:

```sh
python3 docs/bilder/erzeugen.py docs/bilder
```
