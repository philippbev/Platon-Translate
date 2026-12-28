# Platon Translate: Bausteine und Regeln

Auszug aus dem Designsystem, Stand 26.12.2026, Palette Rußtinte. Farben und Maße stehen in tokens.json.

Platon Translate ist ein Übersetzer in der Menüleiste des Mac. Diese Seite hält fest, wie die App aussieht und spricht. Name, Farben, Silhouette und Icon gehören zum Thema **Platon** und sind in der App umgesetzt.

## Drei Grundsätze

- **Mac zuerst.** Fenster, Menüs, Schalter und Knöpfe kommen vom System. Gestalte über Farbe, Schrift und Abstand, zeichne keine eigenen Bedienelemente.
- **Der Text ist die Oberfläche.** Original und Übersetzung sind das Größte im Fenster. Alles andere tritt zurück.
- **Nichts Überflüssiges.** Keine Linienraster, Verläufe, Glitzersymbole, Emojis oder Werbesätze. Ein Status erscheint nur, wenn er Aufmerksamkeit braucht.

## Das Thema Platon

Im Mittelpunkt steht die Silhouette Platons in der Menüleiste. Alles andere ist Rußtinte auf hellem Grund: Schwarz, Weiß und neutrales Grau. Grün, Olive und andere Akzentfarben, Säulen, Mäander, Pergament und griechisch verkleidete Buchstaben gehören nicht dazu.

## Name und App-Icon

- Die App heißt **Platon Translate**, ausgeschrieben und in zwei Wörtern.
- Das App-Icon ist `app-icon.png`: die Silhouette aus der Menüleiste, weiß auf `soot`. Nicht beschneiden, spiegeln oder umfärben.

## Farbe

- Setz Text in `ink` auf `panel` und `surface`, Nebentext und Symbole in `ink-muted`.
- `accent` ist der stärkste Kontrast im Fenster, keine bunte Farbe. Nimm sie für den Hauptknopf, die Auswahl, Schalter, Cursor, Fokusring und Links, mit höchstens einer gefüllten Fläche je Ansicht.
- Text auf `accent` steht in `on-accent`. In Dunkel ist das eine dunkle Farbe, kein Weiß.
- `danger` kommt immer mit Symbol oder Wort.
- `soot` und `marble` gehören dem Icon und der Titelfläche.
- Lege `accent` als Akzentfarbe der App an. Wer in den Systemeinstellungen eine eigene Akzentfarbe gewählt hat, behält sie.
- „Transparenz reduzieren“ und „Kontrast erhöhen“ gelten weiter. Bei erhöhtem Kontrast bekommt `surface` eine Kontur in `ink-muted`.

## Schrift

- **New York** nur für Original und Übersetzung: `text-short` bis 90 Zeichen, sonst `text-long`.
- **SF Pro** für alles andere: `title`, `headline`, `body`, `callout`, `footnote`.
- Hol beide im Code über `NSFont.systemFont` und `withDesign(.serif)`. Sie gehören Apple und liegen deshalb nicht als Datei bei. Im Browser springt je nach Gerät Source Serif 4 oder Georgia ein.

## Raum und Form

- Das Fenster ist `panel-width` breit, mit `margin` rundum.
- Ecken laufen konzentrisch: `radius-panel` minus `margin` ergibt `radius-surface`.
- Trenne mit Fläche und Abstand. Linien (`line`) gibt es nur in den Einstellungen.
- Den Schatten zeichnet das System.

## Bewegung

- 0,2 s, weich auslaufend, für Größe, Überblendung und das Kopieren-Symbol.
- „Übersetzt…“ erst nach 0,7 s.
- Bei „Bewegung reduzieren“ springt alles direkt in den Endzustand.

## Sprache in der App

- Deutsch mit du, kurz und ruhig: „Schon in LM Studio? Dann wähle den Ordner.“
- Sag, was passiert ist und was hilft: „Übersetzung fehlgeschlagen. Bitte erneut versuchen.“
- Knöpfe sind ein Wort, wenn eines reicht: „Merken“, „Nein“, „Laden“.
- Kein „KI“, kein „magisch“, keine Ausrufezeichen. Das Modell heißt beim Namen: „Gemma ist bereit“.

## Symbole

- Nimm SF Symbols in normaler Stärke: `arrow.left.arrow.right`, `clock`, `document.on.document`, `checkmark`, `chevron.backward`, `exclamationmark.triangle`. Die Vorschauen hier zeigen nachgezeichnete Platzhalter.
- Die Menüleiste zeigt die Silhouette aus `MenuBarIcon`, einfarbig.


---

## Baustein: TranslatorPanel

Das Fenster unter dem Symbol in der Menüleiste: links das Original, rechts die Übersetzung auf eigener Fläche.

**Aufbau:** `LanguageBar`, darunter `TextColumns`, darin `SuggestionRow` und `ResultBar`. Breite `panel-width`, Rand `margin`, Ecken `radius-panel`. Die Höhe folgt dem längeren der beiden Texte.

- Trenne die Spalten nur über `surface`, nie mit Linien, Rahmen oder Raster. Genau das sah nach Windows aus.
- Halte Beschriftung und Text auf derselben linken Kante (`text-inset-x`).
- Lass die Oberkante stehen, wenn das Fenster wächst: 0,2 s, bei „Bewegung reduzieren“ sofort.
- Überlass Schatten und Glas dem System. Der Schatten hier ist nur für die Vorschau.

**Code:** `PopoverPanel.swift`, `MenuBarView.swift`


---

## Baustein: LanguageBar

Beide Sprachen stehen direkt über ihrem Text, dazu Tauschen und Verlauf.

- Sprachnamen in `body` und `ink`, Symbole in `ink-muted`.
- Kein Rahmen um das Menü, nur der kleine Pfeil.
- Jedes Symbol braucht einen Tooltip und einen Namen für VoiceOver.

**Code:** `LanguageBar` in `MenuBarView.swift`


---

## Baustein: TextColumns

Original und Übersetzung in derselben Schrift und Größe, damit die Zeilen auf einer Höhe bleiben. Vorschau: leer und Fehler.

- Bis 90 Zeichen ohne Umbruch `text-short`, sonst `text-long`. Das Original entscheidet für beide Seiten.
- Beide Seiten in `ink`. Graues Original wirkt wie gesperrt.
- Höhe von `text-min-height` bis `text-max-height`, danach scrollen.
- Platzhalter auf `panel` in `placeholder`, auf `surface` in `ink-muted`.

**Code:** `TextColumns` in `MenuBarView.swift`, `MultilineTextField.swift`


---

## Baustein: UpdateRow

Eine Zeile unter den Texten, wenn es eine neue Version gibt: „Version 1.2 ist da.“ und „Aktualisieren“.

- Text in `ink-muted`, Knopf in `field`. Kein Punkt am Symbol, kein Dialog, keine Mitteilung.
- Eine fehlgeschlagene Suche steht nur in den Einstellungen.

**Code:** `UpdateRow` in `MenuBarView.swift`, `Updater.swift`


---

## Baustein: SuggestionRow

Fragt nach einer Korrektur, ob die App sich das Wort merken soll.

- Das korrigierte Wort liegt auf `highlight`.
- Das Ausgangswort steht in einem kleinen Feld (`field`, `radius-field`) und lässt sich ändern.
- „Merken“ ist der einzige gefüllte Knopf im Fenster. Return bestätigt.
- Nie als Dialog oder Meldung zeigen, die Zeile bleibt in der Übersetzung.

**Code:** `SuggestionRow` in `MenuBarView.swift`


---

## Baustein: ResultBar

Letzte Zeile der Übersetzung mit Status links und Kopieren rechts.

- Zeig nur, was Aufmerksamkeit braucht. Läuft alles normal, bleibt links leer.
- „Übersetzt…“ erst nach 0,7 s, sonst flackert es.
- Die Zeile ist immer da, damit nichts springt.
- Status in `callout` und `ink-muted`, Fehler mit Warnsymbol.

**Code:** `ResultBar` in `MenuBarView.swift`


---

## Baustein: HistoryList

Frühere Übersetzungen, im selben Fenster statt in einem eigenen. Vorschau: ausgewählt, Maus darüber, normal.

- Zwei Zeilen je Eintrag, einzeilig gekürzt, Höhe `row-height`, keine Trennlinien.
- Auswahl auf `accent` mit `on-accent` und `on-accent-muted`, Maus darüber auf `surface`.
- Pfeiltasten und Return oder ein Klick holen den Eintrag zurück, Esc schließt.

**Code:** `HistoryView.swift`


---

## Baustein: Buttons

Systemknöpfe in zwei Größen: groß für die Einrichtung, klein im Fenster und in den Einstellungen.

| Art | SwiftUI | Einsatz |
|---|---|---|
| Hauptknopf | `.borderedProminent` | eine Handlung je Ansicht, reagiert auf Return |
| Ruhig | `.bordered` | alles andere |
| Symbol | `.accessoryBar` | Tauschen, Verlauf, Kopieren |
| Link | `.link` | „Gemma einrichten…“ in der `ResultBar` |

- Beschrifte mit einem Verb: „Merken“, „Laden“, „Sichern“. Auslassungspunkte nur, wenn noch ein Dialog folgt.
- Setz `.tint` auf `accent` statt eigene Knöpfe zu zeichnen.


---

## Baustein: MenuBarIcon

Die Silhouette Platons, einfarbig, groß und in Originalgröße 18 pt.

- Einfarbig und als Template-Bild, damit macOS es selbst färbt.
- Keine Farbe und keine Marmorstruktur in der Menüleiste.
- Fugen mindestens 0,7 pt breit, sonst laufen sie auf einfachen Bildschirmen zu.

Die Zeichnung ist `silhouette.svg` in der Gruppe „Menueleiste“.


---

## Baustein: SetupPage

Gemeinsamer Aufbau aller Einrichtungsschritte: Symbol, Überschrift, ein Satz, Knöpfe unten rechts.

- Überschrift in `title`, Text in `body` und `ink-muted`, Rand `setup-padding`.
- Der Hauptknopf steht ganz rechts, der Ausweg links daneben.
- Links steht das App-Icon mit 56 pt.

**Code:** `SetupPage` in `OnboardingView.swift`


---

## Baustein: SettingsForm

Einstellungen als gruppiertes Systemformular mit drei Reitern: Allgemein, Wörter, Modell.

- Nimm `Form` mit `.formStyle(.grouped)` und die Toolbar-Reiter des Systems, zeichne nichts nach.
- Breite 500 pt. Das Fenster nimmt Titel und Höhe des Reiters an.
- Eine Wortvorliebe liest sich als Regel: „Termin → meeting“, darunter „Statt ‚appointment‘“.
- Schalter in `accent`, sobald die App ihre Akzentfarbe setzt.

**Code:** `SettingsView.swift`


---

## Zustände und Farben im Code

- Hauptknopf und Auswahl: `accent`, Text darauf `on-accent`. In Dunkel ist `on-accent` dunkel; prüfen, ob das System bei `.tint` weißen Text setzt (Weiß auf dem hellen Knopf ist nicht lesbar).
- Maus darüber: Zeile im Verlauf und Symbolknopf auf dem Fenster in `surface`, Symbolknopf auf der Übersetzungsfläche in `field`.
- Deaktiviert: Systemdarstellung.
- Fokus: Systemring in `accent`.
- Korrigiertes Wort: Hintergrund `highlight`, Text `ink`.
- Fehler ohne Übersetzung: Text in `ink-muted` in der Übersetzungsfläche. Fehler mit vorhandener Übersetzung: Warnsymbol und Text in der ResultBar.
