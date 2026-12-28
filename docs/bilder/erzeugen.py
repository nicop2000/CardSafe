import html, sys, os

OUT = sys.argv[1]
SANS = '-apple-system, BlinkMacSystemFont, Segoe UI, Helvetica, Arial, sans-serif'
MONO = 'ui-monospace, SFMono-Regular, Menlo, Consolas, monospace'
INK, MUTED, LINE = '#1f2328', '#57606a', '#d0d7de'
COL = {
    'orange': ('#bc4c00', '#fff1e5'),
    'blue': ('#0969da', '#ddf4ff'),
    'purple': ('#8250df', '#fbefff'),
    'green': ('#1a7f37', '#dafbe1'),
    'teal': ('#0a7b83', '#dff7f8'),
    'grey': ('#6e7781', '#f6f8fa'),
    'red': ('#cf222e', '#ffebe9'),
    'white': (INK, '#ffffff'),
}


class Svg:
    def __init__(self, w, h, label):
        self.w, self.h, self.out = w, h, []
        self.label = label

    def rect(self, x, y, w, h, color='grey', rx=8, sw=1.5, dash=False, fill=None, stroke=None):
        s, f = COL[color]
        d = ' stroke-dasharray="6 4"' if dash else ''
        self.out.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}" fill="{fill or f}" stroke="{stroke or s}" stroke-width="{sw}"{d}/>')

    def t(self, x, y, s, size=14, bold=False, mono=False, fill=INK, anchor='start', strike=False):
        a = f' font-family="{MONO}"' if mono else ''
        b = ' font-weight="600"' if bold else ''
        k = ' text-decoration="line-through"' if strike else ''
        self.out.append(f'<text x="{x}" y="{y}" font-size="{size}"{a}{b}{k} fill="{fill}" text-anchor="{anchor}">{html.escape(s)}</text>')

    def arrow(self, pts, color=INK):
        p = ' '.join(f'{x},{y}' for x, y in pts)
        self.out.append(f'<polyline points="{p}" fill="none" stroke="{color}" stroke-width="1.6" marker-end="url(#a)"/>')

    def box(self, x, y, w, h, color, lines, rx=8, center=False, dash=False):
        """lines: list of (text, kind) with kind in b (bold), m (mono), s (small muted), n (normal), x (mono struck)."""
        self.rect(x, y, w, h, color, rx=rx, dash=dash)
        step = 19
        ty = y + (h - step * (len(lines) - 1)) / 2 + 5
        for text, kind in lines:
            tx, anchor = (x + w / 2, 'middle') if center else (x + 14, 'start')
            if kind == 'b':
                self.t(tx, ty, text, 14, bold=True, anchor=anchor)
            elif kind == 'm':
                self.t(tx, ty, text, 12.5, mono=True, anchor=anchor)
            elif kind == 'x':
                self.t(tx, ty, text, 12.5, mono=True, anchor=anchor, strike=True)
            elif kind == 's':
                self.t(tx, ty, text, 12.5, fill=MUTED, anchor=anchor)
            else:
                self.t(tx, ty, text, 13, anchor=anchor)
            ty += step

    def pill(self, x, y, w, color, text):
        s, f = COL[color]
        self.out.append(f'<rect x="{x}" y="{y}" width="{w}" height="22" rx="11" fill="{f}" stroke="{s}" stroke-width="1.2"/>')
        self.t(x + w / 2, y + 15.5, text, 12, bold=True, fill=s, anchor='middle')

    def save(self, name):
        head = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {self.w} {self.h}" width="{self.w}" height="{self.h}" '
                f'font-family="{SANS}" role="img" aria-label="{html.escape(self.label)}">\n'
                f'<defs><marker id="a" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">'
                f'<path d="M0,0 L10,5 L0,10 z" fill="{INK}"/></marker></defs>\n'
                f'<rect width="{self.w}" height="{self.h}" fill="#ffffff"/>\n')
        with open(os.path.join(OUT, name), 'w') as f:
            f.write(head + '\n'.join(self.out) + '\n</svg>\n')


def chain():
    g = Svg(1180, 1108, 'Vom Passwort zur Karte: Passwort und Tresorschlüssel, Verpackungsschlüssel, Datenschlüssel, Eintrag')
    g.t(40, 42, 'Bild 1 · Vom Passwort zur Karte', 22, bold=True)
    g.t(40, 66, 'Von oben nach unten gelesen: so wird beim Entsperren aus dem Passwort eine lesbare Karte.', 14, fill=MUTED)
    g.t(60, 104, 'Im Arbeitsspeicher · wird nie gespeichert', 15, bold=True)
    g.t(680, 104, 'Im Schlüsselbund · dauerhaft gespeichert', 15, bold=True)
    g.out.append(f'<line x1="640" y1="88" x2="640" y2="1040" stroke="{LINE}" stroke-width="1.5" stroke-dasharray="4 5"/>')

    x, w = 60, 440
    g.box(x, 120, w, 64, 'grey', [('Dein App-Passwort', 'b'), ('nur während der Eingabe im Speicher', 's')])
    g.arrow([(280, 184), (280, 213)])
    g.box(x, 214, w, 84, 'white', [('PBKDF2-HMAC-SHA256, 600.000 Runden', 'b'), ('VaultCrypto.stretch', 'm'),
                                    ('Salt und Rundenzahl stehen im Schlüsseldatensatz', 's')], rx=22)
    g.arrow([(155, 298), (155, 327)])
    g.box(x, 328, 190, 84, 'grey', [('Passwortschlüssel', 'b'), ('PasswordKey', 'm'), ('öffnet allein nichts', 's')])
    g.box(270, 328, 230, 84, 'grey', [('Tresorschlüssel · 256 Bit', 'b'), ('VaultSecret', 'm'), ('nur auf diesem Gerät (Bild 2)', 's')])
    g.arrow([(155, 412), (155, 441)])
    g.arrow([(385, 412), (385, 441)])
    g.box(x, 442, w, 84, 'white', [('HKDF-SHA256 über beide zusammen', 'b'), ('VaultCrypto.wrappingKey', 'm'),
                                    ('Fehlt der Tresorschlüssel, hilft auch das richtige Passwort nicht', 's')], rx=22)
    g.arrow([(280, 526), (280, 555)])
    g.box(x, 556, w, 64, 'orange', [('Verpackungsschlüssel · 256 Bit', 'b'), ('aus Passwort und Tresorschlüssel', 's')])
    g.arrow([(280, 620), (280, 649)])
    g.box(x, 650, w, 84, 'white', [('AES-256-GCM entschlüsseln', 'b'), ('VaultCrypto.unwrap', 'm'),
                                    ('Falsches Passwort: das Entschlüsseln schlägt fehl', 's')], rx=22)
    g.arrow([(280, 734), (280, 763)])
    g.box(x, 764, w, 64, 'blue', [('Datenschlüssel · 256 Bit, zufällig erzeugt', 'b'), ('DataKey, entsperrt in Vault.writeKey', 'm')])
    g.arrow([(280, 828), (280, 857)])
    g.box(x, 858, w, 84, 'white', [('AES-256-GCM entschlüsseln', 'b'), ('VaultCrypto.open', 'm'),
                                    ('Die Eintrags-ID ist mitgesichert: Vertauschen fällt auf', 's')], rx=22)
    g.arrow([(280, 942), (280, 971)])
    g.box(x, 972, w, 64, 'grey', [('Karte, Notiz oder Geräteeintrag im Klartext', 'b'), ('Card · SecureNote · DeviceRecord', 'm')])

    def row(y, h, color, name, lines):
        g.rect(690, y, 440, h, color, rx=5, sw=1.2)
        g.t(702, y + h / 2 + 4.5, name, 12.5, mono=True)
        ty = y + h / 2 + 4.5 - 8.5 * (len(lines) - 1)
        for line in lines:
            g.t(856, ty, line, 12.5)
            ty += 17

    g.rect(680, 200, 460, 256, 'white', stroke=COL['grey'][0])
    g.t(696, 226, 'Schlüsseldatensatz', 15, bold=True)
    g.t(1124, 226, 'VaultKeyRecord', 12.5, mono=True, anchor='end')
    g.t(696, 246, 'Schlüsselbund-Eintrag vaultKey.<uuid>', 12.5, fill=MUTED)
    row(258, 30, 'grey', 'id', ['Kennung des Schlüssels'])
    row(292, 30, 'grey', 'salt, iterations', ['16 zufällige Byte, Rundenzahl'])
    row(326, 30, 'grey', 'secretID', ['welcher Tresorschlüssel passt'])
    row(360, 48, 'orange', 'wrappedKey', ['der Datenschlüssel, verschlüsselt', 'mit dem Verpackungsschlüssel'])
    row(412, 30, 'grey', 'replaces, handovers', ['für den Schlüsseltausch (Bild 4)'])
    g.arrow([(690, 307), (600, 307), (600, 256), (501, 256)])
    g.arrow([(690, 384), (570, 384), (570, 692), (501, 692)])

    g.rect(680, 818, 460, 152, 'white', stroke=COL['grey'][0])
    g.t(696, 844, 'Eintrag', 15, bold=True)
    g.t(1124, 844, 'EncryptedCard', 12.5, mono=True, anchor='end')
    g.t(696, 864, 'Schlüsselbund-Eintrag <Karten-ID>, note.<uuid> oder device.<uuid>', 12.5, fill=MUTED)
    row(876, 30, 'grey', 'keyID', ['welcher Datenschlüssel passt'])
    row(910, 48, 'blue', 'sealed', ['der Inhalt, verschlüsselt', 'mit dem Datenschlüssel'])
    g.arrow([(690, 934), (600, 934), (600, 900), (501, 900)])

    g.t(40, 1070, 'Speichern läuft umgekehrt: VaultCrypto.seal verschlüsselt einen Eintrag mit dem Datenschlüssel,', 13, fill=MUTED)
    g.t(40, 1088, 'VaultCrypto.makeRecord verschlüsselt den Datenschlüssel mit dem Verpackungsschlüssel.', 13, fill=MUTED)
    g.save('verschluesselung-1-schluesselkette.svg')


def places():
    g = Svg(1180, 1080, 'Was liegt wo: Kopf, Papier, Arbeitsspeicher, Schlüsselbund, UserDefaults')
    g.t(40, 42, 'Bild 2 · Was liegt wo, und womit ist es verschlüsselt', 22, bold=True)
    cols = (68, 350, 520, 904)
    for x, s in zip(cols, ('Name', 'Typ im Code', 'Inhalt', 'verschlüsselt mit')):
        g.t(x, 76, s, 12.5, bold=True, fill=MUTED)

    def zone(y, title, sub, rows):
        top = 58 if sub else 40
        h = top + 32 * len(rows) + 12
        g.rect(40, y, 1100, h, 'grey', stroke=LINE)
        g.t(56, y + 26, title, 15, bold=True)
        if sub:
            g.t(56, y + 45, sub, 12.5, fill=MUTED)
        ry = y + top
        for name, typ, content, color, badge in rows:
            g.rect(56, ry, 1068, 28, 'white', rx=5, sw=1, stroke=LINE)
            g.t(cols[0], ry + 18.5, name, 12.5, mono=True)
            g.t(cols[1], ry + 18.5, typ, 12.5, mono=True)
            g.t(cols[2], ry + 18.5, content, 13)
            g.pill(cols[3], ry + 3, 212, color, badge)
            ry += 32
        return y + h + 14

    y = zone(88, 'In deinem Kopf', None, [
        ('App-Passwort', '–', 'wird nirgends gespeichert, auch nicht als Hash', 'grey', 'nicht gespeichert')])
    y = zone(y, 'Auf Papier oder als PDF, wo du es ablegst', 'Die App baut den Bogen im Arbeitsspeicher und übergibt ihn dem Teilen-Menü des Systems.', [
        ('Wiederherstellungsbogen', '–', 'der Tresorschlüssel als 24 Wörter und als QR-Code', 'grey', 'nicht verschlüsselt')])
    y = zone(y, 'Arbeitsspeicher der App', 'Nur solange die App entsperrt ist. Beim Sperren wird alles verworfen.', [
        ('Vault.writeKey', 'DataKey', 'der Datenschlüssel, mit dem gelesen und geschrieben wird', 'grey', 'nur im Speicher'),
        ('Vault.readOnlyKeys', '[UUID: SymmetricKey]', 'ersetzte Schlüssel, nur noch zum Lesen', 'grey', 'nur im Speicher')])
    y = zone(y, 'Schlüsselbund, Service „CardSafe“',
             'Zugriff über KeychainAccessor. Mit „Synchronisieren“ im iCloud-Schlüsselbund aller Geräte deines Apple-Accounts, sonst nur auf diesem Gerät.', [
        ('vaultKey.<uuid>', 'VaultKeyRecord', 'der Datenschlüssel', 'orange', 'Passwort + Tresorschlüssel'),
        ('<Karten-ID>', 'EncryptedCard', 'eine Karte', 'blue', 'Datenschlüssel'),
        ('note.<uuid>', 'EncryptedCard', 'eine sichere Notiz', 'blue', 'Datenschlüssel'),
        ('device.<uuid>', 'EncryptedCard', 'ein Gerät: Name, Art, öffentlicher Schlüssel, Zeitpunkte', 'blue', 'Datenschlüssel'),
        ('retiredKey.<uuid>', 'RetiredKey', 'ein ersetzter Datenschlüssel, 30 Tage lang nutzbar', 'blue', 'neuer Datenschlüssel'),
        ('envelope.<Geräte-ID>', 'SecretEnvelope', 'ein neuer Tresorschlüssel für genau dieses Gerät (Bild 4)', 'teal', 'Schlüssel des Empfängers'),
        ('revoked.<uuid>', 'DeviceRevocation', 'Kennung eines ausgeschlossenen Geräts und Zeitpunkt', 'grey', 'nicht verschlüsselt'),
        ('sheetKept.<Kennung>', '–', 'Vermerk: der Bogen zu diesem Tresorschlüssel ist gesichert', 'grey', 'nicht verschlüsselt')])
    y = zone(y, 'Schlüsselbund, nur dieses Gerät', 'Wird nie synchronisiert und wandert nicht auf ein neues Gerät. Den Tresorschlüssel bringst du selbst hinüber.', [
        ('CardSafe.secret / secret.<Kennung>', 'VaultSecret', 'der Tresorschlüssel, als 24 Wörter', 'grey', 'nicht verschlüsselt'),
        ('CardSafe.deviceKey / deviceKey', 'DeviceKey', 'privater Schlüssel dieses Geräts, öffnet seine Umschläge', 'grey', 'nicht verschlüsselt'),
        ('CardSafe.biometric / dataKeys', 'BiometricKeyStore', 'Kopie des Datenschlüssels für Face ID und Touch ID', 'green', 'Face ID / Touch ID'),
        ('CardSafe.attempts / failedAttempts', 'FailedAttempts', 'Zahl der Fehlversuche und Zeitpunkt des letzten', 'grey', 'nicht verschlüsselt')])
    y = zone(y, 'UserDefaults, nur dieses Gerät', 'Einstellungen der App. Enthält keine Schlüssel und keine Inhalte.', [
        ('vaultPinnedPublicKey', 'Vault.Pin', 'Kennung und öffentlicher Teil des vertrauten Schlüssels', 'grey', 'nicht verschlüsselt'),
        ('vaultReplacedKeyIDs', '[String]', 'Kennungen der Schlüssel, die als ersetzt bekannt sind', 'grey', 'nicht verschlüsselt'),
        ('vaultKeptRecoverySheets', '[Data]', 'Kennungen der Tresorschlüssel mit gesichertem Bogen', 'grey', 'nicht verschlüsselt'),
        ('vaultRequiredRecoverySheet', 'Data', 'Tresor hier angelegt: ohne Bogen geht es nicht weiter', 'grey', 'nicht verschlüsselt'),
        ('vaultDeviceID, vaultDeviceName', 'String', 'Kennung und Name dieses Geräts', 'grey', 'nicht verschlüsselt'),
        ('vaultKnownDeviceKeys', '[String: Data]', 'bestätigte Geräte mit Fingerabdruck ihres Schlüssels', 'grey', 'nicht verschlüsselt'),
        ('vaultExcludedDeviceKeys', '[String: Data]', 'ausgeschlossene Geräte mit Fingerabdruck ihres Schlüssels', 'grey', 'nicht verschlüsselt'),
        ('vaultOpenedOnThisDevice', 'Bool', 'ob der Tresor hier schon einmal entsperrt wurde', 'grey', 'nicht verschlüsselt')])
    g.t(40, y + 12, 'Die Farben zeigen, was CardSafe selbst verschlüsselt. Zusätzlich gibt iOS Schlüsselbund-Einträge nur bei entsperrtem Gerät heraus.', 13, fill=MUTED)
    g.h = int(y + 36)
    g.save('verschluesselung-2-speicherorte.svg')


def unlock():
    g = Svg(1180, 908, 'Tresorschlüssel auf einem neuen Gerät, Entsperren mit Passwort oder Face ID, Prüfung gegen den Pin, Sperren')
    g.t(40, 42, 'Bild 3 · Entsperren und Sperren', 22, bold=True)
    g.box(60, 62, 1060, 88, 'grey', [
        ('Nur auf einem neuen Gerät: zuerst den Tresorschlüssel holen', 'b'),
        ('QR-Code auf einem anderen Gerät oder dem Wiederherstellungsbogen scannen, oder die 24 Wörter eintippen (Vault.enterSecret).', 'n'),
        ('Vorher fragt die App nicht nach dem Passwort, und auch Face ID öffnet nicht, solange er auf dem Gerät fehlt.', 's')])
    g.out.append('<g transform="translate(0,108)">')
    g.t(60, 86, 'Weg 1: mit dem Passwort', 15, bold=True)
    g.t(640, 86, 'Weg 2: mit Face ID oder Touch ID', 15, bold=True)

    g.box(60, 100, 480, 52, 'grey', [('Passwort eingeben', 'b')])
    g.arrow([(300, 152), (300, 179)])
    g.box(60, 180, 480, 70, 'white', [('Verpackungsschlüssel ableiten, Schlüsseldatensatz öffnen', 'b'),
                                       ('VaultCrypto.unwrapAll (Bild 1)', 'm')], rx=22)
    g.arrow([(210, 250), (210, 289)])
    g.t(220, 274, 'passt nicht', 12.5, fill=COL['red'][0], bold=True)
    g.box(60, 290, 300, 96, 'red', [('Fehlversuch wird gezählt', 'b'), ('FailedAttemptStore', 'm'),
                                     ('Ab dem 5. Fehlversuch Wartezeit:', 's'), ('1, 5, 15, dann 60 Minuten', 's')])
    g.arrow([(450, 250), (450, 419)])
    g.t(460, 274, 'passt', 12.5, fill=COL['green'][0], bold=True)

    g.box(640, 100, 480, 52, 'grey', [('Gesicht oder Finger bestätigen', 'b')])
    g.arrow([(880, 152), (880, 179)])
    g.box(640, 180, 480, 70, 'white', [('iOS gibt die Kopie des Datenschlüssels frei', 'b'),
                                        ('BiometricKeyStore.load', 'm')], rx=22)
    g.arrow([(730, 250), (730, 419)])
    g.box(820, 290, 300, 96, 'grey', [('Neues Gesicht, neuer Finger?', 'b'), ('Dann verwirft iOS die Kopie,', 's'),
                                       ('und das Passwort ist wieder nötig.', 's'), ('.biometryCurrentSet', 'm')])

    g.box(350, 420, 480, 58, 'blue', [('Datenschlüssel', 'b'), ('DataKey', 'm')], center=True)
    g.arrow([(590, 478), (590, 507)])
    g.box(230, 508, 720, 84, 'white', [('Ist das der Schlüssel, dem dieses Gerät vertraut?', 'b'),
                                        ('Vault.standing: Vergleich mit dem Pin (vaultPinnedPublicKey)', 'm'),
                                        ('Beim ersten Entsperren mit dem Passwort merkt sich das Gerät den Schlüssel als Pin.', 's')],
          rx=22, center=True)
    g.arrow([(400, 592), (400, 625)])
    g.t(410, 613, 'ja', 12.5, fill=COL['green'][0], bold=True)
    g.arrow([(780, 592), (780, 625)])
    g.t(790, 613, 'nein', 12.5, fill=COL['red'][0], bold=True)
    g.box(60, 626, 500, 66, 'green', [('Entsperrt', 'b'), ('Vault.writeKey ist gesetzt, Karten und Notizen werden gelesen.', 'n')])
    g.box(620, 626, 500, 66, 'red', [('Bleibt gesperrt', 'b'), ('Hinweis auf ein ersetztes Passwort oder „Neues CardSafe übernehmen“.', 'n')])

    g.box(60, 722, 1060, 52, 'grey', [('Sperren (Vault.lock): Der Datenschlüssel und alle entschlüsselten Einträge werden aus dem Arbeitsspeicher entfernt.', 'n')])
    g.out.append('</g>')
    g.save('verschluesselung-3-entsperren.svg')


def replace():
    g = Svg(1180, 1076, 'Schlüsseltausch beim Ausschluss eines Geräts: vorher, nachher, Umschläge, Reihenfolge, Folgen')
    g.t(40, 42, 'Bild 4 · Ein unbekanntes Gerät ausschließen', 22, bold=True)
    g.t(40, 66, 'Vault.exclude(deviceID:, .unknown(newPassword:)) tauscht Passwort, Datenschlüssel und Tresorschlüssel in Vault.replaceKeys.', 14, fill=MUTED)

    g.rect(40, 86, 500, 334, 'grey', stroke=LINE)
    g.t(56, 112, 'Vorher', 15, bold=True)
    g.box(60, 126, 200, 36, 'grey', [('altes Passwort', 'b')], center=True)
    g.box(280, 126, 240, 36, 'grey', [('Tresorschlüssel 1', 'b')], center=True)
    g.arrow([(160, 162), (160, 185)])
    g.arrow([(400, 162), (400, 185)])
    g.box(60, 186, 460, 60, 'orange', [('vaultKey.A', 'm'), ('Datenschlüssel A, verpackt mit altem Passwort + Tresorschlüssel 1', 'n')])
    g.arrow([(160, 246), (160, 269)])
    g.box(60, 270, 460, 44, 'blue', [('Datenschlüssel A', 'b')])
    g.arrow([(160, 314), (160, 337)])
    g.box(60, 338, 460, 60, 'blue', [('Karten, Notizen, Geräteeinträge', 'b'), ('verschlüsselt mit A', 'n')])

    g.rect(40, 434, 500, 128, 'grey', stroke=LINE)
    g.t(56, 460, 'Der Handover im neuen Schlüsseldatensatz', 15, bold=True)
    for i, line in enumerate(['Zwei Signaturen mit Schlüssel A (Ed25519 und ML-DSA-87) über:',
                              'Kennung A, Kennung B und den öffentlichen Teil von Schlüssel B.',
                              'Beide Signaturschlüssel entstehen per HKDF-SHA256 aus dem Datenschlüssel.']):
        g.t(56, 482 + i * 19, line, 13)
    g.t(56, 545, 'VaultCrypto.makeHandover', 12.5, mono=True)

    g.rect(40, 576, 500, 150, 'grey', stroke=LINE)
    g.t(56, 602, 'Der Umschlag für ein Gerät', 15, bold=True)
    for i, line in enumerate(['Tresorschlüssel 2, verschlüsselt an den öffentlichen Schlüssel des',
                              'Geräts: HPKE mit X-Wing (ML-KEM-768 + X25519) und AES-256-GCM.',
                              'Gebunden an Schlüssel B, das Empfängergerät und Tresorschlüssel 2.',
                              'Nur für Geräte, die du auf diesem Gerät als deine bestätigt hast.']):
        g.t(56, 624 + i * 19, line, 13)
    g.t(56, 709, 'DeviceKey.seal', 12.5, mono=True)

    g.arrow([(548, 250), (632, 250)])
    g.t(590, 238, 'Tausch', 12.5, bold=True, anchor='middle')

    g.rect(640, 86, 500, 640, 'grey', stroke=LINE)
    g.t(656, 112, 'Nachher', 15, bold=True)
    g.box(660, 126, 200, 36, 'grey', [('neues Passwort', 'b')], center=True)
    g.box(880, 126, 240, 36, 'grey', [('Tresorschlüssel 2 · neu', 'b')], center=True)
    g.arrow([(760, 162), (760, 185)])
    g.arrow([(1000, 162), (1000, 185)])
    g.box(660, 186, 460, 60, 'orange', [('vaultKey.B', 'm'), ('Datenschlüssel B, verpackt mit neuem Passwort + Tresorschlüssel 2', 'n')])
    g.arrow([(760, 246), (760, 269)])
    g.box(660, 270, 460, 44, 'purple', [('Datenschlüssel B · neu und zufällig', 'b')])
    g.arrow([(760, 314), (760, 337)])
    g.box(660, 338, 460, 60, 'purple', [('Karten, Notizen, Geräteeinträge', 'b'), ('neu verschlüsselt mit B', 'n')])
    g.box(660, 412, 460, 78, 'purple', [('retiredKey.A', 'm'), ('Schlüssel A, verschlüsselt mit B. Gilt 30 Tage für Einträge', 'n'),
                                         ('von Geräten, die den Tausch noch nicht kennen.', 'n')], dash=True)
    g.box(660, 502, 460, 78, 'teal', [('envelope.<Gerät>', 'm'), ('Tresorschlüssel 2, je einmal für jedes bestätigte Gerät.', 'n'),
                                       ('Für das ausgeschlossene Gerät gibt es keinen, auch später nicht.', 'n')])
    g.box(660, 592, 460, 46, 'red', [('vaultKey.A', 'x'), ('gelöscht: das alte Passwort öffnet nichts mehr', 'n')])
    g.box(660, 650, 460, 62, 'red', [('Tresorschlüssel 1', 'x'), ('auf diesem Gerät gelöscht, der alte', 'n'),
                                      ('Wiederherstellungsbogen gilt nicht mehr', 'n')])

    g.t(40, 762, 'Reihenfolge in Vault.replaceKeys', 15, bold=True)
    steps = [
        ('1', ['Schlüssel B und', 'Tresorschlüssel 2', 'erzeugen, 2 neben 1', 'ablegen'], 'VaultSecretStore.save'),
        ('2', ['Schlüssel A mit B', 'verschlüsselt', 'ablegen'], 'retiredKey.A'),
        ('3', ['Umschläge für die', 'bestätigten Geräte', 'ablegen'], 'envelope.*'),
        ('4', ['Neuen Datensatz', 'mit Handover', 'speichern: ab hier', 'gilt der Tausch'], 'vaultKey.B'),
        ('5', ['Pin auf B, übrige', 'Datensätze und', 'Tresorschlüssel 1', 'löschen'], 'vaultKey.*'),
        ('6', ['Alle Einträge', 'mit B neu', 'verschlüsseln'], 'reseal'),
    ]
    for i, (n, lines, code) in enumerate(steps):
        x = 40 + i * 185
        g.rect(x, 774, 175, 122, 'white', stroke=COL['grey'][0])
        g.out.append(f'<circle cx="{x + 22}" cy="796" r="12" fill="{INK}"/>')
        g.t(x + 22, 801, n, 13, bold=True, fill='#ffffff', anchor='middle')
        for j, line in enumerate(lines):
            g.t(x + 42, 794 + j * 17, line, 12.5)
        g.t(x + 14, 884, code, 12, mono=True)
        if i:
            g.arrow([(x - 9, 835), (x - 1, 835)])

    g.t(40, 930, 'Was die Geräte danach können', 15, bold=True)
    g.box(40, 942, 266, 118, 'green', [('Dieses Gerät', 'b'), ('Hat Schlüssel B und', 'n'), ('Tresorschlüssel 2. Zeigt den', 'n'),
                                        ('neuen Bogen zum Sichern.', 'n')])
    g.box(318, 942, 266, 118, 'teal', [('Bestätigte Geräte', 'b'), ('Prüfen den Handover, öffnen', 'n'),
                                        ('ihren Umschlag und fragen nur', 'n'), ('nach dem neuen Passwort.', 'n')])
    g.box(596, 942, 266, 118, 'blue', [('Nicht bestätigte Geräte', 'b'), ('Prüfen den Handover, haben', 'n'),
                                        ('keinen Umschlag und brauchen', 'n'), ('die 24 neuen Wörter.', 'n')])
    g.box(874, 942, 266, 118, 'red', [('Ausgeschlossenes Gerät', 'b'), ('Kennt A, das alte Passwort und', 'n'),
                                       ('Tresorschlüssel 1. Öffnet auch', 'n'), ('mit dem neuen Passwort nichts.', 'n'),
                                       ('Löschen und stören kann es.', 'n')])
    g.save('verschluesselung-4-schluesseltausch.svg')


chain(); places(); unlock(); replace()
