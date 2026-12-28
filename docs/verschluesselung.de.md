# Wie CardSafe verschlüsselt und speichert

Vier Bilder mit den Namen aus dem Code. Die Begründungen und Quellen stehen im [White-Paper](whitepaper.de.md).

Der Code dazu liegt in `CardSafe/IO/VaultCrypto.swift`, `CardSafe/IO/VaultSecret.swift`,
`CardSafe/IO/DeviceKey.swift`, `CardSafe/IO/KeychainAccessor.swift`, `CardSafe/IO/BiometricKeyStore.swift` und
`CardSafe/Vault.swift`. Der Code für die Apple Watch liegt in `Shared/`, `CardSafe/Watch/` und `CardSafeWatch/`.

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

## Die Apple Watch

Zur Apple Watch gibt es noch kein Bild. Sie ist von sich aus ausgeschaltet. Solange sie aus ist, gilt alles oben ohne
Ausnahme.

Eingeschaltet kommt ein Weg dazu, der am Passwort vorbeiführt:

1. Die Watch erzeugt ein Schlüsselpaar (`WatchKey`). Der private Teil bleibt im Schlüsselbund der Watch, in einer
   Klasse, die es nur auf einer Watch mit Code gibt. Den öffentlichen Teil holt das iPhone ab, nachdem du das
   App-Passwort eingegeben hast.
2. Für jeden Eintrag, bei dem du „Auf der Watch zeigen“ einschaltest, legt das iPhone eine Kopie an (`WatchCopy`),
   verschlüsselt an den öffentlichen Schlüssel der Watch. Dazu kommt eine ebenso verschlüsselte Liste der freigegebenen
   Einträge. In den anderen Bildern wäre das Türkis. Die PIN einer Karte ist in keiner Kopie.
3. Die Kopien liegen im Schlüsselbund des iPhones, nur auf diesem Gerät und nie in iCloud. Das iPhone gibt sie heraus,
   sobald es nach einem Neustart einmal entsperrt wurde, auch wenn CardSafe gesperrt ist.
4. Die Watch fragt das iPhone bei jedem Öffnen neu, öffnet die Kopie mit ihrem privaten Schlüssel und speichert nichts.
   Ohne iPhone in Reichweite zeigt sie nichts.

Der Datenschlüssel, der Tresorschlüssel und das Passwort verlassen das iPhone dabei nie. Freigegebene Einträge schützt
aber nicht mehr das Passwort, sondern der Code der Watch und ihre Handgelenkerkennung: Wer die entsperrte Watch trägt
und das iPhone in der Nähe hat, liest sie. Ausschalten löscht den öffentlichen Schlüssel der Watch und alle Kopien auf
dem iPhone.

## Die Bilder ändern

Die vier SVG-Dateien erzeugt `docs/bilder/erzeugen.py`:

```sh
python3 docs/bilder/erzeugen.py docs/bilder
```
