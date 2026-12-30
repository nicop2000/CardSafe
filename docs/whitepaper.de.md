# CardSafe: Whitepaper zur Sicherheit

Dieses Papier beschreibt CardSafe 0.2.0 im Stand des Commits `d3e5e92` vom Dezember 2026. Die englische Fassung steht in [whitepaper.en.md](whitepaper.en.md).

## Zusammenfassung

CardSafe speichert Zahlungskarten und sichere Notizen auf iPhone und iPad. Die App verschlüsselt jeden Eintrag mit einem zufälligen Datenschlüssel. Diesen Datenschlüssel verschlüsselt sie mit einem Schlüssel, den sie aus zwei Dingen ableitet: dem App-Passwort und dem Tresorschlüssel, einem zufälligen Geheimnis, das iCloud nie erreicht. Beides liegt im Schlüsselbund von Apple. Ist die Synchronisierung eingeschaltet, bringt der iCloud-Schlüsselbund die Daten auf deine anderen Geräte. Den Tresorschlüssel bringst du selbst hinüber, indem du einen QR-Code scannst oder 24 Wörter eintippst. Schließt du ein unbekanntes Gerät aus, ersetzt die App Passwort, Datenschlüssel und Tresorschlüssel. Den neuen Tresorschlüssel schickt sie deinen übrigen Geräten verschlüsselt zu, jedem mit dessen eigenem öffentlichen Schlüssel. CardSafe hat keinen eigenen Server und kein eigenes Benutzerkonto.

Wenn du entscheiden willst, ob du der App vertraust, sind diese Grenzen am wichtigsten:

- Jedes Gerät, das den Schlüsselbund deines Apple-Accounts synchronisiert, kann die verschlüsselten Daten lesen, ändern und löschen. Daran ändert es nichts, wenn du das Gerät in CardSafe ausschließt.
- Schließt du ein unbekanntes Gerät aus, schützt das nur, was du danach speicherst oder änderst.
- Wer die verschlüsselten Daten und den Tresorschlüssel hat, kann beliebig viele Passwörter durchprobieren. Dann hängt alles davon ab, wie stark dein App-Passwort ist. Den Tresorschlüssel hat jedes Gerät, auf dem dein CardSafe seit dem letzten Ausschluss eines unbekannten Geräts geöffnet war, und jeder, der deinen aktuellen Wiederherstellungsbogen findet.
- Den neuen Tresorschlüssel bekommen nach einem Ausschluss alle Geräte, die du auf dem ausschließenden Gerät als deine bestätigt hast. Die App erkennt ein Gerät dabei nur an seinem Namen. Bestätigst du ein fremdes, bekommt es ihn auch.
- Verlierst du alle Geräte und hast keinen Wiederherstellungsbogen, sind deine Einträge verloren, auch wenn du das Passwort kennst.
- Schaltest du die Apple Watch ein, kann jeder, der deine entsperrte Watch trägt und dein iPhone in Reichweite hat, die dafür freigegebenen Einträge ohne App-Passwort lesen, bei Karten samt Prüfziffer und PIN. Von sich aus ist die Watch ausgeschaltet.
- Niemand außerhalb des Projekts hat die App geprüft.

Die vollständige Liste steht unter [Grenzen und offene Risiken](#grenzen-und-offene-risiken).

## Was CardSafe ist und was nicht

CardSafe bewahrt Daten auf, die du nachschlagen willst, zum Beispiel Kartennummern, Prüfziffern, PINs, Ausweisnummern und Wiederherstellungsschlüssel. Die App bezahlt nicht und füllt keine Formulare aus. Ihr Code stellt keine eigenen Netzwerkanfragen. Daten verlassen das Gerät nur über Dienste von Apple: über den iCloud-Schlüsselbund, über den iCloud-Speicher für die Einstellung zur Synchronisierung und über Backups des Geräts. Schaltest du die [Apple Watch](#apple-watch) ein, gehen die dafür freigegebenen Einträge außerdem an die gekoppelte Watch.

Ein vergessenes Passwort lässt sich nicht wiederherstellen. Du kannst es aber [durch ein neues ersetzen](#ein-vergessenes-passwort-ersetzen), wenn dich Face ID oder Touch ID auf einem deiner Geräte noch hineinlässt und du den Wiederherstellungsbogen hast. Der Bogen allein ersetzt das Passwort nicht. Sonst bleibt bei **Passwort vergessen?** nur das Zurücksetzen. Es löscht den Tresor, bei eingeschalteter Synchronisierung auf allen Geräten.

"Tresor" meint hier den Datenschlüssel samt allen Einträgen, die mit ihm versiegelt sind. "Versiegelt" heißt verschlüsselt und gegen unbemerkte Änderungen geschützt.

## Bedrohungsmodell

CardSafe richtet sich gegen drei Angreifer. Der erste hat dein entsperrtes Telefon, aber nicht das App-Passwort. Der zweite hat die verschlüsselten Daten kopiert, etwa aus einem Backup. Der dritte besitzt ein Gerät, das du ausgeschlossen hast. Er kennt das alte Passwort, den alten Datenschlüssel und den alten Tresorschlüssel und kann alle synchronisierten Daten lesen, schreiben und löschen.

CardSafe schützt nicht vor einem kompromittierten Betriebssystem, vor einer veränderten App auf deinem eigenen Gerät oder vor jemandem, der dir beim Tippen des Passworts zusieht. Die App verlässt sich darauf, dass iOS, die Secure Enclave, Apples Kryptobibliotheken und der iCloud-Schlüsselbund so arbeiten, wie sie dokumentiert sind.

| Situation | Ergebnis |
| --- | --- |
| Ein Fremder öffnet CardSafe auf deinem entsperrten Telefon | Er sieht den Sperrbildschirm. Nach fünf falschen Passwörtern muss er warten. |
| Ein Fremder kennt auch den Gerätecode | Er kann über **Passwort vergessen?** den ganzen Tresor löschen. Lesen kann er ihn ohne App-Passwort oder biometrischen Treffer nicht, es sei denn, du hast das App-Passwort in Apples Passwörter-App gesichert (Punkt 13). |
| Jemand kopiert die synchronisierten Daten, hat aber den Tresorschlüssel nicht | Er kann kein Passwort ausprobieren, auch nicht das richtige. Er müsste zusätzlich 256 zufällige Bit erraten. |
| Jemand kopiert die Daten und hat den Tresorschlüssel, etwa vom Wiederherstellungsbogen | Er kann das App-Passwort offline erraten. Jeder Versuch kostet 600.000 PBKDF2-Iterationen. |
| Das Passwort deines Apple-Accounts wird gestohlen | Laut Apple bleibt der Inhalt des iCloud-Schlüsselbunds dann geschützt [19]. Bringt der Angreifer trotzdem ein Gerät in den Synchronisierungskreis, fehlt diesem Gerät der Tresorschlüssel. Die App fragt dort gar nicht erst nach dem Passwort. |
| Jemand kennt das App-Passwort und hat ein Gerät im Synchronisierungskreis | Er kann alles lesen, bis du den Schlüssel ersetzt. |
| Du schließt dieses Gerät als unbekannt aus | Passwort, Datenschlüssel und Tresorschlüssel werden ersetzt. Den neuen Tresorschlüssel bekommt das Gerät nicht, und das ausschließende Gerät schickt ihm auch später keinen. Sein Besitzer öffnet deshalb auch mit dem neuen Passwort nichts und hat nichts, woran er Passwörter ausprobieren könnte. Er kann weiterhin löschen, stören und in den unten genannten Grenzen Einträge einschleusen. Punkt 2 nennt den Fall, in dem ein anderes deiner Geräte ihm noch einen Tresorschlüssel schicken könnte. |

## Gespeicherte Daten

### Zwei Schichten von Schlüsseln

CardSafe erzeugt den Datenschlüssel mit CryptoKit als zufälligen Schlüssel von 256 Bit [9]. Er versiegelt die Einträge. Aus dem App-Passwort und dem Tresorschlüssel entsteht nur der Schlüssel, der den Datenschlüssel verpackt. Den Aufbau aus Datenschlüssel und Verpackungsschlüssel beschreibt NIST SP 800-132 in Abschnitt 5.4 als Option 2a [2]. Der Tresorschlüssel kommt bei CardSafe hinzu.

Der Tresorschlüssel besteht aus 256 zufälligen Bit, die CryptoKit beim Anlegen des Tresors erzeugt [9]. PBKDF2 streckt wie bisher nur das Passwort. Das Ergebnis und der Tresorschlüssel gehen danach zusammen durch HKDF [6], und erst dessen Ausgabe verpackt den Datenschlüssel. Im Schlüsseldatensatz steht eine Kennung des Tresorschlüssels, nämlich die ersten 8 Byte eines SHA-256-Werts über ihn. Sie verrät nichts über den Tresorschlüssel und sagt einem Gerät nur, ob seiner zu diesem Datensatz passt.

Änderst du das Passwort, schreibt die App deshalb nur einen neuen Schlüsseldatensatz. Der Datenschlüssel bleibt gleich. Wer eine alte Kopie des Schlüsseldatensatzes behalten hat und das alte Passwort kennt, hat damit weiterhin den aktuellen Datenschlüssel. Ersetzt wird er nur, wenn du ein unbekanntes Gerät ausschließt.

| Zweck | Verfahren und Parameter |
| --- | --- |
| Strecken des Passworts | PBKDF2 mit HMAC-SHA-256, 600.000 Iterationen, zufälliges Salt von 16 Byte, 32 Byte Ausgabe |
| Tresorschlüssel | 256 zufällige Bit, nur im Schlüsselbund dieses Geräts |
| Verpackungsschlüssel | HKDF-SHA-256 über die Ausgabe von PBKDF2, gefolgt vom Tresorschlüssel, mit eigenem `info`-Text, 32 Byte Ausgabe |
| Verpacken des Datenschlüssels | AES-256-GCM. Die IDs dieses Schlüssels und der von ihm abgelösten Schlüssel sowie die Kennung des Tresorschlüssels sind mit authentifiziert. |
| Einträge und Gerätedatensätze | AES-256-GCM mit dem Datenschlüssel. Die ID des Eintrags ist mit authentifiziert. |
| Signaturschlüssel für eine Übergabe | HKDF-SHA-256 aus dem Datenschlüssel, je Verfahren mit eigenem `info`-Text, 32 Byte Ausgabe |
| Signatur der Übergabe | Ed25519 und ML-DSA-87 zusammen. Die Übergabe gilt nur, wenn beide Signaturen stimmen. |
| Schlüsselpaar eines Geräts | X-Wing, die Verbindung von ML-KEM-768 und X25519. Der private Teil liegt nur im Schlüsselbund dieses Geräts. |
| Umschlag für einen neuen Tresorschlüssel | HPKE im Basismodus mit X-Wing, HKDF-SHA-256 und AES-256-GCM. Zweck, ID des neuen Datenschlüssels, ID des Empfängergeräts und Kennung des neuen Tresorschlüssels sind über `info` eingebunden. |

AES-GCM verschlüsselt und erkennt Änderungen in einem Schritt [1]. Weil die ID mit authentifiziert ist, lässt sich ein Chiffrat nicht öffnen, das jemand an die Stelle eines anderen Eintrags kopiert hat. GCM braucht für jeden Vorgang mit demselben Schlüssel eine neue Nonce. CryptoKit erzeugt eine zufällige, wenn der Aufrufer keine angibt [8]. So nutzt CardSafe die Funktion. Bei zufälligen Nonces erlaubt das NIST höchstens 2^32 Vorgänge pro Schlüssel [1, Abschnitt 8.3]. Die App zählt sie nicht mit.

### Die Parameter im Vergleich mit Empfehlungen

RFC 8018 und SP 800-132 nennen übereinstimmend mindestens 1.000 PBKDF2-Iterationen [2, 3]. OWASP empfiehlt für HMAC-SHA-256 derzeit 600.000, und genau diesen Wert verwendet CardSafe [4]. Die erste Wahl von OWASP ist allerdings Argon2id, das zusätzlich einstellbar viel Speicher verlangt. PBKDF2 kann das nicht.

Das Salt hat 128 Bit, das Minimum aus SP 800-132 [2], und stammt aus dem Zufallsgenerator des Systems, den Swift bereitstellt [10]. Die Zahl der Iterationen steht im Schlüsseldatensatz. Erhöht eine spätere Version den Standardwert, behält ein vorhandener Datensatz den alten, bis du das Passwort änderst oder der Schlüssel ersetzt wird.

### Was ohne Schlüssel lesbar bleibt

CardSafe versiegelt Kartendaten, Notizen und Gerätenamen. Wer die Daten im Schlüsselbund lesen kann, sieht auch ohne Passwort einige Metadaten: Anzahl, Art und ungefähre Länge der Einträge, Salts und Iterationszahlen, Schlüssel-IDs, die Kennung des Tresorschlüssels und öffentliche Schlüssel sowie die Zeitpunkte von Schlüsselwechseln und Ausschlüssen. Nach einem Ausschluss sieht er außerdem, für welche Geräte ein Umschlag mit dem neuen Tresorschlüssel bereitliegt, und ob für den aktuellen Tresorschlüssel ein Wiederherstellungsbogen als gesichert vermerkt ist.

### Einstellungen im Schlüsselbund

Die Daten haben die Zugriffsklasse `whenUnlocked`. Das System gibt sie nur bei entsperrtem Gerät heraus, und über verschlüsselte Backups ziehen sie auf ein neues Gerät um [12]. Ein Backup ist deshalb ein möglicher Weg zu den Chiffraten. Eine Ausnahme ist der Ausschlussvermerk: Er enthält nur eine Gerätekennung und einen Zeitpunkt und hat die Klasse `afterFirstUnlock`, damit das iPhone ihn auch im gesperrten Zustand lesen kann, wenn die [Apple Watch](#apple-watch) fragt. Der Tresorschlüssel hat dagegen die Zugriffsklasse `whenUnlockedThisDeviceOnly` und wird nicht synchronisiert. Solche Daten ziehen laut Apple nicht auf ein anderes Gerät um, auch nicht über ein Backup [13]. Dasselbe gilt für den privaten Schlüssel des Geräts. Daten im Schlüsselbund können sich unter iOS nur Apps desselben Entwicklers teilen [11]. Die einzige externe Abhängigkeit von CardSafe ist das Paket KeychainManager 3.4.0, das die Aufrufe des Schlüsselbunds kapselt, auch die für die Kopie hinter Face ID oder Touch ID.

## Entsperren

### Tresorschlüssel auf einem neuen Gerät

Ein Gerät, das den Tresor nur über iCloud erhalten hat, kann ihn nicht öffnen. Statt des Passwortfelds zeigt der Sperrbildschirm, dass der Tresorschlüssel fehlt. Du holst ihn auf einem von zwei Wegen:

- Ein Gerät, auf dem CardSafe offen ist, zeigt ihn unter **Weiteres Gerät hinzufügen** als QR-Code und als 24 Wörter. Das neue Gerät scannt den Code mit der Kamera.
- Der Wiederherstellungsbogen zeigt dasselbe auf Papier oder als PDF. Du scannst ihn oder tippst die Wörter ein.

Die App zeigt den Tresorschlüssel nur im entsperrten Zustand und erst, nachdem du dich mit Face ID, Touch ID oder dem App-Passwort bestätigt hast. Der Gerätecode genügt nicht. Der QR-Code enthält die 24 Wörter und sonst nichts.

Die Wörter stammen aus der englischen Liste von BIP-39 mit 2048 Wörtern [24]. Jedes Wort steht für 11 Bit. 24 Wörter tragen die 256 Bit des Tresorschlüssels und 8 Bit Prüfsumme, das erste Byte seines SHA-256-Werts. CardSafe übernimmt nur diese Schreibweise. Die Wörter sind der Tresorschlüssel selbst, aus ihnen wird nichts weiter abgeleitet. Ein falsches Wort oder eine falsche Reihenfolge fällt meist an der Prüfsumme auf. Sie hat 8 Bit, etwa eine von 256 falschen Eingaben besteht sie also. Eine solche Eingabe lehnt die App danach ab, weil kein Schlüsseldatensatz diesen Tresorschlüssel nennt. Die ersten vier Buchstaben bestimmen jedes Wort eindeutig, die Eingabe ergänzt den Rest. Die Eingabe hat 24 Felder mit denselben Nummern wie der Bogen. Ein Feld, dessen Inhalt kein Wort der Liste ist, markiert sie, sobald du es verlässt. In ein Feld eingefügte Wörter verteilt sie auf die folgenden Felder, auch alle 24 auf einmal.

Ein Gerät nimmt nur einen Tresorschlüssel an, zu dem es einen Schlüsseldatensatz vorfindet. Einen Tresorschlüssel, den es schon hat, behält es daneben. Tauchen die Daten eines früheren Tresors wieder auf, etwa weil der iCloud-Schlüsselbund eine Zeit lang abgeschaltet war, lassen sie sich deshalb weiter öffnen. Danach fragt das Gerät wie gewohnt nach dem Passwort. Solange der Tresorschlüssel fehlt, prüft die App kein Passwort und zählt deshalb auch keinen Fehlversuch.

### Der Wiederherstellungsbogen

Das Gerät, das den Tresor anlegt, zeigt am Ende der Einrichtung den Wiederherstellungsbogen. Später steht er in den Einstellungen. Er enthält den QR-Code, die 24 nummerierten Wörter, das Datum und eine kurze Anleitung. Du kannst ihn drucken oder als PDF sichern. Die App baut die PDF im Arbeitsspeicher und übergibt sie dem Teilen-Menü des Systems. Ob das System beim Teilen eine temporäre Datei anlegt, wurde nicht geprüft.

Danach fragt die App drei zufällig gewählte Wörter des Bogens ab, zum Beispiel Wort 7, 15 und 22. In diese Felder lässt sich nichts einfügen, und die Wörter sind währenddessen nicht zu sehen. Du kannst die App verlassen, um auf dem Bogen nachzusehen: Die Abfrage fragt danach dieselben drei Wörter und hat behalten, was du schon getippt hast, auch wenn sich die App inzwischen gesperrt hat. Von der Abfrage kommst du zurück zum Bogen. Erst wenn alle drei stimmen, gilt der Bogen als gesichert. Eine Seite bestätigt das und sagt noch einmal, wofür der Bogen da ist und wo er hingehört, bevor es in die App weitergeht. Überspringen lässt sich der Schritt nicht. Beendest du die App vorher, steht nach dem nächsten Entsperren wieder diese Seite vor deinen Einträgen, gleich ob du mit dem Passwort oder mit Face ID entsperrst. Nur die auf diesem Gerät bestandene Abfrage nimmt die Seite weg. Ein Vermerk im synchronisierten Schlüsselbund tut das nicht. Die Abfrage zeigt nur, dass du die Wörter irgendwo nachschlagen konntest. Sie kann nicht prüfen, ob der Bogen an einem sicheren Ort liegt.

Ein Gerät, das den Tresorschlüssel per QR-Code oder über die Wörter bekommen hat, fragt nicht nach dem Bogen. Es geht davon aus, dass es ihn gibt.

Ersetzt ein Ausschluss den Tresorschlüssel, gilt der alte Bogen nicht mehr. Die Übersicht weist dann auf jedem deiner Geräte darauf hin, bis du auf einem von ihnen den neuen Bogen gesichert und die drei Wörter genannt hast. Die App bleibt in dieser Zeit benutzbar. Dass der Bogen gesichert ist, hält ein Vermerk im synchronisierten Schlüsselbund fest. Er enthält nur die Kennung des Tresorschlüssels, und die App liest ihn nur für diese Erinnerung.

Wer den Bogen findet, braucht zusätzlich die synchronisierten Daten und dein App-Passwort, oder eines deiner Geräte und dein Gesicht oder deinen Finger.

### Passwort

Ein neues Passwort braucht mindestens acht Zeichen. CardSafe schätzt seine Stärke anhand der Länge, der Zeichenarten und einiger häufiger Muster. Die Schätzung ist grob. Ein als schwach eingestuftes Passwort nimmt die App nur an, wenn du bestätigst, dass es leicht zu erraten ist.

NIST SP 800-63B-4 ist strenger. Das Dokument verlangt 15 Zeichen, wenn das Passwort der einzige Faktor ist, und den Abgleich mit einer Liste häufiger und bekannt gewordener Passwörter [5]. Es behandelt die Anmeldung bei Onlinediensten und gilt hier also nicht unmittelbar. Allerdings bremst einen Angreifer mit einer Kopie des Tresors auch keine Begrenzung der Versuche. Nimm am besten mehrere zufällig gewählte Wörter.

### Begrenzung der Versuche

Die ersten vier falschen Passwörter in Folge bleiben ohne Wirkung. Nach dem fünften wartet man 1 Minute, nach dem sechsten 5 Minuten, nach dem siebten 15 Minuten und nach jedem weiteren 60 Minuten. In dieser Zeit lehnt die App auch das richtige Passwort ab.

Die App misst die Wartezeit mit einer Uhr, die mit dem Gerät startet und im Ruhezustand weiterläuft [18]. Das Datum in den Einstellungen zu verstellen, verkürzt die Wartezeit nicht. Nach einem Neustart beginnt sie von vorn. Der Zähler liegt im Schlüsselbund und wandert nicht auf ein anderes Gerät [13].

Die Begrenzung gilt nur für das Passwortfeld auf dem Sperrbildschirm. Die Eingabe des Tresorschlüssels ist nicht begrenzt, weil sich 256 zufällige Bit nicht erraten lassen. Vor einer Passwortänderung fragt die App das bisherige Passwort ohne Begrenzung ab. Dorthin kommt man aber nur in der entsperrten App.

### Face ID und Touch ID

Ist das biometrische Entsperren eingeschaltet, legt CardSafe eine zweite Kopie des Datenschlüssels im Schlüsselbund ab. Sie bleibt auf dem Gerät [13]. Sie ist der Datenschlüssel selbst und liest die Einträge deshalb ohne Passwort und ohne Tresorschlüssel. Die App öffnet den Tresor mit ihr trotzdem nicht, solange der Tresorschlüssel, den der gespeicherte Schlüsseldatensatz nennt, auf dem Gerät fehlt. Sie fragt dann wie auf einem neuen Gerät nach den 24 Wörtern. Die Kopie trägt das Merkmal `biometryCurrentSet`. Das System macht sie deshalb ungültig, sobald jemand einen Finger hinzufügt oder entfernt oder Face ID neu einrichtet [15]. Die Bedingung prüft die Secure Enclave [11]. Der Gerätecode öffnet diese Kopie nicht.

Apple gibt die Wahrscheinlichkeit, dass eine zufällige Person durchkommt, für Face ID mit weniger als 1 zu 1.000.000 an und für Touch ID mit weniger als 1 zu 50.000. Bei Zwillingen, ähnlich aussehenden Geschwistern und Kindern unter 13 Jahren ist sie höher [16]. Du kannst das biometrische Entsperren in den Einstellungen abschalten.

### Ein vergessenes Passwort ersetzen

Auf dem Sperrbildschirm und in den Einstellungen führt **Passwort vergessen?** zu einem neuen Passwort, ohne dass Einträge verloren gehen. Du gibst die 24 Wörter vom Bogen ein, legst das neue Passwort fest und bestätigst es mit Face ID oder Touch ID. Die Wörter liefern den Tresorschlüssel, der biometrische Treffer gibt die Kopie des Datenschlüssels heraus. Damit schreibt die App den Schlüsseldatensatz neu. Der Gerätecode genügt dafür nicht. Den Treffer verlangt die App erst ganz am Ende, damit der Datenschlüssel nicht im Speicher liegt, während du den Bogen suchst.

Datenschlüssel, Tresorschlüssel und Bogen bleiben, wie sie sind. Bei eingeschalteter Synchronisierung gilt das neue Passwort danach auch auf deinen anderen Geräten, und Face ID öffnet sie weiter. Der Weg steht nur offen, wenn das biometrische Entsperren eingeschaltet ist und die Kopie noch gilt. Hast du Face ID neu eingerichtet und das Passwort seitdem nicht eingegeben, gibt es sie nicht mehr.

Der Bogen ist hier kein Schutz vor jemandem, den Face ID oder Touch ID durchlässt: Der liest die Einträge ohnehin, kann sich in der App auch die 24 Wörter zeigen lassen und damit dein Passwort durch ein eigenes ersetzen. Bei eingeschalteter Synchronisierung gilt es dann auf allen Geräten, und er kann damit die Watch einschalten. Hast du außer deinem ein weiteres Gesicht oder fremde Finger auf dem Gerät hinterlegt, gilt das auch für diese Personen.

### Während die App offen ist

Solange der Tresor entsperrt ist, liegt der Datenschlüssel im Arbeitsspeicher. Ist ein Fenster der App nicht im Vordergrund, deckt die App es ab. Das Bild im App-Umschalter zeigt deshalb nichts vom Inhalt. Auf dem iPad kann die App mehrere Fenster haben, und jedes bekommt seine eigene Abdeckung. Die automatische Sperre greift nach null Sekunden bis fünf Minuten, voreingestellt sind fünf Sekunden. Diese Frist prüft CardSafe erst, wenn du zur App zurückkehrst. Bis dahin kann der Schlüssel im Speicher der angehaltenen App bleiben, auch bei der Einstellung **Sofort**.

In der entsperrten App siehst, kopierst und bearbeitest du deine Einträge ohne weitere Bestätigung. Kartennummer, Prüfziffer, PIN und der Inhalt einer Notiz sind verdeckt, bis du sie aufdeckst, und von den Werten einer Karte ist immer nur einer aufgedeckt. Das schützt vor einem Blick über die Schulter, nicht vor jemandem, der die entsperrte App in der Hand hat: Er liest alle Einträge.

Eine weitere Bestätigung mit Face ID oder Touch ID, ersatzweise mit dem App-Passwort, verlangt die App, bevor sie den Tresorschlüssel zeigt, bevor sie ein Gerät ausschließt und bevor sie alles löscht. Der Gerätecode genügt dafür nicht. Auch ein Gesicht oder Finger, den jemand mit dem Gerätecode neu hinzugefügt hat, genügt nicht: Ein Treffer zählt nur, wenn er die Kopie des Datenschlüssels herausgibt, und die macht das System dann ungültig. Den Gerätecode nimmt die App nur auf dem Sperrbildschirm an [17], und zwar zum Zurücksetzen und zum Übernehmen eines neu eingerichteten Tresors. Dort gibt es kein gültiges App-Passwort, nach dem sie fragen könnte, und keiner der beiden Wege zeigt einen Eintrag. Das App-Passwort selbst verlangt sie, bevor du es änderst, außer du ersetzt ein vergessenes, und bevor du die Watch einschaltest. Zwei Tresore führt sie erst zusammen, wenn du Tresorschlüssel und Passwort des anderen eingegeben hast.

Sperrt sich die App, verwirft sie den Datenschlüssel und die entschlüsselten Listen. Der Sperrbildschirm steht in einem eigenen Fenster über allem anderen, und was darunter liegt, ist weder zu sehen noch zu bedienen, auch nicht für VoiceOver. Ein Formular, das gerade offen war, bleibt darunter stehen, damit nach dem Entsperren nichts fehlt, was du getippt hast. Das gilt für eine neue oder bearbeitete Karte oder Notiz, für die Abfrage der drei Wörter, für das Zusammenführen, für das Ausschließen eines Geräts und für die Erklärung zur Watch. Im Arbeitsspeicher bleibt dabei, was in diesem Formular steht. Bei einer Karte, die du gerade bearbeitest, sind das auch ihre Nummer, ihre Prüfziffer und ihre PIN, und beim Zusammenführen der eingegebene Tresorschlüssel des anderen Tresors. Eine Seite, die den Tresorschlüssel dieses Tresors zeigt, behält ihn nicht: Sie blendet ihn beim Sperren aus und zeigt ihn erst nach einer neuen Bestätigung wieder. Stellt die App fest, dass das Gerät ausgeschlossen, das Passwort oder der Tresorschlüssel ersetzt, der Tresor zusammengeführt oder gelöscht wurde, verwirft sie auch das offene Formular.

Kopierte Werte bleiben auf dem Gerät und verfallen nach 60 Sekunden.

## Synchronisierung und die Rolle von Apple

Anfangs ist die Synchronisierung aus. Schaltest du sie ein, kennzeichnet CardSafe seine Daten als synchronisierbar, und der iCloud-Schlüsselbund verteilt sie. Findet ein Gerät beim Entsperren des Tresors synchronisierte Daten vor, schaltet es die Einstellung selbst ein. Laut Apple sind diese Daten Ende-zu-Ende-verschlüsselt, Apple kann sie also nicht lesen [19]. Die Verschlüsselung von CardSafe kommt als zweite Schicht hinzu.

Ein neues Gerät kommt in den Synchronisierungskreis, wenn ein vorhandenes es zulässt oder wenn der iCloud-Schlüsselbund wiederhergestellt wird [20]. Bei Accounts mit Zwei-Faktor-Authentifizierung braucht die Wiederherstellung einen Gerätecode [21]. Apple begrenzt sie auf zehn Versuche [22]. Wer die verschlüsselten Daten erhält, hängt also davon ab, wie gut der Apple-Account und die Gerätecodes geschützt sind.

Wird ein synchronisierter Eintrag geändert oder gelöscht, betrifft das alle Kopien [14]. CardSafe kann einem einzelnen Gerät diese Möglichkeit nicht nehmen. Schaltest du die Synchronisierung aus, behält die App die Daten auf diesem Gerät und entfernt sie aus iCloud und damit von den anderen Geräten.

Im Vordergrund sucht die App alle fünf Sekunden nach Neuigkeiten. Ein Gerät, das offline ist oder auf dem niemand CardSafe öffnet, erfährt nichts.

## Geräte und Ausschluss

Jedes Gerät, auf dem Tresorschlüssel und Passwort den Tresor geöffnet haben, schreibt einen versiegelten Gerätedatensatz. Er enthält den Namen, die Art des Geräts, seinen öffentlichen Schlüssel und die Zeitpunkte, zu denen es hinzukam und zuletzt gesehen wurde. Die anderen Geräte weisen auf ein neues hin und fragen, ob es deins ist. Eine veränderte App könnte die Daten lesen, ohne sich einzutragen.

Du kannst ein Gerät auf zwei Arten ausschließen. Beide brauchen die Synchronisierung, weil der Ausschluss über iCloud zum Gerät gelangt.

**Es ist meins, aber ausgedient** nimmt das Gerät von der Liste. Sobald die App dort den Vermerk findet, sperrt sie sich und löscht ihre biometrische Kopie. Passwort und Datenschlüssel bleiben gleich. Mit dem Passwort kommt das Gerät als neuer Eintrag zurück. Gegen jemanden, der das Passwort kennt, schützt diese Wahl nicht.

**Ich kenne dieses Gerät nicht** ersetzt das Passwort, den Datenschlüssel und den Tresorschlüssel. Vor der Bestätigung zeigt die App, welche deiner anderen Geräte danach nur das neue Passwort brauchen und welche zusätzlich die 24 Wörter des neuen Tresorschlüssels. Dein bisheriger Wiederherstellungsbogen gilt danach nicht mehr.

### Geräteschlüssel und der neue Tresorschlüssel

Jedes Gerät erzeugt ein Schlüsselpaar, wenn es den Tresor zum ersten Mal öffnet. Das Verfahren ist X-Wing [27], das ML-KEM-768 [26] mit X25519 verbindet und laut seiner Beschreibung sicher ist, solange eines der beiden es ist. ML-KEM ist das vom NIST genormte Verfahren, das auch einem Quantencomputer standhalten soll. CryptoKit bietet X-Wing ab iOS 26 an [28]. Der private Schlüssel bleibt im Schlüsselbund des Geräts, der öffentliche steht im Gerätedatensatz.

Beim Ausschluss eines unbekannten Geräts erzeugt das ausschließende Gerät einen neuen Tresorschlüssel. Für jedes übrige Gerät, das es kennt, verschlüsselt es ihn mit HPKE [25] an dessen öffentlichen Schlüssel und legt das Ergebnis als Umschlag in den synchronisierten Schlüsselbund. Das ausgeschlossene Gerät bekommt keinen Umschlag, und das ausschließende Gerät schickt ihm auch bei keinem späteren Ausschluss einen. Ein Gerät, das seinen Umschlag findet, öffnet ihn mit seinem privaten Schlüssel und fragt dann nur nach dem neuen Passwort. Es speichert den neuen Tresorschlüssel erst, wenn das Passwort damit den Schlüssel geöffnet hat, dem es ohnehin folgt.

Ein Gerät kennt ein anderes, wenn du es dort als deins bestätigt hast, oder wenn das andere schon eingetragen war, als dieses Gerät dem Tresor beitrat. Gemerkt wird dabei ein Fingerabdruck des öffentlichen Schlüssels. Der Grund: Ein Gerätedatensatz ist nur mit dem Datenschlüssel versiegelt, und den hat auch der Besitzer des Geräts, das du ausschließen willst. Er kann einen eigenen Datensatz schreiben oder seinen öffentlichen Schlüssel in den Datensatz eines deiner Geräte setzen. Ein solcher Datensatz passt zu keinem gemerkten Fingerabdruck und bekommt keinen Umschlag. Gehört er zu einem Gerät, das du bestätigt hast, meldet die Übersicht, dass sich ein bekanntes Gerät verändert hat, und fragt, ob du es behalten oder ausschließen willst. Das passiert auch ohne Angreifer, wenn das Gerät aus einem Backup wiederhergestellt wurde, denn ein Backup bringt den privaten Schlüssel nicht mit. Das Gerät selbst schreibt beim nächsten Öffnen seinen eigenen Schlüssel zurück.

Ein Gerät merkt sich außerdem, welche Geräte es ausgeschlossen hat, mit Kennung und Fingerabdruck des öffentlichen Schlüssels, bei beiden Arten des Ausschlusses. Die Liste liegt auf dem Gerät, außerhalb des synchronisierten Schlüsselbunds. Der Besitzer eines ausgeschlossenen Geräts kann sie deshalb nicht löschen. Taucht der Datensatz eines solchen Geräts wieder auf, weil sein Besitzer ihn zurückgelegt oder das Gerät ihn verspätet geschrieben hat, zeigt das ausschließende Gerät ihn als ausgeschlossen an und bietet nur an, ihn erneut auszuschließen. Es schickt ihm keinen Tresorschlüssel und versiegelt ihn nicht mit dem neuen Datenschlüssel. Ein Datensatz, der denselben öffentlichen Schlüssel unter einer anderen Kennung trägt, wird genauso behandelt. Deine anderen Geräte erfahren von einem Ausschluss über den Ausschlussvermerk. Sieht ein Gerät den Vermerk für ein Gerät, das es kennt, nimmt es dieses in seine eigene Liste auf. Ein ausgeschlossenes Gerät, das mit dem Passwort zurückkommt, trägt sich mit neuer Kennung und neuem Schlüsselpaar ein.

Der Umschlag stiftet kein Vertrauen. HPKE im Basismodus sagt nichts über den Absender [25], und jeder, der in den Schlüsselbund schreiben kann, kann Umschläge ablegen, ersetzen und löschen. Welchem Schlüsseldatensatz ein Gerät folgt, entscheiden deshalb allein Pin und Übergaben, wie im nächsten Abschnitt beschrieben. Ein Umschlag wird nur geöffnet, wenn er genau den Datenschlüssel und den Tresorschlüssel nennt, die dieser Datensatz nennt. Ein beschädigter, fremder oder älterer Umschlag führt nur dazu, dass das Gerät nach den 24 Wörtern fragt.

Ein Gerät, das das ausschließende nicht kennt, bekommt keinen Umschlag. Es zeigt, dass ein neuer Tresorschlüssel fehlt, und du gibst die neuen Wörter ein. Du findest sie auf dem ausschließenden Gerät unter **Weiteres Gerät hinzufügen** oder auf dem neuen Bogen.

Eine gewöhnliche Passwortänderung und **Es ist meins, aber ausgedient** ersetzen den Tresorschlüssel nicht.

### So wird ein Schlüssel ersetzt

```mermaid
sequenceDiagram
    participant A as Dein Gerät
    participant K as Synchronisierter Schlüsselbund
    participant B as Dein zweites Gerät
    participant X as Ausgeschlossenes Gerät
    A->>A: Neuen Datenschlüssel und neuen Tresorschlüssel erzeugen
    A->>A: X als ausgeschlossen merken
    A->>A: Neuen Tresorschlüssel neben dem alten ablegen
    A->>K: Alter Datenschlüssel, mit dem neuen versiegelt
    A->>K: Umschlag mit dem neuen Tresorschlüssel für B
    A->>K: Neuer Schlüsseldatensatz mit signierter Übergabe
    A->>A: Pin auf den neuen Schlüssel setzen
    A->>K: Alle anderen Schlüsseldatensätze löschen
    A->>A: Alten Tresorschlüssel löschen
    A->>K: Umschläge für andere Geräte löschen
    A->>K: Einträge mit dem neuen Schlüssel versiegeln
    A->>K: Ausschlussvermerk für X
    K->>B: Übergabe, gegen den Pin geprüft
    B->>B: Pin versetzen, sperren
    K->>B: Umschlag
    B->>B: Umschlag öffnen, neues Passwort verlangen
    K->>X: Ausschlussvermerk
    X->>X: Die unveränderte App sperrt sich
```

Zwei Mechanismen halten deine Geräte beim richtigen Schlüssel.

**Der Pin.** Jedes Gerät merkt sich den einen Schlüssel, mit dem es schreibt, und zwar als ID und öffentlichen Schlüssel. Den Pin setzt es, wenn es selbst einen Tresor anlegt oder wenn das Passwort dort zum ersten Mal einen Tresor öffnet. Öffnet ein Passwort später nur einen Tresor mit einem anderen Schlüssel, lehnt das Gerät ihn ab.

**Die Übergabe.** Das ersetzende Gerät signiert die Aussage "auf Schlüssel A folgt Schlüssel B" mit einem Schlüssel, den es aus A ableitet. Die Ableitung ist HKDF [6]. Signiert wird zweimal, mit Ed25519 [7] und mit ML-DSA-87 [23], und eine Übergabe gilt nur, wenn beide Signaturen stimmen. ML-DSA ist das vom NIST genormte Signaturverfahren, das auch einem Quantencomputer standhalten soll. Ed25519 bleibt daneben bestehen, weil es länger untersucht ist. Eine Übergabe belegt dadurch mehrere Kilobyte. Andere Geräte können sie auch gesperrt prüfen, denn dafür reicht der öffentliche Schlüssel im Pin. Der Pin wandert nur entlang gültiger Übergaben. Ein Gerät, das bei B angekommen ist, akzeptiert keine mit A signierte Übergabe mehr.

Auch der Besitzer des alten Schlüssels kann eine Übergabe von A signieren. Findet ein Gerät zwei verschiedene Nachfolger, wählt es keinen aus. Es bleibt gesperrt und bietet **Neues CardSafe übernehmen** an. Dasselbe Angebot erscheint, wenn es einen Tresor ohne Verbindung zum eigenen findet. Stimme nur zu, wenn du CardSafe selbst zurückgesetzt oder den Schlüssel selbst ersetzt hast. Gib danach nur das neue Passwort ein. Kennt ein Angreifer es nicht, lässt sich ein von ihm untergeschobener Tresor damit nicht öffnen.

Bricht der Vorgang ab, hat sich entweder nichts geändert, oder das nächste Entsperren bringt ihn zu Ende. Einträge gehen dabei nicht verloren, weil die App zuerst den alten Datenschlüssel unter dem neuen ablegt. Das ausschließende Gerät sperrt sich dabei nicht selbst aus. Es legt den neuen Tresorschlüssel als Erstes ab und behält den alten, bis der neue Schlüsseldatensatz gespeichert ist. Meldet der Schlüsselbund beim Speichern des neuen Datensatzes einen Fehler, verwirft das Gerät den neuen Tresorschlüssel erst, nachdem es geprüft hat, dass der Datensatz nicht im Schlüsselbund liegt. Es hat deshalb immer den Tresorschlüssel des Schlüsseldatensatzes, dem es folgt. Die Umschläge schreibt es vor dem Datensatz, damit ein Gerät, das den Datensatz sieht, seinen Umschlag vorfindet.

### Die Frist von 30 Tagen

Ein Gerät, das offline war, speichert vielleicht noch Einträge mit dem alten Schlüssel. Deine Geräte nehmen sie 30 Tage lang an und versiegeln sie mit dem neuen Schlüssel. Der Beginn der Frist ist authentifiziert und lässt sich nicht verschieben. Was später eintrifft, übergeht die App. Auch der Besitzer des alten Schlüssels kann diese Frist nutzen.

## Zwei Tresore in einem Schlüsselbund

Richtest du CardSafe auf einem zweiten Gerät neu ein, bevor der Tresor des ersten dort angekommen ist, oder während die Synchronisierung aus war, liegen danach zwei Tresore im selben iCloud-Schlüsselbund. Jeder hat seinen eigenen Datenschlüssel, seinen eigenen Tresorschlüssel und sein eigenes Passwort. Jedes Gerät liest nur die Einträge seines eigenen Tresors und übergeht die des anderen. Verloren ist dabei nichts.

**Erkennen.** Ein entsperrtes Gerät meldet in der Übersicht ein zweites CardSafe, wenn es einen Schlüsseldatensatz findet, der nicht sein eigener ist, den aus seiner Sicht nichts ersetzt hat und dessen Schlüssel es nicht lesen kann. Es prüft das jedes Mal, wenn es nach Neuigkeiten sucht. Die Meldung sagt nur, was das Gerät sieht: dass dort ein zweites CardSafe liegt, das es nicht lesen kann. Ob es von dir stammt, kann die App nicht prüfen, und das steht im ersten Absatz der Erklärung. Kennst du kein zweites CardSafe, blendest du den Hinweis mit **Kenne ich nicht** aus. Das merkt sich nur dieses Gerät, und gelöscht wird nichts.

**Welcher Tresor bleibt.** Aus zwei Tresoren wird einer, und welcher bleibt, steht fest: der, dessen Datenschlüssel die kleinere Kennung hat. Das hängt nicht davon ab, auf welchem Gerät du zusammenführst. Die App sagt dir vor der ersten Eingabe, ob das CardSafe von diesem Gerät bleibt oder das vom anderen, und damit, wessen Passwort und wessen Wiederherstellungsbogen danach gelten. Die feste Richtung hat einen Grund: Führst du auf beiden Geräten zusammen, bevor eines vom anderen gehört hat, schreiben beide dieselbe Übergabe, legen denselben Schlüssel ab und löschen denselben Schlüsseldatensatz. Nichts davon widerspricht dem anderen.

**Zusammenführen.** Du gibst auf einem der beiden Geräte den Tresorschlüssel und das Passwort des anderen Tresors ein. Damit öffnet das Gerät dessen Schlüsseldatensatz und hat beide Datenschlüssel. Danach geschieht in dieser Reihenfolge:

1. Das Gerät legt den Datenschlüssel des Tresors, der aufgeht, verschlüsselt unter dem Datenschlüssel des Tresors ab, der bleibt, so wie beim Ersetzen eines Schlüssels. Von da an lesen alle Geräte des bleibenden Tresors die Einträge des anderen.
2. Es signiert mit dem abgelegten Datenschlüssel eine Übergabe "auf diesen Schlüssel folgt der bleibende". Sie ist als Zusammenführung gekennzeichnet, die Kennzeichnung ist mitsigniert, und sie gilt nur von der größeren Kennung zur kleineren. Die Übergabe liegt in einem eigenen Eintrag im Schlüsselbund und nicht im Schlüsseldatensatz des bleibenden Tresors. Dieser Datensatz wird beim Zusammenführen gar nicht geschrieben. Ändert ein anderes Gerät zur selben Zeit das Passwort, geht deshalb weder das neue Passwort noch die Übergabe verloren.
3. Es löscht den Schlüsseldatensatz des Tresors, der aufgeht, und versiegelt dessen Einträge mit dem bleibenden Schlüssel.

Bleibt das CardSafe von diesem Gerät, ändert sich hier sonst nichts. Den Tresorschlüssel des anderen Tresors speichert das Gerät nicht. Bleibt das CardSafe vom anderen Gerät, wechselt dieses Gerät hinüber: Sein Pin wandert auf den bleibenden Schlüssel, es speichert den Tresorschlüssel, den du gerade eingegeben hast, vergisst seinen bisherigen, erneuert die Kopie für Face ID und schreibt seinen Gerätedatensatz unter dem bleibenden Schlüssel. Ab dann öffnet es mit dem Passwort des anderen Tresors.

**Der Wiederherstellungsbogen.** Nach dem Zusammenführen gilt nur der Bogen des Tresors, der bleibt. Bleibt das CardSafe von diesem Gerät und ist dessen Bogen noch nicht gesichert, führt die App nicht zusammen, sondern erst zum Bogen: Sonst gäbe es danach keinen gültigen mehr. Bleibt das andere, zählt dessen Bogen auf diesem Gerät als gesichert, weil du seine Wörter gerade eingegeben oder gescannt hast. Der Hinweis auf einen fehlenden Bogen bleibt in der Übersicht stehen, auch solange dort das zweite CardSafe gemeldet wird.

**Die Geräte des anderen Tresors.** Das zusammenführende Gerät trägt sie nicht als bekannt ein. Es zeigt sie in der Übersicht als Geräte, die mit dem anderen CardSafe dazugekommen sind, und du bestätigst sie oder schließt sie aus. Bis dahin bekommt keines von ihnen bei einem späteren Ausschluss den neuen Tresorschlüssel. Der Grund: Wer den Datenschlüssel des anderen Tresors hat, etwa ein Gerät, das dort ausgeschlossen wurde, kann dort einen Gerätedatensatz geschrieben haben.

**Das Gerät, dessen Tresor aufgegangen ist.** Es findet die Übergabe, sein Pin wandert auf den Schlüssel des bleibenden Tresors, und es sperrt sich. Der Sperrbildschirm sagt, dass sein CardSafe mit einem zweiten zusammengeführt wurde und dass das andere geblieben ist. Er fragt zuerst nach dem Tresorschlüssel des bleibenden Tresors und danach nach dessen Passwort. Sein bisheriger Wiederherstellungsbogen öffnet nichts mehr, sein bisheriges Passwort nur, wenn es dasselbe war. Der Sperrbildschirm und die Rückfrage hinter **Passwort vergessen?** sagen dort außerdem, dass Zurücksetzen das gemeinsame CardSafe mit allen Einträgen löscht und dass es mit Tresorschlüssel und Passwort des anderen CardSafe weitergeht. Dass ein Gerät durch eine Zusammenführung hierher gekommen ist, liest es nur aus Übergaben, deren Signatur es geprüft hat, und es bleibt dabei, auch wenn der bleibende Tresor später seinen Schlüssel ersetzt. Was das Gerät gespeichert hat, bevor es von der Zusammenführung erfuhr, übernehmen die Geräte des bleibenden Tresors innerhalb der [Frist von 30 Tagen](#die-frist-von-30-tagen).

**Falsche Eingaben.** Wörter, die kein Tresorschlüssel sind, die zum eigenen Tresor gehören oder zu keinem zweiten Tresor im Schlüsselbund, lehnt die App ab, bevor sie ein Passwort prüft. Ein falsches Passwort für den anderen Tresor zählt wie eines auf dem Sperrbildschirm, und mit dem fünften sperrt sich die App. Die Seite sagt das und nennt die Zahl der freien Fehlversuche. Diese Eingabe ist die einzige Stelle, an der jemand mit dem offenen Gerät und dem Bogen des anderen Tresors Passwörter für diesen ausprobieren könnte. Das richtige Passwort setzt den Zähler nicht zurück, denn es ist nicht das Passwort des offenen Tresors.

**Abbruch.** Bricht die Zusammenführung vor Schritt 1 ab, hat sich nichts geändert, und der Hinweis bleibt. Bricht sie nach Schritt 1 ab, lesen die Geräte des bleibenden Tresors die Einträge des anderen bereits, und das nächste Laden der Liste auf einem von ihnen holt den Rest nach, denn der andere Datenschlüssel liegt dann unter ihrem bereit. Ein zweiter Anlauf auf dem zusammenführenden Gerät führt zum selben Ergebnis. Wechselt das Gerät selbst hinüber und bricht es zwischen der Übergabe und dem Speichern des neuen Tresorschlüssels ab, folgt es beim nächsten Start der Übergabe wie jedes andere Gerät seines bisherigen Tresors und fragt nach den Wörtern.

**Ausschluss neben einem zweiten Tresor.** Schließt du ein Gerät als unbekannt aus, löscht die App alle Schlüsseldatensätze ihres eigenen Tresors bis auf den neuen. Den Datensatz eines zweiten, nicht zusammengeführten Tresors lässt sie stehen, ebenso dessen Umschläge und den Vermerk über dessen Bogen. Sie erkennt ihn daran, dass er mit einem anderen Tresorschlüssel verpackt ist als dem, den sie gerade ersetzt.

Haben beide Tresore dasselbe Passwort und hat ein Gerät beide Tresorschlüssel, öffnet das Passwort dort beide Schlüsseldatensätze. Hat der Schlüssel dieses Geräts die kleinere Kennung, führt es die Tresore ohne Nachfrage auf demselben Weg zusammen. Das andere Gerät sperrt sich dann und fragt nach dem Tresorschlüssel des bleibenden Tresors und nach dem Passwort, das dasselbe ist wie bisher. Hat der Schlüssel des Geräts die größere Kennung, liest es beide Tresore und führt nicht zusammen. Die Einträge des anderen Tresors lässt es unter dessen Schlüssel liegen, damit das andere Gerät sie weiter liest.

## Apple Watch

CardSafe hat eine App für die Apple Watch. Von sich aus ist sie ausgeschaltet und zeigt dann nur, wie du sie einschaltest. Dieser Teil ist neu. Er wurde einmal von Hand auf einem iPhone mit gekoppelter Watch ausprobiert, automatisch geprüft ist nur die Seite des iPhones.

### Was sich mit dem Einschalten ändert

Du schaltest die Watch in den Einstellungen der iPhone-App ein. Die App erklärt vorher, was das bedeutet, und verlangt das App-Passwort. Danach kannst du einzelne Karten und Notizen für die Watch freigeben. Eine Freigabe verlangt keine weitere Bestätigung: Wer die entsperrte App bedient, kann sie setzen. Was du nicht freigibst, erreicht die Watch nie.

Für freigegebene Einträge gilt ab dann ein anderer Schutz als für alle übrigen: Die Watch liest sie ohne App-Passwort und ohne Tresorschlüssel. Deshalb ist die Funktion von sich aus aus.

### Der Schlüssel der Watch

Beim Einschalten erzeugt die Watch ein Schlüsselpaar nach X-Wing [27][28]. Der private Teil liegt im Schlüsselbund der Watch mit der Zugriffsklasse `whenPasscodeSetThisDeviceOnly`. In dieser Klasse lässt sich laut Apple nur auf einem Gerät mit Code etwas speichern. Das System gibt den Inhalt nur bei entsperrtem Gerät heraus, er zieht auf kein anderes Gerät um, und er wird gelöscht, wenn der Code entfernt wird [29]. Hat die Watch keinen Code, entsteht kein Schlüssel, und die Funktion bleibt aus. Den öffentlichen Teil holt das iPhone über WatchConnectivity ab, die Verbindung zwischen einem iPhone und seiner gekoppelten Watch [30]. Dafür muss die App auf der Watch geöffnet sein.

### Kopien auf dem iPhone

Für jeden freigegebenen Eintrag legt das iPhone eine Kopie an und versiegelt sie mit HPKE [25] an den öffentlichen Schlüssel der Watch. Dazu kommt eine versiegelte Liste mit Kennung, Art und Titel der freigegebenen Einträge und den letzten vier Ziffern der Karten. In die Verschlüsselung sind der Zweck, die Kennung des Eintrags und der Fingerabdruck des Watch-Schlüssels eingebunden. Eine Kopie öffnet sich deshalb nur als der Eintrag, für den sie gemacht wurde. Das iPhone kann die Kopien nicht wieder öffnen. Von einer Karte enthält die Kopie Titel, Inhaber, Nummer, Ablaufdatum, Prüfziffer und PIN, von einer Notiz Titel und Inhalt.

Die Kopien, die Liste und der öffentliche Schlüssel der Watch liegen im Schlüsselbund des iPhones. Sie werden nicht synchronisiert und haben die Zugriffsklasse `afterFirstUnlockThisDeviceOnly`. Das System gibt sie heraus, sobald das iPhone nach einem Neustart einmal entsperrt wurde, und sie ziehen auf kein anderes Gerät um [31]. Das ist schwächer als `whenUnlocked` bei den übrigen Daten. Es ist nötig, weil die App die Kopien aus dem Hintergrund herausgibt, während das iPhone gesperrt ist.

Das iPhone erneuert eine Kopie, wenn du den Eintrag änderst, und löscht sie, wenn du ihn löschst oder die Freigabe zurücknimmst. Änderungen von anderen Geräten übernimmt es, sobald die App entsperrt ist und ihre Listen neu lädt.

### Lesen auf der Watch

Die Watch speichert keine Einträge. Öffnest du die App, fragt sie das iPhone nach der Liste, und wenn du einen Eintrag antippst, nach diesem Eintrag. Das System weckt dafür die App auf dem iPhone im Hintergrund [30]. Die App antwortet, ohne den Tresor zu öffnen: Sie reicht die versiegelten Bytes weiter. Vorher sieht sie nach, ob ein Ausschlussvermerk für dieses iPhone vorliegt, auch wenn das iPhone gesperrt ist. Kann sie das nicht lesen, gibt sie nichts heraus, und die Watch bittet dich, das iPhone zu entsperren. Das ist nach einem Neustart bis zum ersten Entsperren so, und bei gesperrtem iPhone auch dann, wenn eine ältere Version der App den Vermerk geschrieben hat. Die Watch öffnet die Bytes mit ihrem privaten Schlüssel, zeigt den Eintrag an und verwirft ihn, sobald die App nicht mehr im Vordergrund ist. Das ist sie auch dann nicht mehr, wenn du den Arm senkst. Die Prüfziffer, die PIN und der Inhalt einer Notiz erscheinen erst nach Antippen. Von der Kartennummer sind bis dahin nur die ersten und die letzten vier Ziffern zu sehen, bei Nummern mit weniger als zwölf Ziffern nur die letzten vier. Von Kartennummer, Prüfziffer und PIN ist immer höchstens eines aufgedeckt. Face ID oder ein Code wird dafür anders als auf dem iPhone nicht verlangt. Ist das iPhone nicht in Reichweite, zeigt die Watch nichts.

Jede Anfrage nennt den Fingerabdruck des Schlüssels, den die Watch hat. Passt er nicht zu dem Schlüssel, an den die Kopien versiegelt sind, löscht das iPhone alle Kopien und schaltet die Watch aus. Das passiert, wenn die App auf der Watch neu installiert wurde oder die Watch ihren Code und damit ihren Schlüssel verloren hat. Du schaltest die Watch dann neu ein.

### Ausschalten

Schaltest du die Watch aus, löscht das iPhone ihren öffentlichen Schlüssel, die Liste und alle Kopien. Welche Einträge freigegeben waren, merkt es sich nicht: Nach dem nächsten Einschalten ist nichts freigegeben. Die Watch löscht ihren Schlüssel, sobald sie das iPhone das nächste Mal fragt und erfährt, dass nichts mehr für sie da ist. Dasselbe geschieht, wenn du die App zurücksetzt, wenn ein anderes Gerät dieses iPhone ausschließt und wenn ein anderes Gerät den Datenschlüssel ersetzt oder den Tresor gelöscht hat. Dafür muss die App nicht entsperrt sein: Sie sieht bei jeder Frage der Watch nach. Was sie dann sieht, steht unter [Grenzen und offene Risiken](#grenzen-und-offene-risiken), Punkt 44.

## Grenzen und offene Risiken

**Apple-Account und Synchronisierung**

1. Jedes Gerät im Synchronisierungskreis kann die verschlüsselten Daten lesen, schreiben und löschen. Ein ausgeschlossenes Gerät kann den Tresor löschen oder Datensätze beschädigen und so deine Geräte aussperren. Entferne es aus deinem Apple-Account und ändere dort das Passwort. Ein eigenes Backup legt CardSafe nicht an.
2. Auch ein ausgeschlossenes Gerät erhält den neuen Schlüsseldatensatz und alle Umschläge. Ohne den neuen Tresorschlüssel kann es daran kein Passwort ausprobieren. Das gilt nur, solange keiner der Umschläge an einen Schlüssel geht, dessen privaten Teil sein Besitzer hat. Das Gerät, das es ausgeschlossen hat, stellt nie wieder einen Umschlag auf seine Kennung oder seinen öffentlichen Schlüssel aus. Ein anderes deiner Geräte tut das nur, wenn es den Ausschlussvermerk nie gesehen hat. Hat der Besitzer den Vermerk gelöscht und den Gerätedatensatz zurückgelegt, bevor dieses Gerät nachgesehen hat, und schließt du später von dort aus, bekommt das ausgeschlossene Gerät den neuen Tresorschlüssel. Siehe auch Punkt 20 und 21.

**Ausschluss**

3. Der Ausschluss wirkt nur nach vorn. Was das Gerät vorher lesen konnte, kennt sein Besitzer weiterhin. Waren Kartendaten darunter, lass die Karten sperren.
4. Der Vermerk, der ein ausgeschlossenes Gerät sperrt, ist weder verschlüsselt noch signiert. Die unveränderte App befolgt ihn, eine veränderte ignoriert ihn. Wer in den Schlüsselbund schreiben kann, kann ihn auch fälschen oder löschen.
5. Ein Gerät, das den Wechsel noch nicht gesehen hat, lässt sich täuschen. Ein Angreifer kann den alten Schlüsseldatensatz zurücklegen. Er kann auch eine falsche Übergabe signieren und die echte entfernen. Tippst du dort das alte Passwort ein, schreibt das Gerät Einträge, die der Angreifer lesen kann.
6. Dasselbe gilt für ein Gerät ohne Pin, etwa nach dem Zurücksetzen oder einer Neuinstallation. Es vertraut dem ersten Tresor, den das Passwort öffnet.
7. Der Besitzer des alten Schlüssels kann 30 Tage lang Einträge einschleusen und vorhandene überschreiben, und deine Geräte übernehmen sie. Wann die Frist endet, bestimmt die Uhr des jeweiligen Geräts.
8. Ersetzen zwei Geräte den Schlüssel gleichzeitig, kann sich der Tresor spalten. Jedes akzeptiert dann nur seinen eigenen Schlüssel, und du musst dich für einen entscheiden. Einträge, die nur mit dem anderen versiegelt sind, bleiben unter Umständen unlesbar.

**Integrität**

9. CardSafe bemerkt nicht, wenn ein Eintrag gelöscht oder durch eine ältere Fassung seiner selbst ersetzt wurde.
10. Die App liest die Iterationszahl aus dem Schlüsseldatensatz, bevor sie deren Echtheit prüfen kann. Ein manipulierter Datensatz mit einem extremen Wert kann das Entsperren stark verzögern oder die App abstürzen lassen.

**Passwort und Gerät**

11. Alles beruht auf dem App-Passwort, dem Apple-Account und dem Gerätecode.
12. Eine gewöhnliche Passwortänderung ersetzt den Datenschlüssel nicht. Kennt womöglich jemand dein Passwort, schließe stattdessen das Gerät als unbekannt aus.
13. Wer dein entsperrtes Gerät und seinen Code hat, kann den Tresor ohne das App-Passwort löschen. iOS bietet manchmal an, ein neues App-Passwort in Apples Passwörter-App zu sichern. Nimmst du das an, kann er es dort nachlesen und auch die Einträge öffnen. CardSafe schaltet dieses Angebot nicht ab.

**Tresorschlüssel**

14. Der Tresorschlüssel wird nur ersetzt, wenn du ein unbekanntes Gerät ausschließt. Bis dahin kennt ihn jedes Gerät, auf dem dein CardSafe geöffnet war, ebenso jeder, der den QR-Code fotografiert oder den Bogen kopiert hat. Gegen diese hilft bis dahin nur das App-Passwort.
15. Ohne ein Gerät mit dem Tresorschlüssel und ohne Wiederherstellungsbogen lässt sich der Tresor nicht mehr öffnen, auch nicht mit dem richtigen Passwort und allen Daten aus iCloud. Eine Wiederherstellung auf einem anderen Gerät aus einem Backup bringt den Tresorschlüssel nicht mit [13].
16. Der Tresorschlüssel liegt im Schlüsselbund des Geräts, ohne dass CardSafe ihn zusätzlich verschlüsselt. Wer den Schlüsselbund eines entsperrten Geräts auslesen kann, hat ihn. Auf dem Bogen steht er im Klartext. Kopierst du die Wörter, liegen sie bis zu 60 Sekunden in der Zwischenablage dieses Geräts.
17. Zwei Geräte, die jeweils einen eigenen Tresor angelegt haben, haben verschiedene Tresorschlüssel. Dasselbe Passwort führt sie nicht zusammen. Sie bleiben getrennt, bis du sie auf einem der beiden von Hand zusammenführst. Siehe [Zwei Tresore in einem Schlüsselbund](#zwei-tresore-in-einem-schlüsselbund) und die Punkte 29 bis 39.
18. Die Kennung des Tresorschlüssels im Schlüsseldatensatz liest die App, bevor sie deren Echtheit prüfen kann. Wer sie verändert, bringt ein Gerät dazu, nach dem Tresorschlüssel zu fragen, obwohl es ihn hat. Auch Face ID öffnet den Tresor auf diesem Gerät dann nicht. Lesen kann er dadurch nichts.

19. Dass der Wiederherstellungsbogen gesichert ist, steht ungeschützt im synchronisierten Schlüsselbund. Wer dort schreiben kann, kann den Vermerk fälschen. Dann fehlt nach einem Ausschluss die Erinnerung an den neuen Bogen, mehr folgt daraus nicht. Die Pflicht, den Bogen eines neu angelegten Tresors zu sichern, hebt nur die Abfrage auf, die auf dem anlegenden Gerät bestanden wurde. Ein Gerät, das die Wörter bekommen hat, nimmt den Bogen ohne Prüfung als vorhanden an.

**Neuer Tresorschlüssel nach einem Ausschluss**

20. Welche Geräte den neuen Tresorschlüssel bekommen, hängt davon ab, welche du auf dem ausschließenden Gerät bestätigt hast. Die App zeigt dir dafür nur Namen, Art und Zeitpunkt, und nichts davon ist gegen den Besitzer des alten Datenschlüssels geschützt. Legt er vor dem Ausschluss einen Gerätedatensatz mit eigenem Schlüssel an und du bestätigst ihn, bekommt er den neuen Tresorschlüssel. Dasselbe gilt, wenn er seinen Schlüssel in den Datensatz eines Geräts setzt, das du erst danach bestätigst. Einen Vergleich von Fingerabdrücken zwischen zwei Geräten bietet die App nicht. Bestätige nur Geräte, die du gerade selbst hinzugefügt hast, und sieh dir vor dem Ausschluss die Liste der Geräte an, die dabeibleiben.
21. Ein Gerät, das dem Tresor neu beitritt, übernimmt die Geräte, die es dort vorfindet, ohne Nachfrage als bekannt. Schließt du später von diesem Gerät aus, bekommt auch ein Datensatz einen Umschlag, den jemand vor dem Beitritt eingeschleust hat. Auf deinen älteren Geräten wäre er als neues Gerät gemeldet worden. Ein Datensatz, zu dessen Kennung ein Ausschlussvermerk vorliegt, gilt dabei nicht als bekannt.
22. Ein Gerät, das das ausschließende nicht kennt, braucht die 24 Wörter des neuen Tresorschlüssels. Dasselbe gilt, wenn sein Umschlag gelöscht oder beschädigt wurde, bevor es den Tresor mit dem neuen Passwort geöffnet hat, und wenn es seinen privaten Schlüssel verloren hat.
23. Schlägt ein zweiter Ausschluss fehl, nachdem die Umschläge geschrieben sind und bevor der neue Schlüsseldatensatz gespeichert ist, hat er die Umschläge des ersten überschrieben. Ein Gerät, das den ersten noch nicht nachvollzogen hat, braucht dann die Wörter.
24. Findet ein Gerät zwei Nachfolger für seinen Schlüssel und du übernimmst das neue CardSafe, nimmt es einen Umschlag für jeden vorgefundenen Schlüsseldatensatz an. Welcher Tresor sich öffnet, entscheidet dann wie bei einem neuen Gerät allein das Passwort.
25. Der private Schlüssel des Geräts liegt im Schlüsselbund, ohne dass CardSafe ihn zusätzlich verschlüsselt. Wer ihn und die Umschläge hat, hat den Tresorschlüssel.
26. X-Wing ist als Internet-Draft beschrieben und keine verabschiedete Norm [27]. CardSafe verwendet die Fassung, die CryptoKit mitbringt [28].
27. Ein Datensatz mit dem öffentlichen Schlüssel eines ausgeschlossenen Geräts gilt auf dem ausschließenden Gerät als ausgeschlossen. Öffentliche Schlüssel kann der Besitzer des alten Datenschlüssels lesen. Setzt er den öffentlichen Schlüssel eines deiner Geräte in einen eigenen Datensatz und schließt du diesen aus, gilt dort auch dein Gerät als ausgeschlossen. Es bekommt keinen Umschlag und lässt sich nicht bestätigen. Um es zurückzuholen, schließt du es dort als ausgedient aus und gibst auf ihm das Passwort ein. Es trägt sich dann mit einem neuen Schlüsselpaar ein.
28. Die Liste der ausgeschlossenen Geräte liegt in den Einstellungen der App auf dem Gerät, nicht in einem Schlüsselbund. Sie geht verloren, wenn die App gelöscht oder zurückgesetzt wird. Danach richtet sich das Gerät allein nach den Ausschlussvermerken.

**Zwei Tresore zusammenführen**

29. Der Hinweis auf ein zweites CardSafe beruht auf einem Schlüsseldatensatz, dessen Echtheit die App nicht prüfen kann. Wer in den Schlüsselbund schreiben kann, kann einen ablegen. Mehr als den Hinweis löst er nicht aus: Übernommen wird ein Tresor erst, wenn du seinen Tresorschlüssel und sein Passwort eingibst. Gib beides nur für einen Tresor ein, den du selbst eingerichtet hast. Sonst stehen danach fremde Einträge zwischen deinen.
30. Führen beide Geräte zusammen, bevor eines vom anderen gehört hat, schreiben sie dasselbe, und es bleibt der Tresor mit der kleineren Schlüsselkennung. Die Tests stellen das mit vier Regeln nach, nach denen ein Schlüsselbund widersprüchliche Schreibvorgänge auflösen könnte: Der spätere gewinnt, der frühere gewinnt, Löschen gewinnt, Ändern gewinnt. Wie der iCloud-Schlüsselbund solche Konflikte tatsächlich auflöst, wurde nicht getestet, und zwei echte Geräte hat diese Fassung nicht zusammengeführt.
31. Zurücksetzen löscht alles, was CardSafe im Schlüsselbund hat, also beide Tresore und nach der Zusammenführung den gemeinsamen. In den Einstellungen sagt die App das vor dem Löschen, solange sie den zweiten Tresor erkennt. Auf dem Sperrbildschirm sagt sie es, wenn der Tresor des Geräts in einem anderen aufgegangen ist. Ein gesperrtes Gerät, neben dessen Tresor ein zweiter liegt, der nicht zusammengeführt wurde, erkennt ihn nicht: Dort nennt **Passwort vergessen?** den zweiten Tresor nicht und löscht ihn trotzdem.
32. Die Zusammenführung ersetzt nichts. Passwort, Datenschlüssel und Tresorschlüssel des bleibenden Tresors bleiben, wie sie sind. Für den Datenschlüssel des Tresors, der aufgegangen ist, gilt Punkt 7: Wer ihn hat, kann 30 Tage lang Einträge einschleusen.
33. Jedes Gerät des Tresors, der aufgegangen ist, braucht danach die 24 Wörter und das Passwort des bleibenden Tresors. Einen Umschlag bekommt es nicht. Das gilt auch für weitere Geräte, wenn das zusammenführende Gerät selbst hinübergewechselt ist.
34. **Kenne ich nicht** blendet den Hinweis nur auf diesem Gerät aus, und nur, bis die App dort zurückgesetzt wird. Der zweite Tresor bleibt im Schlüsselbund.
35. Ist die Synchronisierung auf dem zusammenführenden Gerät aus, erfährt das andere Gerät nichts von der Zusammenführung. Was geschieht, wenn sie später wieder eingeschaltet wird, wurde nicht getestet.
36. Nur das zusammenführende Gerät weiß, welche Geräte mit dem anderen Tresor dazugekommen sind, und zeigt sie mit dem passenden Hinweis. Ein weiteres Gerät des bleibenden Tresors zeigt sie als neue Geräte mit dem Satz, dort sei dein Passwort eingegeben worden. Für ein Gerät, das noch nicht herübergekommen ist, stimmt dieser Satz nicht. Bestätigen oder ausschließen kannst du es dort trotzdem, und einen neuen Tresorschlüssel bekommt es auch von dort erst nach der Bestätigung.
37. Ein Ausschluss lässt einen zweiten Tresor nur stehen, wenn dessen Schlüsseldatensatz mit einem anderen Tresorschlüssel verpackt ist als dem, der ersetzt wird. Das ausgeschlossene Gerät ist nur aus dem Tresor ausgeschlossen, in dem du es ausschließt. Hatte es auch den zweiten geöffnet, öffnet es ihn weiter.
38. Haben beide Tresore dasselbe Passwort und hat das Gerät mit der größeren Schlüsselkennung beide Tresorschlüssel, führt es nicht von selbst zusammen. Es liest die Einträge beider Tresore, lässt die des anderen aber unter dessen Schlüssel liegen und meldet kein zweites CardSafe. Der Hinweis und das Zusammenführen stehen dann nur auf dem anderen Gerät.
39. Ob die App die Zusammenführung vor dem Bogen des bleibenden Tresors zurückhält, hängt an dem, was das zusammenführende Gerät über diesen Bogen weiß. Wechselt es selbst hinüber, zählt die Eingabe der Wörter. Ob du den Bogen des bleibenden Tresors wirklich noch hast, kann es nicht prüfen.

**Apple Watch**

40. Freigegebene Einträge hängen weder am App-Passwort noch am Tresorschlüssel. Wer deine entsperrte Watch trägt und dein iPhone in Reichweite hat, kann sie lesen. Das iPhone muss dafür nicht entsperrt und die App nicht geöffnet sein.
41. Ob sich die Watch sperrt, wenn du sie ablegst, hängt an ihrer Handgelenkerkennung. Ist die ausgeschaltet, bleibt eine einmal entsperrte Watch entsperrt. CardSafe prüft diese Einstellung nicht.
42. Der private Schlüssel der Watch liegt in ihrem Schlüsselbund, ohne dass CardSafe ihn zusätzlich verschlüsselt. Wer ihn und die Kopien aus dem Schlüsselbund des iPhones hat, liest die freigegebenen Einträge. Wer nur den Schlüsselbund des iPhones lesen kann, sieht die Kennungen und die Zahl der freigegebenen Einträge.
43. Das iPhone prüft nicht selbst, von wem es den öffentlichen Schlüssel annimmt und wem es die Kopien schickt. Es verlässt sich darauf, dass WatchConnectivity nur die CardSafe-App auf der gekoppelten Watch erreicht. Einen Vergleich von Fingerabdrücken gibt es nicht.
44. Hat ein anderes Gerät einen freigegebenen Eintrag geändert oder gelöscht, zeigt die Watch die alte Fassung, bis die App auf dem iPhone entsperrt wurde und ihre Listen neu geladen hat. Einen Ausschluss sieht das iPhone erst, wenn iCloud ihm den Vermerk zugestellt hat. Dass ein anderes Gerät den Datenschlüssel ersetzt hat, sieht es nur, während es selbst entsperrt ist, weil die Schlüsseldatensätze die Klasse `whenUnlocked` haben. Bis dahin liest die Watch weiter.
45. Die App auf der Watch und die Verbindung zwischen Watch und iPhone wurden nur einmal von Hand auf echten Geräten ausprobiert und haben keine automatischen Tests, siehe [Wie getestet wurde](#wie-getestet-wurde).

**Prüfung**

46. Eine externe Prüfung gab es nicht. Das Übergabeprotokoll und die Verteilung des Tresorschlüssels wurden für diese App entworfen und nicht formal analysiert.

## Wie getestet wurde

Das Projekt hat 261 Unit-Tests und 58 Tests der Oberfläche. Für dieses Papier liefen alle auf einem iPhone-Simulator mit Xcode 27.3 und waren erfolgreich.

40 der Unit-Tests befassen sich mit dem Tresorschlüssel. Sie prüfen unter anderem, dass ein zweites Gerät ohne ihn mit keinem Passwort etwas öffnet, dass Schlüsseldatensatz und richtiges Passwort ohne ihn keinen Datenschlüssel ergeben und dass die Wörter die von BIP-39 veröffentlichten Beispiele wiedergeben. Sie prüfen auch, dass ein Gerät den Tresorschlüssel eines früheren Tresors behält, wenn es einen zweiten bekommt, dass ein gefälschter Vermerk im synchronisierten Schlüsselbund die Pflicht zum Bogen eines neuen Tresors nicht aufhebt und dass Face ID nichts öffnet, solange der Tresorschlüssel auf dem Gerät fehlt. Sieben davon befassen sich mit dem Ersetzen eines vergessenen Passworts: Ohne biometrischen Treffer, mit fremden Wörtern oder mit einer veralteten Kopie des Datenschlüssels bleibt das alte.

36 der Unit-Tests befassen sich mit dem Ersetzen des Schlüssels. Viele davon stellen einen Angreifer nach, der das alte Passwort und den alten Datenschlüssel hat und gespeicherte Daten beliebig verändert. Zehn festgelegte Angriffsfolgen prüfen, dass er nichts lesen kann, was ein Gerät mit dem neuen Schlüssel speichert. Jede läuft zweimal, einmal davon mit einem Angreifer, der zusätzlich den neuen Tresorschlüssel kennt. Zu den Zügen gehört, Umschläge einzuschleusen und zu löschen. Andere Tests brechen den Wechsel an vier Stellen ab und prüfen, dass kein Eintrag verloren geht.

18 der Unit-Tests befassen sich mit dem Ersetzen des Tresorschlüssels. Jedes Gerät hat darin seinen eigenen Tresorschlüssel-Speicher und sein eigenes Schlüsselpaar. Ein Test gibt dem ausgeschlossenen Gerät das neue Passwort und prüft, dass es weder einen Schlüsseldatensatz noch einen Umschlag öffnet. Derselbe Test schlägt fehl, wenn man den Code so ändert, dass der Tresorschlüssel beim Ausschluss gleich bleibt. Weitere Tests prüfen, dass ein bestätigtes Gerät ohne die Wörter folgt, dass ein gefälschter Gerätedatensatz und ein vertauschter öffentlicher Schlüssel keinen Umschlag bekommen und dass ein beschädigter, ein fremder und ein älterer Umschlag kein Gerät irgendwohin führen. Ein Test legt den Datensatz eines ausgeschlossenen Geräts zurück, löscht dessen Ausschlussvermerk und prüft, dass ein zweiter Ausschluss diesem Gerät nichts schickt. Er schlägt fehl, wenn das ausschließende Gerät vergisst, wen es ausgeschlossen hat. Weitere Tests prüfen, dass sich ein solcher Datensatz nicht bestätigen lässt, dass ein Gerät einen Ausschluss behält, den es auf einem anderen Gerät gesehen hat, und dass ein ausgeschlossenes Gerät mit einem neuen Schlüsselpaar zurückkommt. Ein Test bricht den Ausschluss nach jedem einzelnen Schreibvorgang ab, im Schlüsselbund und in den Einstellungen der App, und prüft, dass das Gerät danach mit dem alten oder dem neuen Passwort öffnet. Ein weiterer lässt jeden Schreibvorgang im Schlüsselbund gelingen und danach einen Fehler melden und prüft dasselbe. Zwei Tests lassen einen Umschlag eintreffen oder verschwinden, während das Passwort geprüft wird. Einer begleitet ein Gerät, nachdem du das neue CardSafe übernommen hast, und prüft, dass ein untergeschobener Tresor samt Umschlag sich nicht mit einem Passwort öffnet, das sein Urheber nicht kennt. Drei weitere Tests prüfen, wann ein Gerät ein neues Schlüsselpaar erzeugt, und einer prüft das Fenster, das die App im App-Umschalter verdeckt.

32 der Unit-Tests befassen sich mit zwei getrennt eingerichteten Tresoren. Jedes der beiden Geräte hat darin seinen eigenen Tresorschlüssel, sein eigenes Passwort, sein eigenes Schlüsselpaar und seinen eigenen Zähler für Fehlversuche. Die Tests prüfen, dass beide Geräte den zweiten Tresor melden und denselben als den bleibenden nennen, dass **Kenne ich nicht** nichts löscht und einen Neustart übersteht und dass falsche Wörter und ein falsches Passwort nichts verändern. Ein Test führt einmal vom einen und einmal vom anderen Gerät aus zusammen und prüft, dass beide Male derselbe Tresor bleibt und das Gerät, das hinüberwechselt, danach nur noch mit dessen Passwort öffnet. Ein Test lässt beide Geräte zusammenführen, bevor eines vom anderen gehört hat, in beiden Reihenfolgen und unter jeder der vier Konfliktregeln aus Punkt 30, und prüft, dass danach beide Geräte denselben Tresor mit allen Einträgen öffnen. Mit der früheren Fassung, in der der Tresor des zusammenführenden Geräts blieb, schlägt er in allen Fällen fehl. Ein Test ändert auf einem Gerät das Passwort, während ein anderes mit dem alten Stand zusammenführt, wieder unter allen vier Regeln, und prüft, dass danach nur das neue Passwort öffnet und die Übergabe weiter gilt. Ein Test schließt neben einem zweiten Tresor ein Gerät als unbekannt aus und prüft, dass der zweite Tresor sich danach öffnet und zusammenführen lässt. Auch er schlägt mit der früheren Fassung fehl. Ein Test bricht die Zusammenführung an drei Stellen und in beiden Richtungen ab und prüft, dass die Einträge beider Tresore lesbar bleiben und das nächste Laden oder ein zweiter Anlauf zum selben Ergebnis führt. Weitere Tests prüfen, dass die Geräte des anderen Tresors nicht als bekannt gelten und vor der Bestätigung keinen Umschlag bekommen, dass ohne gesicherten Bogen des bleibenden Tresors nicht zusammengeführt wird, dass zwei Übergaben, die aufeinander zeigen, beide Geräte beim Tresor mit der kleineren Kennung lassen, dass eine gefälschte Übergabe den Sperrbildschirm nicht von einer Zusammenführung sprechen lässt und dass ein Gerät dabei bleibt, wenn der bleibende Tresor später seinen Schlüssel ersetzt. Die übrigen begleiten das Gerät, dessen Tresor aufgegangen ist: Es sperrt sich, zählt ohne den Tresorschlüssel keinen Fehlversuch, öffnet mit Tresorschlüssel und Passwort des bleibenden Tresors und sieht die Einträge beider.

Fünf Tests der Oberfläche gehen den Hinweis, die Erklärung mit der Angabe, welches CardSafe bleibt, die Eingabe mit je einem falschen Versuch und die Abschlussseite durch, einmal für jede Richtung. Sie bestätigen das Gerät, das mit dem anderen Tresor dazugekommen ist, blenden den Hinweis aus und prüfen ihn nach einem Neustart, folgen dem Sperrbildschirm des Geräts, dessen Tresor aufgegangen ist, und lesen dort die Rückfrage hinter **Passwort vergessen?**. Der Fall, in dem die App zuerst zum Wiederherstellungsbogen führt, hat keinen Test der Oberfläche.

28 der Unit-Tests befassen sich mit der Apple Watch. Die Watch ist darin der Code, der auch auf der Uhr läuft, mit einem Schlüsselspeicher im Arbeitsspeicher. Beide Seiten tauschen ihre Nachrichten in derselben Kodierung aus wie zwei Geräte. Ein Test prüft, dass nur ein freigegebener Eintrag eine Kopie bekommt, dass ein anderer Schlüssel sie nicht öffnet und dass die Watch sie liest, während der Tresor gesperrt ist. Derselbe Test schlägt fehl, wenn man den Code so ändert, dass auch nicht freigegebene Einträge eine Kopie bekommen. Weitere Tests prüfen, dass die Watch von sich aus aus ist, dass das Einschalten das App-Passwort verlangt, dass die PIN nur versiegelt in der Kopie steht, dass die Watch die Mitte der Kartennummer verdeckt und nur eines der verdeckten Felder aufdeckt und dass Ändern, Löschen und Zurücknehmen der Freigabe die Kopie erneuern oder entfernen. Sie prüfen auch, dass Ausschalten, Zurücksetzen und ein Ausschluss alle Kopien löschen, dass ein anderer oder verlorener Schlüssel der Watch sie ebenfalls löscht und dass die Watch eine Kopie ablehnt, die als anderer Eintrag, als Liste, an einen anderen Schlüssel oder für einen anderen Fingerabdruck versiegelt wurde. Weitere Tests prüfen, dass ein ersetzter Datenschlüssel und ein gelöschter Tresor die Watch auch bei gesperrtem Tresor ausschalten, dass sie nichts bekommt, solange sich der Ausschluss nicht lesen lässt, und dass das Einschalten abbricht, wenn der Tresor währenddessen gesperrt, gelöscht oder ausgeschlossen wird. Ein Test der Oberfläche prüft, dass der Schalter aus ist und das Einschalten über die Erklärung und das App-Passwort führt.

Diese Lücken bleiben:

- Die App für die Watch hat keine automatischen Tests. Ein früherer Stand wurde einmal von Hand auf einem iPhone mit gekoppelter Watch ausprobiert: Einschalten, Freigeben und Anzeigen eines Eintrags gingen. Nicht gezielt geprüft sind das Wecken der iPhone-App im Hintergrund, die Prüfung auf einen Code der Watch, das Ausschalten und der Ausschluss. Die Anzeige der PIN und die abgedeckte Kartennummer kamen danach dazu und liefen nur in einem Simulator der Watch.
- Wie sich die App auf einem gesperrten oder gerade neu gestarteten iPhone verhält, wurde auf keinem echten Gerät geprüft. Ein Simulator sperrt seinen Schlüsselbund nicht. Die Tests stellen einen nicht lesbaren Schlüsselbund nach.
- Kein automatischer Test gleicht zwei echte Geräte über iCloud ab. Die Tests bilden mehrere Geräte auf einem gemeinsamen Schlüsselbund nach, ohne die Verzögerungen und Konflikte von iCloud.
- Der Simulator setzt den biometrischen Schutz der Schlüsselkopie nicht durch.
- Das Scannen des QR-Codes mit der Kamera wurde nicht getestet. Der Simulator hat keine Kamera, die Tests tippen die Wörter ein.
- Kein automatischer Test deckt VoiceOver, große Schrift oder reduzierte Bewegung ab.
- Die Unit-Tests für den Tresor rechnen aus Zeitgründen mit 10 PBKDF2-Iterationen.
- Die Tests der Oberfläche laufen aus Zeitgründen ohne Animationen. Die meisten gehen nicht durch die Einrichtung: Für sie legt die App den Tresor beim Start selbst an, auf demselben Weg wie die Einrichtung. Die Seiten der Einrichtung benutzen nur die Tests, die sie prüfen.

## Quellen

Die Quellen 1 bis 23 wurden am 24. Dezember 2026 geöffnet und geprüft, Quelle 24 am 27. Dezember 2026, die Quellen 25 bis 28 am 28. Dezember 2026. Die Quellen 29 bis 31 wurden am 28. Dezember 2026 in der Dokumentation gelesen, die Xcode 27.3 mitbringt.

1. NIST, SP 800-38D, *Recommendation for Block Cipher Modes of Operation: Galois/Counter Mode (GCM) and GMAC*, 2007. <https://csrc.nist.gov/pubs/sp/800/38/d/final>
2. NIST, SP 800-132, *Recommendation for Password-Based Key Derivation, Part 1: Storage Applications*, 2010. <https://csrc.nist.gov/pubs/sp/800/132/final>
3. IETF, RFC 8018, *PKCS #5: Password-Based Cryptography Specification Version 2.1*, 2017. <https://www.rfc-editor.org/rfc/rfc8018.html>
4. OWASP, *Password Storage Cheat Sheet*. <https://cheatsheetseries.owasp.org/cheatsheets/Password_Storage_Cheat_Sheet.html>
5. NIST, SP 800-63B-4, *Digital Identity Guidelines: Authentication and Authenticator Management*, 2025. <https://pages.nist.gov/800-63-4/sp800-63b.html>
6. IETF, RFC 5869, *HMAC-based Extract-and-Expand Key Derivation Function (HKDF)*, 2010. <https://www.rfc-editor.org/rfc/rfc5869.html>
7. IRTF, RFC 8032, *Edwards-Curve Digital Signature Algorithm (EdDSA)*, 2017. <https://www.rfc-editor.org/rfc/rfc8032.html>
8. Apple Developer Documentation, CryptoKit, *AES.GCM seal(_:using:nonce:authenticating:)*. <https://developer.apple.com/documentation/cryptokit/aes/gcm/seal(_:using:nonce:authenticating:)>
9. Apple Developer Documentation, CryptoKit, *SymmetricKey init(size:)*. <https://developer.apple.com/documentation/cryptokit/symmetrickey/init(size:)>
10. Apple Developer Documentation, Swift, *SystemRandomNumberGenerator*. <https://developer.apple.com/documentation/swift/systemrandomnumbergenerator>
11. Apple Platform Security, *Keychain data protection*, 2024. <https://support.apple.com/guide/security/keychain-data-protection-secb0694df1a/web>
12. Apple Developer Documentation, Security, *kSecAttrAccessibleWhenUnlocked*. <https://developer.apple.com/documentation/security/ksecattraccessiblewhenunlocked>
13. Apple Developer Documentation, Security, *kSecAttrAccessibleWhenUnlockedThisDeviceOnly*. <https://developer.apple.com/documentation/security/ksecattraccessiblewhenunlockedthisdeviceonly>
14. Apple Developer Documentation, Security, *kSecAttrSynchronizable*. <https://developer.apple.com/documentation/security/ksecattrsynchronizable>
15. Apple Developer Documentation, Security, *SecAccessControlCreateFlags.biometryCurrentSet*. <https://developer.apple.com/documentation/security/secaccesscontrolcreateflags/biometrycurrentset>
16. Apple Platform Security, *Optic ID, Face ID, Touch ID, passcodes, and passwords*, 2024. <https://support.apple.com/guide/security/sec9479035f1/web>
17. Apple Developer Documentation, LocalAuthentication, *LAPolicy.deviceOwnerAuthentication*. <https://developer.apple.com/documentation/localauthentication/lapolicy/deviceownerauthentication>
18. Apple Developer Documentation, Kernel, *mach_continuous_time*. <https://developer.apple.com/documentation/kernel/1646199-mach_continuous_time>
19. Apple Platform Security, *iCloud Keychain security overview*, 2024. <https://support.apple.com/guide/security/icloud-keychain-security-overview-sec1c89c6f3b/web>
20. Apple Platform Security, *Secure keychain syncing*, 2024. <https://support.apple.com/guide/security/secure-keychain-syncing-sec0a319b35f/web>
21. Apple Platform Security, *Secure iCloud Keychain recovery*, 2022. <https://support.apple.com/guide/security/secure-icloud-keychain-recovery-secdeb202947/web>
22. Apple Platform Security, *Escrow security for iCloud Keychain*, 2024. <https://support.apple.com/guide/security/escrow-security-for-icloud-keychain-sec3e341e75d/web>
23. NIST, *FIPS 204: Module-Lattice-Based Digital Signature Standard*, 2024. <https://csrc.nist.gov/pubs/fips/204/final>
24. Bitcoin Improvement Proposals, BIP-39, englische Wortliste. <https://raw.githubusercontent.com/bitcoin/bips/master/bip-0039/english.txt>
25. IRTF, RFC 9180, *Hybrid Public Key Encryption*, 2022. <https://www.rfc-editor.org/rfc/rfc9180.html>
26. NIST, *FIPS 203: Module-Lattice-Based Key-Encapsulation Mechanism Standard*, 2024. <https://csrc.nist.gov/pubs/fips/203/final>
27. IRTF, Internet-Draft draft-connolly-cfrg-xwing-kem, *X-Wing: general-purpose hybrid post-quantum KEM*, Fassung 11, 2026. <https://datatracker.ietf.org/doc/draft-connolly-cfrg-xwing-kem/>
28. Apple Developer Documentation, CryptoKit, *XWingMLKEM768X25519*. <https://developer.apple.com/documentation/cryptokit/xwingmlkem768x25519>
29. Apple Developer Documentation, Security, *kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly*. <https://developer.apple.com/documentation/security/ksecattraccessiblewhenpasscodesetthisdeviceonly>
30. Apple Developer Documentation, WatchConnectivity, *WCSession sendMessage(_:replyHandler:errorHandler:)*. <https://developer.apple.com/documentation/watchconnectivity/wcsession/sendmessage(_:replyhandler:errorhandler:)>
31. Apple Developer Documentation, Security, *kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly*. <https://developer.apple.com/documentation/security/ksecattraccessibleafterfirstunlockthisdeviceonly>
