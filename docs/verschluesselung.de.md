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

Beim Sperren verwirft die App den Datenschlüssel und die entschlüsselten Listen. Der Sperrbildschirm steht in einem
eigenen Fenster über allem anderen. Ein offenes Formular bleibt darunter im Arbeitsspeicher, damit nach dem Entsperren
nichts Getipptes fehlt, bei einer Karte in Bearbeitung also auch deren Nummer, Prüfziffer und PIN. Den angezeigten
Tresorschlüssel behält keine Seite über eine Sperre hinweg. Wurde inzwischen das Gerät ausgeschlossen, der Schlüssel
ersetzt oder der Tresor zusammengeführt oder gelöscht, verwirft die App auch das Formular.

Hast du das Passwort vergessen, schreibt `Vault.replaceForgottenPassword` den Schlüsseldatensatz unter einem neuen
Passwort. Der Datenschlüssel kommt dabei aus der Kopie für Face ID, der Tresorschlüssel aus den 24 Wörtern vom Bogen.
Der Gerätecode genügt nicht, und Datenschlüssel, Tresorschlüssel und Bogen bleiben gültig.

In der entsperrten App brauchst du keine weitere Bestätigung, um Einträge zu sehen, zu kopieren, zu bearbeiten oder
für die Watch freizugeben. Eine weitere Bestätigung steht nur noch vor dem Anzeigen des Tresorschlüssels, vor dem
Ausschließen eines Geräts, vor dem Löschen von allem, vor dem Ändern des Passworts, vor dem Einschalten der Watch und
vor dem Zusammenführen.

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
`SeparateVault.remainsAfterJoin` sagt, welcher der beiden Tresore bleibt: immer der, dessen Schlüssel die kleinere
Kennung hat (`VaultCrypto.precedes`), egal welches Gerät zusammenführt.

`Vault.join(vaultWith:password:)` öffnet den anderen Schlüsseldatensatz mit dessen Tresorschlüssel und Passwort.
`putAway` legt dann den Datenschlüssel mit der größeren Kennung als `RetiredKey` unter dem mit der kleineren ab,
schreibt einen Handover der Art `join` von der größeren auf die kleinere Kennung in einen eigenen Eintrag
`joinedKey.<Kennung>` und löscht den Datensatz mit der größeren Kennung. Der Schlüsseldatensatz des bleibenden Tresors
wird dabei nicht geschrieben, damit ein gleichzeitiger Passwortwechsel nicht verloren geht. `followHandovers` liest die
Handover aus den Schlüsseldatensätzen und aus diesen Einträgen. Ein Handover der Art `join` gilt nur von der größeren
zur kleineren Kennung, sodass zwei davon nie im Kreis führen.

Bleibt der eigene Tresor, liest das Gerät den anderen Schlüssel ab dann mit. Bleibt der andere, wechselt das Gerät
hinüber: Pin, Schreibschlüssel und Tresorschlüssel sind danach die des bleibenden Tresors, und die Kopie für Face ID
und der Gerätedatensatz werden erneuert. Bricht es nach dem Ablegen ab, holt `finishTakeOvers` den Rest beim nächsten
Laden der Liste auf einem Gerät des bleibenden Tresors nach.

Ein Gerät des Tresors, der aufgegangen ist, folgt dem Handover wie nach einem Tausch: Sein Pin wandert, es sperrt sich
und fragt nach dem Tresorschlüssel und dem Passwort des bleibenden Tresors. Ein Umschlag ist nicht dabei. Was es vorher
noch mit seinem Schlüssel gespeichert hat, lesen die Geräte des bleibenden Tresors 30 Tage lang über den abgelegten
Schlüssel.

Die Geräte des anderen Tresors gelten auf dem zusammenführenden Gerät nicht als bekannt (`DeviceStanding.joined`). Die
Übersicht zeigt sie zum Bestätigen, und vorher bekommen sie keinen Umschlag.

`replaceKeys` löscht beim Ausschluss eines unbekannten Geräts nur die Schlüsseldatensätze des eigenen Tresors. Den
Datensatz eines zweiten Tresors, der mit einem anderen Tresorschlüssel verpackt ist, lässt es stehen.

Das bleibt offen:

- Führen beide Geräte zusammen, bevor eines vom anderen gehört hat, schreiben sie dasselbe. Die Tests stellen vier
  Regeln für widersprüchliche Schreibvorgänge nach. Wie der iCloud-Schlüsselbund sie tatsächlich auflöst, ist nicht
  getestet.
- Zurücksetzen löscht alles im Schlüsselbund, also auch einen zweiten oder den gemeinsamen Tresor. Ein gesperrtes
  Gerät neben einem nicht zusammengeführten zweiten Tresor sagt das bei **Passwort vergessen?** nicht.
- Nur das zusammenführende Gerät weiß, welche Geräte mit dem anderen Tresor kamen. Andere Geräte des bleibenden
  Tresors zeigen sie als gewöhnliche neue Geräte.
- Haben beide Tresore dasselbe Passwort und hat das Gerät mit der größeren Kennung beide Tresorschlüssel, liest es
  beide, führt aber nicht zusammen und meldet kein zweites CardSafe. Das steht dann nur auf dem anderen Gerät.

## Die Apple Watch

Zur Apple Watch gibt es noch kein Bild. Sie ist von sich aus ausgeschaltet. Solange sie aus ist, gilt alles oben ohne
Ausnahme.

Eingeschaltet kommt ein Weg dazu, der am Passwort vorbeiführt:

1. Die Watch erzeugt ein Schlüsselpaar (`WatchKey`). Der private Teil bleibt im Schlüsselbund der Watch, in einer
   Klasse, die es nur auf einer Watch mit Code gibt. Den öffentlichen Teil holt das iPhone ab, nachdem du das
   App-Passwort eingegeben hast.
2. Für jeden Eintrag, bei dem du „Auf der Watch zeigen“ einschaltest, legt das iPhone eine Kopie an (`WatchCopy`),
   verschlüsselt an den öffentlichen Schlüssel der Watch. Dazu kommt eine ebenso verschlüsselte Liste der freigegebenen
   Einträge. In den anderen Bildern wäre das Türkis. Die Kopie einer Karte enthält auch Prüfziffer und PIN.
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
