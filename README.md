# Uni-Sheets

**Uni-Sheets ist eine ruhige, helle Lern-App für dein Studium.** Du verknüpfst deinen Uni-Ordner, und die App
sortiert deine Unterlagen, findet die wichtigsten Stichpunkte und Themen in jeder Vorlesung, baut daraus
Lernzettel und Lernkarten und hilft dir mit Klausurterminen, Planung und einem Learning Timer, im Flow zu bleiben.

Alles läuft **komplett offline und lokal**. Es braucht kein Konto, keine Cloud und keine KI
(auf dem Mac kann optional Apples lokales Modell zur Feinpolitur genutzt werden). Deine Dateien werden nie hochgeladen.

> Uni-Sheets gibt es für **macOS** (Swift/SwiftUI) und **Windows** (Electron). Beide Versionen haben denselben
> Funktionsumfang und werden gemeinsam in diesem Repository weiterentwickelt.

## Download und Installation

Die fertigen Apps hängen an jedem [GitHub-Release](../../releases) (werden dort automatisch gebaut):

| System | Datei | Installation |
|---|---|---|
| macOS 15 oder neuer (Apple Silicon) | `Uni-Sheets-macOS-<Version>.dmg` (oder `.zip`) | App in „Programme“ ziehen. Beim ersten Start meldet macOS, dass die App nicht geprüft werden kann: dann Systemeinstellungen › Datenschutz & Sicherheit › **Dennoch öffnen** (Rechtsklick → Öffnen reicht seit macOS 15 nicht mehr) |
| Windows 10/11 (64 Bit) | `Uni-Sheets-Windows-<Version>-setup.exe` (Installer) oder `…-portable.exe` | Datei starten. Bei der SmartScreen-Warnung „Weitere Informationen“ → **Trotzdem ausführen** |

Die Apps sind **nicht signiert** (kein Entwicklerzertifikat). Das ist für den privaten Gebrauch und zum Weitergeben
an Kommilitonen in Ordnung, die Warnungen beim ersten Start sind normal.

## So benutzt du Uni-Sheets

1. **Uni-Ordner verknüpfen.** Auf dem Start-Canvas die große Bubble anklicken oder per Rechtsklick „Uni-Ordner verknüpfen“ wählen.
   Ordner wie `Inhalt`, `1. Semester` … `5. Semester`, `Praxissemester`, `Sonstiges` erscheinen als Bubbles.
   Tiefere Ordner erscheinen erst, wenn du in den Ordner hineingehst. Versteckte Ordner (z. B. alte, versteckte Verknüpfungen) bleiben unsichtbar.
2. **Modul öffnen.** Ein Ordner im Semester wird automatisch zum Modul. Die App liest alle PDFs (auch Scans per OCR),
   Präsentationen, Word-Dateien und Bilder und legt die Analyse ab. Beim ersten Einlesen darf es etwas dauern.
3. **Lernen.** Links wählst du Vorlesungen und Themen, rechts siehst du das Original-PDF. Mit **Stichpunkte** (Strg/⌘+K)
   öffnet sich daneben die Stichpunkt-Karte mit Zusammenfassung, Definitionen, Formeln und Schlüsselbegriffen.
   Mit den Pfeiltasten ←/→ blätterst du Seite für Seite, mit Strg/⌘ + / − / 0 oder Strg + Mausrad zoomst du.
   Über der PDF markierst du Text (**Textmarker**), zeichnest (**Stift**), schreibst **Kommentare**, setzt **Lesezeichen** und
   verknüpfst **Mitschriften** (Foto, Scan oder PDF deiner Handschrift). Rechtsklick auf einen Titel in der Seitenleiste:
   umbenennen, eigenen Abschnitt anlegen oder ausblenden. Alles Eigene findest du im Tab **Lesezeichen**.
4. **Vorbereiten.** Im Tab **Lernzettel** findest du Überblick, Formelsammlung, Begriffe, Klausur-Schwerpunkte,
   Übungen und Lernkarten. Im Tab **Planung** trägst du Vorleistungen, Abgaben und Notizen ein.
5. **Fokussieren.** Der Learning Timer läuft oben rechts mit deiner Lern- und Pausenzeit und gibt ein Signal.
6. **Optional: lokale KI.** Einstellungen › **Lokale KI** führt in drei Schritten durch die Einrichtung (siehe unten).
   Danach entstehen im Hintergrund deutlich bessere Zusammenfassungen, Stichpunkte, Begriffe, Klausur-Schwerpunkte und Lernkarten.

Neue Dateien in den verknüpften Ordnern werden automatisch erkannt und im Hintergrund ergänzt.
Bereits analysierte, unveränderte Dateien werden nicht erneut gelesen (auch nicht bei „Alle Dateien analysieren“).

## Lokale KI einrichten (optional)

Uni-Sheets funktioniert ohne KI vollständig. Mit einem kleinen KI-Modell auf deinem Rechner werden die Lernnotizen und Karten
deutlich besser, auch bei Scans, Fotos, Tafelbildern, Diagrammen und Formeln. Alles bleibt auf deinem Rechner.

1. **Ollama installieren und öffnen.** Kostenlos unter [ollama.com/download](https://ollama.com/download)
   (macOS alternativ `brew install --cask ollama-app`, Windows `winget install Ollama.Ollama`). Ollama sitzt danach als Lama-Symbol
   in der Menüleiste bzw. im Infobereich; dort siehst du, ob es läuft, und kannst es beenden. Wer lieber eine grafische Oberfläche
   für Modelle möchte, nimmt [LM Studio](https://lmstudio.ai) (in Uni-Sheets „LM Studio / OpenAI-kompatibel“ wählen).
2. **Modell wählen.** Uni-Sheets empfiehlt passend zu deinem Arbeitsspeicher ein Modell mit Bildverständnis:
   Qwen 3.5 · 2B (ab 8 GB), **Qwen 3.5 · 4B (ab 16 GB, empfohlen)**, Qwen 3.5 · 9B (ab 24 GB, beste Qualität), Gemma 4 · E4B.
   Welches Modell auf deinen Rechner passt, zeigt [canirun.ai](https://www.canirun.ai); weitere Modelle mit Bildverständnis
   findest du bei [Ollama](https://ollama.com/search?c=vision).
3. **Herunterladen und testen.** Ein Klick lädt das Modell (mit Fortschritt) und ein kurzer Probelauf misst die Antwortzeit.

Danach wertet Uni-Sheets im Hintergrund Datei für Datei aus (das geöffnete Modul zuerst); den Fortschritt zeigt die Pille
oben rechts. Unter **Modelle verwalten** lädst, wechselst, gibst frei (Arbeitsspeicher) und löschst du Modelle, ganz ohne Terminal.
Mit dem Schalter **KI / Original** siehst du jederzeit die Fassung der eingebauten Analyse.

**Welches Modell ist das beste für mich?** Unter **Bestes Modell finden** gibt Uni-Sheets jedem installierten Modell dieselbe
Probe-Unterlage (Text und eine Folie mit Schaltplan, deren Inhalt nur im Bild steht) und bewertet Aufbau, Inhalt, exakte Formeln,
Bildverständnis und Tempo auf deinem Rechner. Die Liste unter **Modelle verwalten** schätzt jedes Modell zusätzlich ein
(gut geeignet, eingeschränkt, nicht nutzbar) und sagt, warum, z. B. „sehr klein“, „ungepackt (BF16)“ oder „lässt sich nicht laden“.
Unter **Feinabstimmung** wählst du Schnell, Ausgewogen (empfohlen), Gründlich oder eigene Werte (Kontextlänge, Bildauflösung,
Bilder je Anfrage, Nachdenken). In Ollama selbst musst du nichts umstellen: Uni-Sheets schickt Kontextlänge, Speicherzeit und
Nachdenken bei jeder Anfrage mit. „Expose Ollama to the network“ bleibt am besten aus.

**Bilder und Diagramme in PDFs:** Seiten mit Abbildungen, Diagrammen, Schaltplänen, Tabellen als Grafik oder Scans erkennt
Uni-Sheets von selbst und gibt sie als Seitenbild an das Modell (sofern es Bilder versteht). So landen auch Inhalte, die nicht als
Text in der PDF stehen, in Zusammenfassung, Stichpunkten, Erklärungen und Karten. Logos und Folienhintergründe zählen nicht mit.

**Fragen an deine Unterlagen (Modul-Chat):** Ist die lokale KI eingerichtet, erscheint im Modul rechts neben
„Unterlagen | Lernzettel | Lesezeichen | Planung“ ein Sprechblasen-Symbol (⌘J bzw. Strg+J). Es öffnet ein schwebendes Fenster über
dem Dokument, das du am Kopf frei verschieben kannst. Die KI antwortet aus den Unterlagen des Moduls und nennt die Stellen;
ein Klick auf eine Quelle öffnet die Seite. Mit „Geöffnete Datei“ fragst du nur zur gerade offenen Datei, Fragen wie „Was bedeutet
diese Formel?“ beziehen sich auf die angezeigte Seite. Steht etwas nicht in den Unterlagen, sagt die KI das und kennzeichnet
Allgemeinwissen. Den Text dafür legt die Analyse schon beim Einlesen an; Module, die vorher analysiert wurden, holt Uni-Sheets im Hintergrund
nach. Bei gescannten Seiten helfen die erkannten Themen und Stichpunkte, dazu der Überblick jeder Datei. Chats bleiben je Modul gespeichert, und zwar nur im
Uni-Sheets-Datenordner (`Chats/`), nie im Modulordner.

**Modul-Wissen:** Je Modul kann es eine Datei `Kontext/…/Modul.md` im Uni-Sheets-Datenordner geben (Eckdaten, Klausur, Aufbau,
Begriffe, Formeln, Kurzbeschreibung, Notizen). Der Modul-Chat liest sie als Überblick mit. Unter jeder Antwort legt **Merken**
die Antwort als belegte Notiz ab (`- Aussage (Datei, S. n; Modell, Datum)`); fehlt die Datei, legt Uni-Sheets sie an. Der
Nachtlauf schreibt, wenn sich im Modul etwas geändert hat, die Kurzbeschreibung (nur solange sie ein Entwurf oder KI-Text ist, nie deinen eigenen Text) und ergänzt
neue, belegte Notizen. Er ändert nur die Abschnitte zwischen `<!-- keep:… -->`; Verwaltungsordner wie Bescheinigungen bleiben
unberührt. Der Kontext-Ordner gehört zu deinen Daten und kommt nie ins Repository.

**Modelle je Aufgabe:** Unter **Modelle je Aufgabe** wählst du getrennt, welches Modell tagsüber neue Dateien auswertet (schnell),
welches im **Nachtlauf** arbeitet (gründlich, z. B. ein größeres Modell) und welches im **Chat** antwortet. Modelle, die du im Terminal installierst
(`ollama pull …`), erscheinen nach wenigen Sekunden von selbst, mit dem Hinweis „Neu installiert“ und „Jetzt testen“.
Der Vergleich unter **Bestes Modell finden** prüft neben Aufbau, Inhalt, Formeln, Bild und Tempo auch Antworten mit Quellen,
Ehrlichkeit bei fehlendem Stoff, ausführliche Lernkarten wie im Nachtlauf und ob das Modell Organisatorisches (Sprechstunde,
Raum, Anmeldung) weglässt. Er zeigt eine Qualität von 0 bis 100, schätzt, wie viele Dateien das Modell nachts je Stunde schafft,
und empfiehlt je Aufgabe ein Modell („Alle übernehmen“). Die Ergebnisse bleiben gespeichert; „Nur neue testen“ prüft nur
dazugekommene Modelle und solche mit älterem Test. Unter dem Nachtmodell schlägt Uni-Sheets ein größeres Modell vor, das zum
Arbeitsspeicher passt (z. B. Qwen 3.5 · 9B, ab 32 GB Qwen 3.5 · 27B); geladen wird es erst auf Klick.

**Nachts auswerten lassen:** Unter **Geplanter Durchlauf** legst du einen Zeitraum fest, z. B. 01:00 bis 07:00. Dann wertet die KI
in dieser Zeit neue, geänderte und unvollständige Dateien aus; ist nichts offen, lädt sie gar kein Modell. Optional nur in diesem Zeitraum (tagsüber bleibt der Rechner frei), gründlicher als
tagsüber, mit wach gehaltenem Rechner, und einmalig „alles neu auswerten“ (z. B. nach einem Modellwechsel). Mit **Tiefenanalyse**
wertet das Nachtmodell diese Dateien ausführlich aus (längere Zusammenfassungen, mehr Stichpunkte und Begriffe, ohne
Organisatorisches, Gliederungsfolien und Wiederholungen). **Ausführliche Lernkarten vorbereiten** legt je Datei Karten mit
erklärenden Antworten bereit. Unter „Lernkarten › Aus Unterlagen › Lokale KI“ zeigt **Vorbereitete ansehen** sie ohne Wartezeit: Frage,
Antwort und Seite je Datei, mit Haken zum Abwählen. In deine Stapel kommen sie erst, wenn du auf „übernehmen“ klickst; dasselbe gilt
für frisch erzeugte KI-Karten.
**Modul-Wissen verbessern** pflegt nach jedem Modul dessen `Modul.md` (siehe oben). Das Fenster von
Uni-Sheets muss dafür offen sein (minimiert reicht) und der Rechner eingeschaltet am Netzteil hängen. **Sperren und Zuklappen ist
erlaubt:** Steht etwas an, hält Uni-Sheets den Rechner ab 6 Stunden vor Beginn wach, auch zugeklappt, und lässt ihn schlafen, sobald
alles fertig ist. War die App vorher nicht offen, läuft nachts nichts. Außerhalb des Zeitraums
startet „Jetzt trotzdem auswerten“ sofort. Vor jedem Durchlauf startet Uni-Sheets bei Bedarf Ollama und prüft, ob sich das
Nachtmodell laden lässt. Passt es nicht in den Speicher, übernimmt für diese Nacht das nächstkleinere geeignete Modell. Was
passiert ist, steht unter „Letzter Nachtlauf“ und in `Logs/Nachtlauf.log`.

**Nur am Netzteil, nur mit offener App:** Die KI-Auswertung (im Hintergrund, im Nachtlauf, beim Modellvergleich und beim Erzeugen
neuer Karten) startet und läuft nur, solange das Fenster von Uni-Sheets offen ist und der Rechner am Netzteil hängt. Ziehst du das
Netzteil ab oder schließt das Fenster, bricht sie sofort ab, gibt den Arbeitsspeicher frei und macht am Netzteil von selbst weiter;
fertige Dateien bleiben gespeichert. Wer trotzdem auf Akku auswerten will, muss eine Warnung bestätigen. Das gilt nur für diesen
einen Lauf, nie für den Nachtlauf, und **bei 20 % Akku stoppt die KI automatisch**. Chat und einzelne Erklärungen gehen auch auf
Akku. Uni-Sheets weckt den Rechner nicht und startet nicht von selbst; das frühere „Nachtlauf absichern“ gibt es nicht mehr, die
App räumt es auf (auf dem Mac fragt macOS dafür einmal nach dem Passwort).

**Nichts doppelt auswerten:** Uni-Sheets merkt sich den Inhalt jeder Datei als Prüfsumme (SHA-256). Fertig ausgewertete Dateien
überspringt jeder weitere Durchlauf, auch der Nachtlauf, solange sich der Inhalt nicht ändert, auch nach Umbenennen, Verschieben oder
einer Synchronisierung. Wird eine Datei unterbrochen, geht es dort weiter, wo sie stehen blieb. Scheitert sie dreimal, wartet sie auf
eine Änderung oder „Jetzt auswerten“. Wer tagsüber Ausgewertetes nachts noch einmal gründlicher haben will, schaltet das unter
**Geplanter Durchlauf** ein (Standard aus, kostet deutlich mehr Strom). **Markierungen, Kommentare und Lesezeichen** aus dem Viewer fließen in Notizen, Karten und Chat ein. Kommen neue
dazu, ergänzt der nächste Durchlauf nur die betroffenen Seiten.

Was ein Modell liefern soll und wie gute Ergebnisse aussehen, beschreibt die [Anleitung für lokale KI-Modelle](docs/lokale-ki-anleitung.md).

**Speicher für den Nachtlauf freimachen (optional, standardmäßig aus):** Ein großes Nachtmodell braucht oft mehr freien
Arbeitsspeicher, als tagsüber übrig ist. Unter **Speicher für den Nachtlauf** (erscheint, sobald der Durchlauf geplant und
Ollama gewählt ist) schaltest du ein, dass Uni-Sheets zu Beginn des Durchlaufs Programme mit hohem Speicherverbrauch beenden
darf, solange die KI auswertet. Du wählst in einer Liste der laufenden Programme (mit ihrem Speicherverbrauch) selbst, was
beendet werden darf; standardmäßig ist nichts erlaubt. Systemprogramme, Uni-Sheets, Ollama und LM Studio erscheinen nie in der
Liste. Uni-Sheets prüft zuerst, ob für das Nachtmodell genug Speicher frei ist (Modellgröße plus Reserve), und greift nur ein,
wenn das nicht reicht und das Beenden der erlaubten Programme auch wirklich genug freimacht. Es beendet nur sauber (wie ⌘Q
bzw. Fenster schließen), nie mit Gewalt, und nur, wenn du seit zehn Minuten nichts bedient hast; Programme mit ungespeicherten
Änderungen fragen nach, bleiben offen und werden übersprungen. Optional entlädt es vorher andere geladene Ollama-Modelle und
startet beendete Programme am Ende (Zeitraum vorbei oder alles ausgewertet) wieder. Jeder Schritt steht im Protokoll (in den
Einstellungen und als Datei `Logs/Nachtlauf-Speicher.log` im Datenordner).

## Funktionen (macOS und Windows)

> Diese Liste wird bei **jeder neuen Funktion** in beiden Versionen aktualisiert (siehe [PROGRESS.md](PROGRESS.md)).

| Bereich | Funktion |
|---|---|
| **Bubble-Graph** | Eigenes Bubble-Netzwerk, Verbindungen mit leichter Schwingung, Bubbles frei verschiebbar (Position wird gemerkt), Eltern ziehen Unter-Bubbles federnd mit, Zoom-Übergang beim Öffnen, Haupt-Bubble = Uni-Ordner |
| **Optik Windows = macOS** | Die Windows-App folgt dem macOS-Look: Symbole für Ordner, Semester, Module und Dateitypen auf den Bubbles, kleines Typ-Tag darunter, Startseite mit großem Titel, Timer-Bubble oben links (frei beweglich, mit Start-Knopf und Restzeit) und Einstellungen unten links, runde Ebenen-Bubbles mit Überschrift und Pfad, keine Bubble wird unter Titel oder Leiste abgeschnitten |
| **Bubbles verwalten** | Alle Bubbles einer Ebene sind gleich groß, darunter ein kleiner Tag („Modul“, „Semester“, „Ordner“ …), den man per Rechtsklick auf automatisch, aus oder eigenen Text stellen kann. Sortierung je Ebene (A–Z, Z–A, nach Art, neueste zuerst, manuell) per Rechtsklick auf freie Fläche. Bubbles lassen sich ziehen: in die Mitte eines Ordners/Semesters = verschieben, an den Rand einer Bubble = einsortieren (schaltet auf „manuell“). „Aus Uni-Sheets entfernen“ blendet aus (Rückfrage mit „Nicht wieder anzeigen“, in den Einstellungen wieder einschaltbar), per Rechtsklick auf freie Fläche „Entfernte Bubbles wiederholen“. Dateien im Ordner bleiben immer unberührt, der Auto-Scan legt verschobene oder entfernte Bubbles nicht neu an |
| **Anzeige-Ebene und Dateien ohne Endung** | Rechtsklick „Nur diese Bubble in dieser Ebene zeigen“ blendet alle Geschwister aus (z. B. im Praxissemester nur „Mercedes“), über „Entfernte Bubbles wiederholen“ kommen sie zurück. Dateien ohne Endung (z. B. weil Windows/macOS Endungen ausblendet und sie entfernt wurden) werden am Inhalt als PDF, Bild, PPTX oder DOCX erkannt und analysiert |
| **Zoom auf dem Start-Canvas** | Mausrad zoomt zur Mausposition (30–250 %), Ziehen auf freier Fläche verschiebt die Ansicht, Leiste unten rechts mit −, +, 100 % und „Alles zeigen“, Strg/⌘ + / − / 0, Zoomstufe wird gemerkt. macOS zusätzlich: Pinch zum Zoomen, Wischen mit zwei Fingern zum Verschieben |
| **Zurücksetzen** | „Uni-Ordner trennen“ (Rechtsklick auf die Haupt-Bubble oder Einstellungen): Verknüpfung lösen, Analysen und Lernstand bleiben gespeichert und sind beim erneuten Verknüpfen desselben Ordners wieder da. „App komplett zurücksetzen“ (Einstellungen): löscht alle Daten der App und startet neu. Deine Dateien bleiben immer unverändert |
| **Ordnerverknüpfung** | Manuell oder per Auto-Scan mit echten Ordnern/Dateien verknüpfen, Rechtsklick legt neue (virtuelle oder verknüpfte) Bubbles an, Semester/Module werden erkannt, die Ordnerstruktur wird so übernommen, wie sie auf der Platte liegt (versteckte Einträge wie versteckte Junctions/Links auf alte Pfade werden ignoriert, sichtbare Links verfolgt), fehlende Ordner bleiben als „fehlt“ markiert, Live-Überwachung neuer Dateien |
| **Navigation** | Durchgängige Breadcrumb-Leiste (`Uni-Sheets › Inhalt › 5. Semester › Modul`) in eigener Zeile über dem Inhalt (verdeckt keine Bubbles), Zurück per Tastenkürzel, Sammel-Bubble „Dateien“ |
| **Offline-Analyse** | PDF-Text mit Schriftgrößen-Hierarchie für Überschriften und Themen, OCR für Scans und Bilder, Schlüsselbegriffe (TF-IDF/TextRank), Definitionen, Formeln, Stichpunkte je Thema (ohne Pseudo-Begriffe wie „Abb. 1“, „Beispiel:“ oder „Hinweis“), PPTX/DOCX als Fallback, automatische Erkennung strukturierter (VL1, Vorlesung 2 …) und unstrukturierter Module |
| **Modul-Viewer** | Seitenleiste mit Vorlesungen, Themen und Suche, Klick springt zur Seite im PDF, Seitenleiste folgt beim Scrollen, Split-Screen mit Stichpunkt-Karte (Größe verschiebbar), Tabs Unterlagen · Lernzettel · Lesezeichen · Planung (Strg/⌘ 1–4) |
| **PDF-Werkzeuge** | Seiten blättern mit ←/→, **Anzeigemodus „Füllen“ (Seitenbreite füllt den Rahmen) oder „Ganze Seite“ (genau eine Seite, immer vollständig sichtbar, mit ←/→ oder den Pfeilknöpfen blättern; der Modus wird gemerkt, der Zoom bezieht sich auf die jeweilige Einpassung)**, Zoom (Strg/⌘ + / − / 0, Strg + Mausrad, Pinch auf dem Mac, Leiste mit Prozentanzeige), **Textmarker** (5 Farben, Text auswählen), **Stift** (5 Farben), **Radierer**, Rückgängig (Strg/⌘+Z), **Kommentare** wie in Word, aber nur als kleines Symbol auf der Seite (Klick öffnet ein kleines Fenster, keine Seitenleiste), Rechtsklick-Menü auf der Seite. Die PDF-Datei wird nie verändert, alles liegt lokal neben der App-Datenbank |
| **Modul-Seitenleiste anpassen** | Alles in der Modulansicht ist manuell anpassbar: **Dateien per Drag & Drop** in einen anderen Abschnitt ziehen oder vor/hinter eine andere Datei setzen, **Abschnitte ziehen** und umsortieren, Rechtsklick auf Datei oder Abschnitt: umbenennen, nach oben/unten, „Verschieben nach …“, in neuen Abschnitt verschieben, **aus der Zusammenfassung entfernen** (die Datei auf der Festplatte bleibt unberührt). Eigene Abschnitte (z. B. „Praktikum“, „Altklausuren“) anlegen, ausgeblendete Dateien/Abschnitte über das Optionen-Menü wieder einblenden, Reihenfolge oder gesamte Anordnung zurücksetzen. Die Anordnung gilt auch für Lernzettel und Lernkarten-Erzeugung, überlebt jede Neuanalyse und ist mit Strg/⌘+Z rückgängig zu machen |
| **Titel & Abschnitte** | Themen in der Seitenleiste per Doppelklick/Rechtsklick umbenennen, eigene Abschnitte und Unterabschnitte anlegen (auch in Dateien ohne erkannte Themen), falsche Themen ausblenden und wiederherstellen. Neuanalysen überschreiben das nicht |
| **Lesezeichen** | Lesezeichen pro Seite (rotes Band auf der Seite, Symbol in der Seitenleiste) und eigener Tab **Lesezeichen** mit allen Lesezeichen, Markierungen, Kommentaren und Mitschriften des Moduls (filterbar, Klick springt zur Stelle) |
| **Mitschriften** | Handschriftliche Mitschriften (Foto, Scan, PDF) importieren, per Knopf, Rechtsklick auf die Seite oder Drag & Drop auf eine Seite; sie werden mit der Seite oder einer markierten Stelle verknüpft, erscheinen als Büroklammer auf der Seite und öffnen sich daneben im Panel. Das Original bleibt unverändert, die App legt eine Kopie ab |
| **Klausurtermin** | Im Modul-Header editierbar, automatische Erkennung aus PDF oder Bild (Prüfungsplan, Screenshot, auch per Drag & Drop; Pläne im Semesterordner neben dem Modul werden gefunden, auch Tabellen mit zerfallenen Zellen), Countdown, Export in den Kalender (macOS: Apple Kalender, Windows: `.ics`-Datei) |
| **Formelsammlung als Datei** | Im Lernzettel „Formelsammlung im Modulordner ablegen“ schreibt `Formelsammlung <Modul>.md` direkt in den Modulordner (nur auf Knopfdruck, wird bei erneutem Klick überschrieben, die Analyse ignoriert `.md`-Dateien) |
| **Struktur von null & Organisieren** | Rechtsklick › „Organisieren / Struktur anlegen …“: grober Entwurf als eingerückte Liste wird zu echten Ordnern + Bubbles (Reihenfolge wie geschrieben, „(Semester)/(Modul)/(Ordner)“ am Zeilenende optional), Baum mit Art (Ordner/Semester/Modul), Start-Canvas-Sichtbarkeit und Ein-/Ausblenden, „+ Ordner“ und „Dateien einspielen …“ (kopiert, überschreibt nie). Module mit Dateien aus mehreren Semester-Ordnern werden automatisch nach Semester getrennt (abschaltbar) |
| **Dateiendungen ausblenden** | Einstellung (Standard an): Bubbles zeigen „Skript“ statt „Skript.pdf“. Nur Anzeige, Dateien bleiben unberührt, umbenannte Bubbles bleiben wie sie sind |
| **Anki-Paket importieren** | Lernkarten › Importieren › „Anki-Paket (.apkg) wählen …“: Texte, Tags und Lückentext werden übernommen, Bilder/Ton erscheinen als Platzhalter (Export in Anki mit „ältere Versionen unterstützen“) |
| **Analyse-Anzeige & OCR-Schutz** | Solange die Analyse läuft, zeigt eine Pille oben rechts Fortschritt und Speicherbedarf der App (ab 4 GB orange); OCR bricht nach 90 s je Seite ab, statt zu hängen |
| **Planung** | Modul-Notizen, freie Termine (Vorleistung, Praktikum, Abgabe …) mit Datum, Uhrzeit, Ort und Notiz, Terminordner mit Dateizuordnung (verschieben bzw. kopieren, mit „Rückgängig“) |
| **Lernzettel** | Überblick mit Zusammenfassung des ganzen Moduls (Themen und ein Abschnitt je Vorlesung), Kapitel mit Kurzfassungen, Formelsammlung, Begriffe, Klausur-Schwerpunkte, Übungen mit Aufgaben-Gliederung, Klausurhinweise, Inhaltsverzeichnis, Fortschritt je Thema, Markdown-Export |
| **Lernkarten** | Wie Anki: Stapel und Gruppen (z. B. je Semester) mit eigenem Titel, Wiederholung nach dem Anki-Verfahren (Nochmal/Schwer/Gut/Leicht mit Intervallvorschau, Lernschritte, Tageslimits, Rückgängig), einfache, beidseitige und Lückentext-Karten, Karten-Browser mit Suche, Statistik, Import von Anki-Text/CSV, Export, Erinnerungen je Stapel oder Gruppe (Windows: die App bleibt beim Schließen im Infobereich/Tray, solange eine Erinnerung eingeschaltet ist; „Beenden“ im Tray-Menü beendet sie), Lesezeichen-Tab, Karten automatisch aus deinen Unterlagen (nur sinnvolle Begriffe und benannte Formeln) oder per KI (kleine Schaltfläche ✦: Prompt kopieren, Antwort importieren). Lernkarten-Bubble per Rechtsklick auf dem Start-Canvas |
| **Learning Timer** | Frei wählbare Lern- und Pausenzeit, optional lange Pause, Signal visuell (Fenster hellt auf), akustisch oder audiovisuell, kompakte Anzeige mit Pause/Play/Skip |
| **Lokale KI (optional)** | Ollama oder LM Studio mit einem kleinen Modell auf dem eigenen Rechner (empfohlen Qwen 3.5 · 4B). Einrichtung in 3 Schritten mit Anleitung, Modellempfehlung nach Arbeitsspeicher, Link zu [canirun.ai](https://www.canirun.ai), Download mit Fortschritt und Probelauf. Im Hintergrund nach der eingebauten Analyse: Kurzfassungen, Stichpunkte, Fachbegriffe, Klausur-Schwerpunkte und Überblick je Datei, Seitenbilder für Scans, Fotos, Diagramme und Formeln. Lernkarten „Lokale KI ✦“ im Dialog „Karten erzeugen“ (ohne Doppelte), „In eigenen Worten erklären“ in der Stichpunkt-Karte, **Modul-Chat** (schwebendes, verschiebbares Fenster, Antworten mit Quellen und Sprung zur Seite, Chats je Modul lokal im Datenordner), Schalter KI/Original, Modellverwaltung (laden, wechseln, Arbeitsspeicher freigeben, löschen) mit Einschätzung je Modell, „Bestes Modell finden“ (Qualität, Antworten mit Quellen, Ehrlichkeit, ausführliche Lernkarten, nichts Überflüssiges, Tempo, Ladezeit und Dateien je Stunde nachts), **Modul-Wissen** (`Kontext/…/Modul.md` im Datenordner: Chat liest es, „Merken“ legt belegte Notizen ab, der Nachtlauf verbessert es), **Modelle je Aufgabe** (tagsüber, nachts, Chat; per Terminal installierte Modelle erscheinen von selbst), Feinabstimmung (Schnell/Ausgewogen/Gründlich/Eigene), Hinweise zu den Ollama-Einstellungen, **geplanter Durchlauf** (z. B. nachts von 01:00 bis 07:00, wahlweise nur dann, gründlich, Tiefenanalyse, vorbereitete ausführliche Lernkarten, Modul-Wissen verbessern, Rechner wach halten auch zugeklappt, einmal alles neu, **Speicherverbraucher im Nachtlauf beenden**: nur auf Wunsch, nur erlaubte Programme, sauber, mit Prüfung des freien Speichers, Neustart danach und Protokoll). Seiten mit Abbildungen, Diagrammen und Scans werden erkannt und als Bild ausgewertet. Unterlagen verlassen den Rechner nicht. Fertige Dateien werden übersprungen, solange sich ihr Inhalt nicht ändert, unterbrochene machen am Zwischenstand weiter; Markierungen und Kommentare fließen ein; KI-Formeln mit Bedeutung und Einheiten; Nachprüfung gegen den Quelltext; **Akkuschutz** (läuft nur bei offener App am Netzteil, auf Akku nur nach Warnung für einen Lauf, automatischer Stopp bei 20 %), Ersatzmodell bei zu wenig Speicher und Protokoll im Nachtlauf |
| **Einstellungen** | In Tabs: Allgemein, Darstellung, Lokale KI, Daten, Datenschutz. Hell/Dunkel/System, Akzentfarbe (hervorgehobene Schaltflächen bleiben in jeder Farbe und in Hell wie Dunkel lesbar), Kontrast, Glow-Intensität, Startbildschirm, Bewegung reduzieren, Live-Sync, Analyse aller Dateien, Uni-Ordner trennen, App zurücksetzen |
| **Übertragen** | Einstellungen › „Übertragen“: kompakte `.unisheets`-Datei mit Aufbau, Lernstand, Planung, Klausurterminen und Einstellungen, in beide Richtungen zwischen macOS und Windows. Beim Import wählst du die passenden Ordner auf dem neuen Rechner, vorher wird eine Sicherung angelegt. Ohne Pfade und ohne Dateiinhalte, Analysen werden neu erzeugt ([Format](docs/transfer-format.md)) |
| **Fenster (macOS)** | Das Schließen des Fensters beendet die App nicht (Beenden mit ⌘Q, Dock-Klick öffnet das Fenster wieder). Windows beendet sich beim Schließen, wie dort üblich |
| **Vorschläge** | Einstellungen › „Verbesserung vorschlagen“ öffnet das GitHub-Formular. Vorschläge werden vor jedem Release durchgesehen und fließen in die nächsten Builds ein (siehe unten) |
| **Fehlerberichte** | Bei Fehlern fragt die App, ob ein **anonymer** Bericht erstellt werden soll (ohne Pfade, Dateinamen, Modulnamen, E-Mail-Adressen). Er öffnet sich als vorbefülltes GitHub-Ticket oder wird als Datei gespeichert. Es wird nie automatisch etwas gesendet |
| **Nur macOS** | Liquid-Glass-Oberflächen (macOS 26), optional Apple Intelligence (FoundationModels) als einfache KI ohne Zusatzprogramm, Export direkt in den Apple Kalender |

## Datenschutz

Alle Nutzerdaten (Bubble-Graph, Verknüpfungen, Analyse-Indizes, Lernfortschritt, Einstellungen) liegen ausschließlich lokal:

- macOS: `~/Library/Application Support/UniSheets/`
- Windows: `%APPDATA%\UniSheets\`

Die optionale lokale KI spricht nur mit Ollama oder LM Studio auf demselben Rechner (`127.0.0.1`). Deine Unterlagen werden
nicht hochgeladen; nur das Modell selbst wird einmalig aus dem Internet geladen.

Uni-Sheets liest deine Uni-Ordner und verändert dort nur etwas, wenn du es selbst auslöst
(zum Beispiel Dateien einem Termin zuordnen, mit „Rückgängig“). Das Repository enthält keine Nutzerdaten;
`.gitignore` schließt Datenbanken, Verknüpfungen, Indizes und Dokumente aus.

## Verbesserungen vorschlagen

Du hast eine Idee oder einen Fehler gefunden? Öffne ein [Ticket mit der Vorlage „Verbesserungsvorschlag“](../../issues/new?template=verbesserungsvorschlag.yml)
(in der App unter Einstellungen › „Verbesserung vorschlagen“). Bitte keine persönlichen Daten oder Uni-Unterlagen eintragen, das Repository ist öffentlich.
Vorschläge werden vor jedem Release durchgesehen, für macOS **und** Windows umgesetzt oder mit Begründung beantwortet und erscheinen danach in den Release Notes
unter „Vorschläge aus der Community“. Der Ablauf steht in [AGENTS.md](AGENTS.md#9-verbesserungsvorschläge-aus-der-community).

## Selbst bauen

### macOS

Voraussetzungen: Xcode 16 oder neuer (für Liquid Glass Xcode 26), [xcodegen](https://github.com/yonaskolb/XcodeGen).

```bash
./scripts/install_local.sh          # Release-Build → /Applications/Uni-Sheets.app, danach starten
./scripts/install_local.sh --test   # vorher Unit-Tests ausführen
./scripts/install_local.sh --debug  # Debug-Build
```

Für die Entwicklung in Xcode: `xcodegen generate && open UniSheets.xcodeproj`.

### Windows

Voraussetzungen: Node.js 22 oder neuer.

```bash
cd windows
npm ci
npm test            # Unit-Tests (Analyse, Sync, Planung, Timer …)
npm run dev         # bauen und starten
npm run dist:win    # Installer + portable .exe nach windows/release/ (auf Windows)
```

## Releases

Ein veröffentlichtes GitHub-Release löst `.github/workflows/release.yml` aus: Die Workflows bauen die macOS-App
(`.dmg`/`.zip`) und den Windows-Installer (`-setup.exe`/`-portable.exe`), hängen sie an das Release und ergänzen
automatisch erzeugte Release Notes samt Download-Hinweis.

Projektstand, Architektur und Arbeitsregeln: siehe [PROGRESS.md](PROGRESS.md).

Diese App ist absoluter AI-Slop aber kann gut werden.


