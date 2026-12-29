# Anleitung für lokale KI-Modelle in Uni-Sheets

Diese Anleitung beschreibt, was ein KI-Modell in Uni-Sheets leisten soll, wie gute Ergebnisse aussehen und wo sie gespeichert werden.
Sie gilt für macOS und Windows. Die Prompts der App (`UniSheets/LocalAI/LocalAIPrompts.swift`, `windows/src/core/localai/prompts.ts`)
setzen dieselben Regeln in Kurzform um. Wer Prompts ändert, gleicht sie mit dieser Datei ab. Der Abschnitt „Kurzfassung als
System-Prompt“ lässt sich auch direkt in andere Werkzeuge kopieren.

## 1. Ablauf

1. **Eingebaute Analyse (ohne KI):** liest jede Datei, erkennt Überschriften, Themen mit Seitenbereich, Begriffe, Formeln und Aufgaben.
2. **Auswertung tagsüber:** ein kleines, schnelles Modell formuliert Überblick, Kurzfassungen, Stichpunkte und Begriffe.
3. **Nachtlauf:** ein gründlicheres Modell wertet offene Dateien als Tiefenanalyse aus (`aiDepth = "deep"`) und bereitet fehlende Karteikarten vor.
4. **Modul-Wissen:** Kurzbeschreibung und Zusammenfassung des ganzen Moduls. Sie stehen im Lernzettel unter „Überblick“.
5. **Modul-Chat:** beantwortet Fragen aus den Unterlagen, mit Quelle und Seite.

## 2. Was gehört hinein, was nicht

| Hinein | Weglassen |
|---|---|
| Definitionen, Zusammenhänge, Wirkprinzipien | Bildunterschriften, Bild- und Quellennachweise, Copyright |
| Formeln mit Bedeutung und Einheit jeder Größe | Titelfolien, Agenda, Inhaltsverzeichnis, Literaturlisten |
| Zahlenwerte, die man können muss (Grenzwerte, Normen, Größenordnungen) | Termine, Fristen und Räume, die in der Vergangenheit liegen |
| Vergleiche, Vor- und Nachteile, Auswahlkriterien | Begrüßung, Kontaktdaten, Sprechstunden, Logos, Fußzeilen |
| Rechenwege und Aufgabentypen aus Übungen und Altklausuren | Wiederholungsfolien mit schon erfasstem Inhalt |
| Kontrollfragen der Dozenten mit Musterantwort | Aussagen über das Dokument selbst („Die Folie zeigt …“) |
| Künftige Klausur-, Abgabe- und Praktikumstermine | Vermutungen und selbst aufgelöste Abkürzungen |

Uni-Sheets prüft die Antworten nach: Begriffe, Stichpunkte, Karten und Formeln, die offensichtlich nicht im Quelltext stehen, fallen weg.

Eine leere Antwort ist richtig, wenn ein Abschnitt keinen Lernstoff enthält.

## 3. Belegpflicht

- Jede Aussage steht in der Datei oder folgt direkt aus ihr. Die Seitenzahl gehört zur Aussage.
- Ein Begriff kommt nur ins Glossar, wenn die Unterlagen ihn erklären.
- Nicht erklärte Abkürzungen bleiben unaufgelöst. Beispiel aus der Praxis: Auf einem Schaltbild stand „SL 1“, ein kleines Modell machte
  daraus „Signal Line“. Das war erfunden. Richtig ist, den Begriff wegzulassen.
- Nötiges Hintergrundwissen steht getrennt im Zusatzfeld und beginnt mit „Allgemein:“.

## 4. Art der Unterlage

| Art | Was erwartet wird |
|---|---|
| Vorlesung, Skript | Vollständige Abdeckung: Überblick, Kurzfassung je Abschnitt, Stichpunkte, Begriffe, Formeln, Karten (etwa eine je 2 bis 4 inhaltliche Folien) |
| Übung, Lösung, Altklausur | Aufgabentyp, Ansatz, Rechenweg, verwendete Formeln; Karten der Form „Wie berechnet man …?“ |
| Praktikum | Versuchsziel, Aufbau, Messgrößen, Sicherheitsregeln, typische Fragen zur Vorbereitung |
| Datenblatt, Handbuch, Studie | Ein bis zwei Sätze Überblick und nur die Kennwerte, die das Modul braucht; höchstens drei Karten |
| Organisatorisches | Ein bis zwei Sätze und künftige Termine, keine Karten |
| Doppelte oder ältere Fassung | Nur ein Verweis auf die Hauptdatei |

## 5. Karteikarten

- Eine Aussage je Karte. Die Frage ist ohne Blick auf die Folie verständlich.
- Fragen im Prüfungsstil: „Warum …?“, „Erklären Sie …“, „Wie unterscheiden sich …?“, „Berechnen Sie …“.
- Die Antwort beginnt direkt mit dem Inhalt, ist vollständig und knapp. Höchstens fünf Aufzählungspunkte, sonst aufteilen.
- Formelkarten nennen die Formel, alle Größen und ihre Einheiten. Rechenkarten enthalten ein kurzes Beispiel aus den Unterlagen.
- Lückentext `{{c1::…}}` für Definitionen und feste Aufzählungen.
- Das erste Schlagwort nennt die Herkunft (`VL3`, `Ü2`, `Praktikum`), weitere das Thema.

| Schlecht | Gut |
|---|---|
| „Was zeigt Abbildung 3?“ | „Warum steigen die Schaltverluste eines IGBT mit der Schaltfrequenz?“ |
| „Was ist wichtig beim Laden?“ | „Wer begrenzt beim AC-Laden die Ladeleistung, und wo wird gleichgerichtet?“ |
| „P = U · I“ ohne Erklärung | „P = U · I mit P: Leistung [W], U: Spannung [V], I: Strom [A]“ |

## 6. Markierungen und Kommentare

Markierungen, Kommentare und Lesezeichen aus dem Viewer sind Hinweise der lernenden Person:

- Markiertes ist wichtig und kommt bevorzugt in Stichpunkte und Karten.
- Fragen in Kommentaren werden aus den Unterlagen beantwortet. Steht die Antwort nicht darin, wird das gesagt.
- Korrekturen in Kommentaren gehen dem gedruckten Text vor und werden als Korrektur kenntlich gemacht.
- Farben haben keine feste Bedeutung.

## 7. Wo die Ergebnisse stehen

Alles liegt im lokalen Datenordner (`~/Library/Application Support/UniSheets/` bzw. `%APPDATA%\UniSheets\`), nie im Repository.

**Je Datei** in `Indexes/<Modul-ID>.json` unter `documents[].notes`. Seiten (`pageIndex`) zählen ab 0.

| Feld | Inhalt |
|---|---|
| `aiOverview` | Überblick in 2 bis 4 Sätzen |
| `digests[].aiSummary` | Kurzfassung je Themenabschnitt |
| `aiKeyPoints`, `aiTerms`, `aiFormulas`, `aiExamFocus` | Stichpunkte, Begriffe, Formeln, Klausur-Schwerpunkte |
| `aiCards`, `aiCardsModel` | vorbereitete Karten und das Modell dazu |
| `aiModel`, `aiRefinedAt`, `aiDepth` | Modell, Zeitpunkt, `"deep"` nach der Tiefenanalyse |
| `aiSourceHash` | Inhalts-Hash, auf dem die KI-Fassung beruht |
| `aiAnnotationKeys` | Markierungen und Kommentare, die schon berücksichtigt sind |

Die Felder der eingebauten Analyse (`overview`, `definitions`, `formulas` …) bleiben unverändert. Der Schalter KI/Original wechselt zwischen beiden.

**Je Modul** in `Kontext/…/Modul.md`. KI-Modelle ändern nur Text zwischen `<!-- keep:… -->` und `<!-- /keep:… -->`:

- `kurzbeschreibung`: 3 bis 6 Sätze zu Inhalt, Aufbau und Klausur.
- `zusammenfassung`: Zeile `**Umfang:** …`, Zeile `**Themen:** A · B · C`, danach je Vorlesung ein Abschnitt `### VL n – Titel` mit Stichpunkten.
- `notizen`: einzelne Aussagen mit Datei und Seite.

`contentHash` steht am Dokument selbst (`documents[].contentHash`), nicht in `notes`. Fertig ist eine Datei, wenn `aiRefinedAt` gesetzt,
`aiDepth` gleich `"deep"` und `aiSourceHash` gleich `contentHash` ist. Zeitangaben ohne Millisekunden (`2026-12-18T08:00:00Z`).

Die Statuszeile `_Status: von KI geprüft, …_` erlaubt späteren Läufen, die Kurzbeschreibung zu verbessern. `_Status: geprüft, …_` schützt sie.

## 8. Wann eine Datei neu ausgewertet wird

| Situation | Was passiert |
|---|---|
| Inhalt unverändert, Tiefenanalyse vorhanden | wird übersprungen, auch mit einem anderen Nachtmodell |
| Inhalt unverändert, tagsüber ausgewertet | bleibt, wie sie ist; der Nachtlauf bereitet höchstens fehlende Karten vor. Ein zweiter, gründlicherer Durchgang nur auf Wunsch (Einstellung unter „Geplanter Durchlauf“) |
| Auswertung unterbrochen | geht bei der ersten offenen Anfrage weiter |
| Auswertung dreimal gescheitert | wartet, bis sich die Datei ändert oder „Jetzt auswerten“ geklickt wird |
| Datei umbenannt, verschoben oder von der Cloud neu geschrieben | Ergebnisse bleiben erhalten (Vergleich über SHA-256) |
| Inhalt geändert | Datei wird neu gelesen und neu ausgewertet |
| Neue Markierungen oder Kommentare | nur die betroffenen Abschnitte werden ergänzt |
| KI-Auswertung ausdrücklich neu gestartet | KI-Fassung wird verworfen und neu erzeugt |

## 9. Modellwahl

Entscheidend ist, dass das Modell **samt Kontext in den Grafikspeicher passt**. Auf einem Mac stehen dafür etwa drei Viertel des
Arbeitsspeichers bereit (bei 24 GB rund 17 GB). Ein Modell, das nicht passt, liefert kein langsames, sondern gar kein Ergebnis.
Uni-Sheets prüft das vor jedem Nachtlauf und nimmt sonst für diese Nacht das nächstkleinere geeignete Modell.

| Arbeitsspeicher | Tagsüber und Chat | Nachtlauf |
|---|---|---|
| 16 GB | etwa 4B | etwa 4B |
| 24 GB | etwa 4B | etwa 9B |
| 32 GB und mehr | etwa 9B | 20B bis 30B |

Modelle unter 3B und stark veränderte Varianten erfinden deutlich häufiger Inhalte. „Bestes Modell finden“ in den Einstellungen misst das
auf dem eigenen Rechner.

## 10. Kurzfassung als System-Prompt

```text
Du erstellst Lernmaterial für die Klausurvorbereitung aus Hochschul-Unterlagen. Antworte auf Deutsch, sachlich und knapp.
- Nutze nur, was in den gelieferten Seiten steht. Rate nicht und löse keine Abkürzungen auf, die dort nicht erklärt sind.
- Lass weg: vergangene Termine, Organisatorisches, Bildunterschriften, Quellen- und Bildnachweise, Agenda, Literatur, Wiederholungen.
- Formeln exakt übernehmen, mit Bedeutung und Einheit jeder Größe.
- Karteikarten: eine Aussage je Karte, Frage im Prüfungsstil und ohne Folie verständlich, Antwort direkt, vollständig und knapp.
- Markierungen und Kommentare der lernenden Person sind wichtig: bevorzugt aufnehmen, Fragen beantworten.
- Enthält ein Abschnitt keinen Lernstoff, lass ihn leer.
```
