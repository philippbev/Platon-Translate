# Einrichtung bis zur ersten Offline-Übersetzung

Stand: 13. November 2026. Die Freigabe für eine Erstinstallation auf macOS 26 ist noch offen.
Es steht derzeit nur ein Mac mit macOS 27.3 und vorhandenen Englisch-/Deutsch-Paketen zur Verfügung.

Seit Version 1.1.0 wird die App nur noch für Apple-Chips (arm64) gebaut und über Homebrew
installiert. Die Ergebnisse unten stammen von früheren Builds, die auch x86_64 enthielten.

## Fertigstellungskriterium

Ein neuer Nutzer installiert die App aus dem DMG auf macOS 26, lädt Englisch und Deutsch,
übersetzt anschließend ohne Internetverbindung und kann nach einem App-Neustart weiter übersetzen.
Abbruch oder ein unvollständiger Download müssen eine Wiederholung erlauben.

## Lokal geprüft

| Prüfung | Ergebnis |
|---|---|
| Automatisierte Tests | 30 bestanden: unter anderem beide fehlenden Richtungen, eine fehlende Richtung, vorhandene Pakete, Abbruch, Wiederholung, Neustart und erste Übersetzung |
| Release-Build | Universal Binary mit arm64 und x86_64 |
| Tatsächliche Mindestversion | Mach-O beider Architekturen und Info.plist: macOS 26.0 |
| App-Bundle | Beide Ressourcen-Bundles, Deutsch/Englisch, Icon und Versionsangaben vorhanden |
| Signatur | Ad-hoc mit den vorgesehenen Sandbox-Berechtigungen; alle Architekturen streng geprüft |
| DMG | Erzeugt, Prüfsumme verifiziert, schreibgeschützt eingehängt und enthaltene App geprüft |
| Frisches App-Profil | Separate Bundle-ID, ohne vorhandene App-Einstellungen oder Verlauf |
| Erste lokale Übersetzung | App-Kopie aus dem DMG, Sandbox aktiv, keine Netzwerk-Client-Berechtigung; Englisch↔Deutsch erfolgreich |
| Neustart | Einrichtung bleibt abgeschlossen; neuer Satz wird übersetzt: The appointment starts at three in the afternoon. → Der Termin beginnt um drei Uhr nachmittags. |
| Sprachwechsel / Löschen | Eingabetext stimmt mit dem Sprachpaar überein; beide Felder werden geleert |

Die Offline-Prüfung beschränkt die Netzwerkberechtigung der App. Das Netzwerk des Macs blieb aktiv;
Apple-Systemdienste haben eigene Berechtigungen. Sie ersetzt den vollständigen Test ohne
Internetverbindung auf macOS 26 mit zunächst fehlenden Sprachpaketen nicht.

Der Downloadfortschritt zeigt keine geschätzten Prozentwerte. „Bereit“ folgt nur auf die
Installationsprüfung. Ein unvollständiger Download erklärt, dass beide Downloads im Apple-Dialog
zu starten sind. Die Abschlussseite benennt Englisch und Deutsch; weitere Sprachen sind separat.

## Wiederholbarer Installationskandidat

Aus dem Projektverzeichnis, mit Xcode 26 oder neuer:

    swift test
    bash .github/scripts/package-app.sh .build/install-candidate

Das Ausgabeverzeichnis muss neu sein. Die Skripte überschreiben keine bestehende App.
Ergebnis: Platon-Translate-<Version>.dmg und SHA256.txt. Die Kandidaten sind ad-hoc
signiert und nicht notarisiert. Falls Gatekeeper blockiert, die App unter
Systemeinstellungen → Datenschutz & Sicherheit → Dennoch öffnen erlauben.

Der Workflow 'Validate installation candidate' baut dieselben Tests und das DMG auf einem
macOS-26-Runner mit Xcode 26. Er veröffentlicht keine Release-Version. Die Workflow-Konfiguration
ist lokal geprüft; ein Lauf auf GitHub wurde in dieser Sitzung nicht ausgelöst.

## Ergänzung vom 14. November: Tastatureingabe

Das dekorative Pfeilfenster konnte den Tastaturfokus vom Übersetzungsfeld übernehmen.
Es verwendet nun ein eigenes Panel, das weder Key- noch Main-Fenster werden kann.
Das Eingabefeld akzeptiert den ersten Mausklick und kann den Panel-Fokus anfordern.

Im korrigierten Universal-Build wurde echte Tastatureingabe nach Öffnen über
Option+Shift+T und über einen Menüleistenklick geprüft, ohne den Text per
Accessibility zu setzen. Der Fokus lag jeweils im Textfeld; Eingabe und
Zeichenzähler wurden aktualisiert. Löschen leerte beide Felder. Alle 30 Tests
und die Bundle-/Signaturprüfung bestanden erneut.

## Noch ausstehender Test auf macOS 26

1. Einen Mac oder eine VM ohne SwiftTranslate-Einstellungen und ohne Englisch-/Deutsch-Pakete verwenden.
2. DMG öffnen, App nach Programme kopieren und starten. App-Version und macOS-Version festhalten.
3. Im Onboarding beide Sprachdownloads in Apples Dialog starten. Erst nach der Installation abschließen.
4. Internetverbindung trennen. „The appointment starts at three in the afternoon.“ übersetzen.
   Erwartet ist eine sinngemäße deutsche Übersetzung, ohne erneuten Download-Dialog.
5. App beenden und erneut öffnen. Mit einem neuen Satz weiter übersetzen; Onboarding darf nicht erneut erscheinen.
6. In einem separaten Durchlauf den Download abbrechen oder ohne Installation schließen.
   Eine Wiederholung muss möglich sein; keine falsche „Bereit“-Anzeige.

Erst nach diesen Nachweisen ist das Fertigstellungskriterium vollständig erfüllt.

Lokaler Kandidat: .build/distribution/first-run-candidate/SwiftTranslate.dmg.
Nachweise: .build/distribution/acceptance/first-translation.png und after-restart.png.
