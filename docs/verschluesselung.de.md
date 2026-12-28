# Wie CardSafe verschlüsselt und speichert

Vier Bilder mit den Namen aus dem Code. Die Begründungen und Quellen stehen im [White-Paper](whitepaper.de.md).

Der Code dazu liegt in `CardSafe/IO/VaultCrypto.swift`, `CardSafe/IO/VaultSecret.swift`,
`CardSafe/IO/DeviceKey.swift`, `CardSafe/IO/KeychainAccessor.swift`, `CardSafe/IO/BiometricKeyStore.swift` und
`CardSafe/Vault.swift`.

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
| Türkis | an den öffentlichen Schlüssel eines Geräts verschlüsselt |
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
Ebenso unverschlüsselt liegt dort der private Schlüssel des Geräts. Mit ihm öffnet das Gerät den Umschlag, in dem es
nach einem Ausschluss den neuen Tresorschlüssel bekommt. Der Umschlag selbst wird synchronisiert.
Die übrigen unverschlüsselten Angaben öffnen ebenfalls nichts: welches Gerät ausgeschlossen wurde, wie viele
Fehlversuche es gab, welchem Schlüssel dieses Gerät vertraut, welche Geräte es kennt und welche es ausgeschlossen hat
und für welchen Tresorschlüssel der Bogen gesichert ist.

## Bild 3: Entsperren und Sperren

![Tresorschlüssel auf einem neuen Gerät, Entsperren mit Passwort oder Face ID, Prüfung gegen den Pin, Sperren](bilder/verschluesselung-3-entsperren.svg)

Ein neues Gerät braucht zuerst den Tresorschlüssel. Vorher zeigt es kein Passwortfeld. Danach enden beide Wege beim
selben Datenschlüssel. Auch Face ID öffnet nicht, solange der Tresorschlüssel auf dem Gerät fehlt. Danach prüft das Gerät, ob es der Schlüssel ist, den es sich beim
ersten Entsperren gemerkt hat. So fällt auf, wenn jemand im Schlüsselbund einen fremden Schlüsseldatensatz
untergeschoben hat.

## Bild 4: Ein unbekanntes Gerät ausschließen

![Schlüsseltausch: Zustand vorher und nachher, Umschläge mit dem neuen Tresorschlüssel, Reihenfolge der Schritte, Folgen für die Geräte](bilder/verschluesselung-4-schluesseltausch.svg)

Beim Ausschluss eines unbekannten Geräts entstehen ein neues Passwort, ein neuer Datenschlüssel und ein neuer
Tresorschlüssel. Der Handover ist der Beleg dafür, dass der neue Schlüssel vom alten eingesetzt wurde. Deine anderen
Geräte können ihn prüfen, ohne entsperrt zu sein, weil sie dafür nur den öffentlichen Teil ihres bisherigen Schlüssels
brauchen.

Den neuen Tresorschlüssel bekommt jedes Gerät, das du auf dem ausschließenden Gerät als deins bestätigt hast, in einem
eigenen Umschlag. Öffnen kann ihn nur der private Schlüssel dieses Geräts. Das ausgeschlossene Gerät bekommt keinen
Umschlag, auch bei keinem späteren Ausschluss von diesem Gerät aus: Es merkt sich in den UserDefaults, wen es
ausgeschlossen hat, und dort kommt der Besitzer des ausgeschlossenen Geräts nicht hin. Sein Besitzer öffnet deshalb auch dann nichts, wenn er das neue Passwort erfährt. Ein Gerät ohne Umschlag
fragt nach den 24 Wörtern des neuen Tresorschlüssels. Der Umschlag entscheidet nicht, welchem Schlüssel ein Gerät
folgt. Das tun allein Pin und Handover.

Bricht der Tausch ab, sperrt sich das Gerät nicht aus: Der alte Tresorschlüssel bleibt neben dem neuen liegen, bis der
neue Schlüsseldatensatz gespeichert ist. Den neuen verwirft es nach einem Fehler nur, wenn der neue Datensatz
nachweislich nicht im Schlüsselbund liegt.

Der Ausschluss wirkt nur nach vorn. Was das ausgeschlossene Gerät vorher lesen konnte, kennt sein Besitzer weiterhin.
Dein bisheriger Wiederherstellungsbogen gilt danach nicht mehr. Die App erinnert daran, den neuen zu sichern.

Ein gewöhnlicher Passwortwechsel und „Es ist meins, aber ausgedient“ ersetzen den Tresorschlüssel nicht.

## Ohne Bild: Zwei Tresore zusammenführen

Wird ein zweites Gerät eingerichtet, bevor der Tresor des ersten dort angekommen ist, liegen zwei Tresore im selben
Schlüsselbund, jeder mit eigenem Datenschlüssel, Tresorschlüssel und Passwort. `Vault.separateVaults` nennt die
Schlüsseldatensätze, die das entsperrte Gerät weder schreibt noch lesen kann, und die Übersicht meldet sie.

`Vault.join(vaultWith:password:)` öffnet den anderen Schlüsseldatensatz mit dessen Tresorschlüssel und Passwort.
`takeOver` legt dann den anderen Datenschlüssel als `RetiredKey` unter dem eigenen ab, hängt einen Handover der Art
`join` vom anderen auf den eigenen Schlüssel an den eigenen Schlüsseldatensatz und löscht den anderen Datensatz. Die
Reihenfolge ist dieselbe wie beim Tausch in Bild 4: erst der abgelegte Schlüssel, dann der Handover. Bricht es
dazwischen ab, holt `finishTakeOvers` den Rest beim nächsten Laden der Liste nach.

Das andere Gerät folgt dem Handover wie nach einem Tausch: Sein Pin wandert, es sperrt sich und fragt nach dem
Tresorschlüssel und dem Passwort des verbleibenden Tresors. Ein Umschlag ist nicht dabei. Was es vorher noch mit
seinem Schlüssel gespeichert hat, lesen die Geräte des verbleibenden Tresors 30 Tage lang über den abgelegten Schlüssel.

Führen beide Geräte zugleich zusammen, kann am Ende kein Schlüsseldatensatz übrig sein. Das verhindert die App nicht.

## Die Bilder ändern

Die vier SVG-Dateien erzeugt `docs/bilder/erzeugen.py`:

```sh
python3 docs/bilder/erzeugen.py docs/bilder
```
