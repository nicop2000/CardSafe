# Wie CardSafe verschlüsselt und speichert

Eine Übersicht mit den Namen aus dem Code. Die Begründungen und Quellen stehen im [White-Paper](whitepaper.de.md).

Der Code dazu liegt in `CardSafe/IO/VaultCrypto.swift`, `CardSafe/IO/KeychainAccessor.swift`,
`CardSafe/IO/BiometricKeyStore.swift` und `CardSafe/Vault.swift`.

Das App-Passwort wird nirgends gespeichert.

## 1. Die Schlüsselkette

```
  App-Passwort (nur im Kopf, nur beim Tippen im Speicher)
        │
        │  PBKDF2-HMAC-SHA256, 600.000 Runden, 16 Byte Salt
        │  VaultCrypto.stretch / deriveKey
        ▼
  PasswordKey (256 Bit, nur kurz im Speicher)
        │
        │  AES-GCM verschlüsselt den Datenschlüssel
        │  VaultCrypto.makeRecord  ◄──►  VaultCrypto.unwrap
        ▼
  VaultKeyRecord { id, salt, iterations, wrappedKey, replaces, handovers }
        │                     gespeichert als  "vaultKey.<uuid>"
        │  mit richtigem Passwort entpackt
        ▼
  DataKey { id, key (256 Bit, zufällig), identity }
        │                     liegt entsperrt in Vault.writeKey
        │  AES-GCM, die Item-ID wird mit authentifiziert
        │  VaultCrypto.seal  ◄──►  VaultCrypto.open
        ▼
  EncryptedCard { keyID, sealed }
        ├── Card           gespeichert unter der Karten-ID (kein Präfix)
        ├── SecureNote     gespeichert als  "note.<uuid>"
        └── DeviceRecord   gespeichert als  "device.<uuid>"
```

`EncryptedCard` hält trotz des Namens jede Art von Eintrag, also auch Notizen und Geräteeinträge.

## 2. Wo was liegt

```
┌─ Keychain, Service "CardSafe" ─ KeychainAccessor → GenericItemsManager ────────┐
│  Mit iCloud-Schlüsselbund synchronisiert, wenn "Synchronisieren" an ist,       │
│  sonst nur lokal.                                                              │
│                                                                                │
│  vaultKey.<uuid>    VaultKeyRecord    Datenschlüssel, mit Passwort verpackt    │
│  <Karten-ID>        EncryptedCard     Karte, mit Datenschlüssel verschlüsselt  │
│  note.<uuid>        EncryptedCard     Notiz, mit Datenschlüssel verschlüsselt  │
│  device.<uuid>      EncryptedCard     Geräteeintrag, verschlüsselt             │
│  retiredKey.<uuid>  RetiredKey        alter Datenschlüssel, mit dem neuen      │
│                                       verpackt, 30 Tage nutzbar                │
│  revoked.<uuid>     DeviceRevocation  Ausschluss, im Klartext                  │
└────────────────────────────────────────────────────────────────────────────────┘

┌─ Keychain, Service "CardSafe.biometric" ─ BiometricKeyStore → BiometricItemsManager ─┐
│  Nur dieses Gerät, nie synchronisiert, nur mit Face ID / Touch ID lesbar.            │
│  dataKeys           [UUID: Data]      der Datenschlüssel selbst                      │
└──────────────────────────────────────────────────────────────────────────────────────┘

┌─ Keychain, Service "CardSafe.attempts" ─ FailedAttemptStore ───────────────────┐
│  FailedAttempts { count, uptimeAtLastFailure }    Fehlversuche und Wartezeit   │
└────────────────────────────────────────────────────────────────────────────────┘

┌─ UserDefaults ─ Vault / SettingsAccessor ─ unverschlüsselt, nichts Geheimes ───┐
│  vaultPinnedPublicKey   Pin: ID + öffentlicher Signaturschlüssel des           │
│                         Datenschlüssels, dem dieses Gerät vertraut             │
│  vaultReplacedKeyIDs    IDs der Schlüssel, die dieses Gerät als ersetzt kennt  │
│  vaultDeviceID          die eigene Geräte-ID, dazu Gerätename und              │
│                         Einstellungen                                          │
└────────────────────────────────────────────────────────────────────────────────┘
```

Nicht verschlüsselt sind `revoked.<uuid>` und die Werte in den UserDefaults. Sie enthalten weder Schlüssel
noch Inhalte von Karten oder Notizen.

Karten aus Versionen vor dem Tresor liegen als Klartext-JSON unter ihrer Karten-ID.
`KeychainAccessor.getAllCards` liest sie beim Entsperren und speichert sie dabei verschlüsselt neu.

## 3. Entsperren

```
 Passwort ─► VaultCrypto.unwrap(VaultKeyRecord) ─┐
                                                 ├─► DataKey ─► Vault.writeKey ─► Karten/Notizen lesen
 Face ID ──► BiometricKeyStore.load ─────────────┘
```

Face ID ersetzt die Eingabe des Passworts, weil der Datenschlüssel ein zweites Mal lokal hinter der Biometrie liegt.

## 4. Gerät ausschließen mit neuem Passwort

`Vault.replaceKeys` erzeugt einen neuen, zufälligen Datenschlüssel und geht dann in dieser Reihenfolge vor:

```
 neues Passwort ─► neuer DataKey
   1. alter Schlüssel ─► RetiredKey, mit dem neuen verpackt      "retiredKey.<alt>"
   2. neuer VaultKeyRecord mit Handover                          "vaultKey.<neu>"
        Handover = Ed25519-Signatur des alten Schlüssels über
                   (alte ID, neue ID, neuer öffentlicher Schlüssel)
        Signaturschlüssel = HKDF-SHA256 aus dem Datenschlüssel   VaultCrypto.makeHandover
   3. Pin und writeKey zeigen auf den neuen Schlüssel
   4. alle anderen "vaultKey.*" werden gelöscht
   5. Karten, Notizen, Geräte werden neu verschlüsselt           KeychainAccessor.reseal
```

Andere Geräte prüfen den Handover gegen ihren Pin (`VaultCrypto.succession`). So erkennen sie auch im
gesperrten Zustand, dass ihr Schlüssel ersetzt wurde.
