# Zone Hunt für iOS

Dieser Ordner enthält die native iOS-App (SwiftUI + MapKit) für Zone Hunt 1.7.5. Sie spricht dasselbe MQTT-Protokoll wie die Android-App, sodass iOS- und Android-Spieler gemeinsam in einer Lobby spielen können.

## Voraussetzungen

- macOS 13 oder neuer
- Xcode 15 oder neuer (iOS-16-SDK reicht)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)
- Für die Installation auf einem echten iPhone: Apple ID (kostenlos oder Entwicklerkonto), USB-Kabel und [Sideloadly](https://sideloadly.io/) (Windows oder macOS)

Ohne Mac lässt sich die App über den mitgelieferten GitHub-Actions-Workflow als **unsignierte IPA** bauen. Signiert und installiert wird sie anschließend mit Sideloadly.

## Projekt lokal bauen

```bash
cd ios
xcodegen generate
open ZoneHunt.xcodeproj
```

In Xcode:

1. Target **ZoneHunt** → **Signing & Capabilities** öffnen.
2. Unter **Team** das eigene Apple-Team wählen. Die Bundle-ID `com.zonehunt.app` kann bei Bedarf geändert werden (z. B. `com.deinname.zonehunt`).
3. Ein iPhone als Zielgerät wählen und **Run** drücken.

Beim ersten Start auf dem Gerät: **Einstellungen → Allgemein → VPN & Geräteverwaltung** → Entwicklerprofil vertrauen.

Die App benötigt iOS 16 oder neuer und läuft nur im Hochformat. Standortzugriff „Beim Verwenden der App“ muss erlaubt sein.

## Unsignierte IPA über GitHub Actions bauen

Der Workflow [`.github/workflows/ios.yml`](../.github/workflows/ios.yml) baut die App auf einem macOS-Runner ohne Signierung und packt sie als `ZoneHunt-1.7.5-unsigned.ipa`.

1. Änderungen im Repository veröffentlichen (Push auf GitHub).
2. Im Repository **Actions → iOS Unsigned IPA → Run workflow** öffnen.
3. Nach dem Lauf das Artefakt **ZoneHunt-1.7.5-unsigned-ipa** herunterladen und entpacken. Darin liegt `ZoneHunt-1.7.5-unsigned.ipa`.

Der Workflow läuft auch automatisch bei Änderungen unter `ios/`.

## IPA mit Sideloadly signieren und installieren

Eine unsignierte IPA lässt sich nicht direkt auf einem iPhone installieren. Sideloadly signiert sie mit deiner Apple ID:

1. iPhone per USB verbinden und entsperren. „Diesem Computer vertrauen“ bestätigen.
2. Sideloadly starten und die IPA in das Fenster ziehen.
3. Die eigene Apple ID eintragen. Bei einer kostenlosen Apple ID vergibt Sideloadly automatisch eine kostenlose Provisionierung.
4. **Start** drücken. Nach dem Signieren wird die App auf das Gerät installiert.
5. Beim ersten Start: **Einstellungen → Allgemein → VPN & Geräteverwaltung** → dein Apple-ID-Profil → **Vertrauen**.

Wichtige Hinweise:

- Mit einer **kostenlosen Apple ID** läuft die Signatur nach **7 Tagen** ab. Danach die IPA erneut mit Sideloadly signieren/installieren. Die App-Daten bleiben dabei erhalten, solange die Bundle-ID gleich bleibt.
- Es können höchstens 3 Apps gleichzeitig mit einer kostenlosen Apple ID signiert sein.
- Bei einem Konflikt mit der Bundle-ID in Sideloadly die Option **Change Bundle ID** aktivieren.
- Ein bezahltes Apple-Developer-Konto verlängert die Signatur auf ein Jahr.

## iOS und Android gemeinsam testen

1. Auf dem Android-Gerät `ZoneHunt-1.7.5.apk` installieren.
2. Auf dem iPhone die signierte App installieren.
3. Auf einem der beiden Geräte eine Lobby erstellen und den 4-stelligen Code notieren.
4. Auf dem anderen Gerät „Lobby beitreten“ wählen und den Code eingeben.
5. Prüfen: Spieler erscheinen in beiden Lobbys, Rollen/Sucherauswahl werden übernommen, der Start erreicht beide Geräte.
6. Im Spiel testen: Heartbeats/Positionen, Ping, Zonenverlauf (identische Kreise), Fangen per Code, Chat, Spielende und die 5-Minuten-Live-Karte nach der Runde.
7. Für Zombie, Ice und Assassin die jeweiligen Modus-Funktionen (Infizieren, Einfrieren/Auftauen, Ziele/Eliminieren) auf beiden Plattformen prüfen.

Beide Apps verwenden `ssl://broker.emqx.io:8883` und die Topics `zonenjagd/v1/lobby/{code}` sowie `zonenjagd/v1/game/{gameId}/events`.

## Funktionsumfang der iOS-Version

- Classic, Zombie, Ice und Assassin mit denselben Regeln, Standardwerten und Grenzwerten wie Android
- identische, deterministische Zonenberechnung (Java-`Random`-Nachbau, gleicher Seed aus der Spiel-ID)
- Lobby, Rollenwahl, Einstellungen inklusive manueller Schrumpfgeschwindigkeit und Automatikmodus
- Ping-System, Fangcodes, Team-Live, Chat, Live-Karte nach der Runde (5 Minuten)
- Spenden-Button auf dem Startbildschirm (`https://revolut.me/michae50eq`)
- Englisch, Deutsch, Spanisch und Französisch; die Texte werden direkt aus den Android-Ressourcen erzeugt (`python gen_ios_strings.py`)

Bewusst **nicht** enthalten (iOS v1): Shop, Replay-Wiedergabe und Profil-Transfer. Diese Funktionen bleiben der Android-App vorbehalten.

### Bekannte Einschränkungen

- Die App läuft nur im Vordergrund; bei gesperrtem Bildschirm werden keine Standort-Updates gesendet.
- Der öffentliche Broker ist keine Garantie für dauerhafte Verfügbarkeit.
- Der Nachrunden-Chat funktioniert vollständig zwischen iOS-Geräten. Android 1.7.5 ignoriert neue `CHAT`-Events nach dem Rundenende; die bereits vorhandene Chat-Historie bleibt dort sichtbar.
- Die IPA ist unsigniert; ohne Signierung (Sideloadly/AltStore) ist keine Installation möglich.
