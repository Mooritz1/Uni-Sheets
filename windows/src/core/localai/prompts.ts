// Prompts, JSON-Schemas und Antwort-Auswertung für die lokale KI (Spiegel: UniSheets/LocalAI/LocalAIPrompts.swift).
// Alles rein funktional und getestet; die Aufrufe selbst macht der Main-Prozess (`main/ai-service.ts`).
import type { DefinitionEntry, DocumentKind, FormulaEntry, KeyPoint } from "../types";
import { AI_FORMAT, type ImportedCard } from "../cards/cardio";
import { clozeNumbers } from "../cards/cloze";
import { parseTags } from "../cards/store";
import { today } from "./knowledge";
import { ANNOTATION_RULE } from "./annotation-hints";

export const SYSTEM_PROMPT = `Du bist ein sorgfältiger Tutor an einer Hochschule und erstellst Lernmaterial für Studierende zur Klausurvorbereitung.
Regeln:
- Schreibe auf Deutsch, sachlich, präzise und knapp. Fachbegriffe wie in den Unterlagen.
- Nutze ausschließlich die gelieferten Unterlagen (Text und Seitenbilder). Erfinde keine Fakten, Zahlen oder Formeln.
- Formeln in Klartext, z. B. U = R · I oder F = m · a.
- Keine Verweise wie „siehe Abbildung“, „Folie 12“ oder „im Skript“. Kein Markdown.
- Nur Belegtes: Jede Aussage muss in den Unterlagen stehen. Bist du unsicher, lass sie weg. Lieber wenige gute Punkte als viele schwache.
- Lass Überflüssiges weg: Organisatorisches (vergangene Termine und Fristen, Räume, Sprechstunden, Anmeldung, Kontakt, Impressum), Bildunterschriften, Bild- und Quellenangaben, Copyright-Hinweise, Fußzeilen, Logos, Literaturlisten, Inhaltsverzeichnisse, Agenda- und Gliederungsfolien, Wiederholungsfolien, Lernziel-Listen und Folientitel ohne Inhalt. Hat ein Abschnitt keinen Lernstoff, lass "summary" und "keyPoints" leer.
- Antworte ausschließlich mit JSON im verlangten Format.`;

export const KIND_LABELS: Record<DocumentKind, string> = {
  lecture: "Vorlesung", script: "Skript", exercise: "Übungsblatt", solution: "Lösung", exam: "Altklausur", organisational: "Organisatorisches", other: "Unterlage",
};

/** Ein Abschnitt einer Unterlage (meist ein Thema mit Seitenbereich). Seiten 0-basiert. */
export interface AISection { title: string; firstPage: number; lastPage: number; text: string; topicID?: string;
  /** Markierungen und Kommentare des Nutzers auf diesen Seiten (`attachHints`). */
  hints?: string }

/** Ein Aufruf an das Modell: Abschnitte plus optionale Seitenbilder. */
export interface AIBatch { sections: AISection[]; imagePages: number[] }

export interface AIBudget { charsPerCall: number; charsPerSection: number; sectionsPerCall: number; imagesPerCall: number }
export const DEFAULT_BUDGET: AIBudget = { charsPerCall: 9000, charsPerSection: 3200, sectionsPerCall: 6, imagesPerCall: 3 };

/** Textmenge je Anfrage passend zur Kontextlänge (≈ 3,5 Zeichen je Token, Platz für Bilder und Antwort). Spiegel: `AITuning.budget`. */
export function budgetFor(t: { contextTokens: number; imagesPerCall: number }): AIBudget {
  const chars = Math.min(24000, Math.trunc(t.contextTokens * 0.55));
  return { charsPerCall: chars, charsPerSection: Math.max(1600, Math.trunc(chars * 36 / 100)), sectionsPerCall: t.contextTokens >= 32768 ? 8 : 6, imagesPerCall: t.imagesPerCall };
}

/**
 * Seiten-Infos für die Bildauswahl: Textmenge, ob die Seite per OCR gelesen wurde und wie viel Grafik sie enthält
 * (`imageArea` = Anteil der Seite mit Bildern, `paths` = gezeichnete Linien/Flächen von Diagrammen und Schaltplänen).
 */
export interface PageInfo { index: number; chars: number; ocr?: boolean; imageArea?: number; paths?: number }

/** Mindestgröße eines Bildes (Anteil der Seite), damit es als Abbildung zählt; kleiner = Logo oder Symbol. */
/** Hinweis an das Modell zu den Seitenbildern (Spiegel: `LocalAIPrompts.figureNote`). */
export const FIGURE_NOTE = "Sie zeigen Abbildungen, Diagramme, Schaltpläne, Tabellen, Formeln, Handschrift oder Scans, die im Text oben fehlen oder nur unvollständig stehen. Werte sie genau aus und nimm ihre Aussagen (was dargestellt ist, Werte, Achsen, Zusammenhänge, Formeln) in Zusammenfassung, Stichpunkte und Begriffe des passenden Abschnitts auf.";
export const FIGURE_CARDS_NOTE = "Abbildungen, Diagramme, Tabellen und Formeln darauf sind Lernstoff wie der Text: mache auch dazu Karten.";
export const FIGURE_MIN_IMAGE_AREA = 0.04;
/** Ab so vielen gezeichneten Pfaden gilt eine Seite als Diagramm, Schaltplan oder Tabelle. */
export const FIGURE_MIN_PATHS = 40;

/** Seite mit Inhalt, der nicht (vollständig) im Text steht: Scan, textarm oder mit Abbildung/Diagramm. */
export const hasFigure = (p: PageInfo) => (p.imageArea ?? 0) >= FIGURE_MIN_IMAGE_AREA || (p.paths ?? 0) >= FIGURE_MIN_PATHS;
export const needsImage = (p: PageInfo) => !!p.ocr || p.chars < 350 || hasFigure(p);
/** Reihenfolge, wenn nicht alle Seiten als Bild mitgehen können: Scans, dann Abbildungen (größte zuerst), dann textarme Seiten. */
const imageRank = (p: PageInfo) => (p.ocr ? 0 : hasFigure(p) ? 1 : 2) * 10 - (hasFigure(p) ? Math.min(1, (p.imageArea ?? 0) + Math.min(p.paths ?? 0, 200) / 400) : 0);

const clean = (s: string) => s.replace(/[ \t]+/g, " ").replace(/\n{3,}/g, "\n\n").trim();

/**
 * Teilt Abschnitte in Aufrufe auf (Zeichen- und Abschnittsbudget) und wählt je Aufruf die Seiten,
 * die als Bild mitgehen: gescannte bzw. textarme Seiten (Diagramme, Tafelbilder, Formeln als Grafik).
 */
export function planBatches(sections: AISection[], pages: PageInfo[], opts: { vision: boolean; budget?: AIBudget }): AIBatch[] {
  const b = opts.budget ?? DEFAULT_BUDGET;
  const info = new Map(pages.map((p) => [p.index, p]));
  const imagePagesOf = (s: AISection) => {
    const out: number[] = [];
    if (opts.vision) for (let p = s.firstPage; p <= s.lastPage; p++) { const i = info.get(p); if (i && needsImage(i)) out.push(p); }
    return out;
  };
  const batches: AIBatch[] = [];
  let cur: AISection[] = []; let chars = 0; let imgs = new Set<number>();
  const flush = () => { if (cur.length) batches.push({ sections: cur, imagePages: [] }); cur = []; chars = 0; imgs = new Set(); };
  for (const s of sections) {
    const text = clean(s.text).slice(0, b.charsPerSection);
    const sec = { ...s, text };
    const own = imagePagesOf(s);
    // Auch nach Bildern aufteilen, damit Abbildungen nicht wegen des Bild-Limits je Aufruf verloren gehen.
    const moreImages = own.filter((p) => !imgs.has(p)).length;
    if (cur.length && (chars + text.length > b.charsPerCall || cur.length >= b.sectionsPerCall || (moreImages > 0 && imgs.size + moreImages > b.imagesPerCall))) flush();
    cur.push(sec); chars += text.length; for (const p of own) imgs.add(p);
  }
  flush();
  if (opts.vision) {
    for (const batch of batches) {
      const candidates = [...new Set(batch.sections.flatMap(imagePagesOf))].map((p) => info.get(p)!);
      batch.imagePages = candidates.sort((x, y) => imageRank(x) - imageRank(y) || x.chars - y.chars)
        .slice(0, b.imagesPerCall).map((c) => c.index).sort((x, y) => x - y);
    }
  }
  return batches;
}

// MARK: Lernnotizen je Datei -----------------------------------------------------------------

export const NOTES_SCHEMA = {
  type: "object",
  properties: {
    sections: { type: "array", items: { type: "object", properties: {
      n: { type: "integer" }, summary: { type: "string" }, keyPoints: { type: "array", items: { type: "string" } },
    }, required: ["n", "summary", "keyPoints"] } },
    terms: { type: "array", items: { type: "object", properties: {
      term: { type: "string" }, explanation: { type: "string" }, page: { type: "integer" },
    }, required: ["term", "explanation"] } },
    formulas: { type: "array", items: { type: "object", properties: {
      expression: { type: "string" }, label: { type: "string" }, symbols: { type: "array", items: { type: "string" } }, page: { type: "integer" },
    }, required: ["expression", "label", "symbols", "page"] } },
  },
  required: ["sections", "terms", "formulas"],
};

/** Notizen samt Überblick in einem Aufruf (Unterlagen, die in einen Aufruf passen: spart eine Anfrage). */
export const NOTES_OVERVIEW_SCHEMA = {
  ...NOTES_SCHEMA,
  properties: { ...NOTES_SCHEMA.properties, overview: { type: "string" }, examFocus: { type: "array", items: { type: "string" } } },
  required: ["sections", "terms", "formulas", "overview", "examFocus"],
};

/** Auswertungstiefe: `deep` im Nachtlauf (ausführlicher, weiterhin nur Lernstoff). Spiegel: `LocalAIPrompts.Depth`. */
export type Depth = "standard" | "deep";

const overviewTask = (depth: Depth = "standard") => depth === "deep"
  ? `Außerdem "overview": 5 bis 8 Sätze, worum es in der ganzen Unterlage geht, wie die Themen aufeinander aufbauen, welche Methoden und Formeln zentral sind und was man für die Klausur sicher können muss.
Und "examFocus": 4 bis 8 konkrete Punkte (je höchstens 160 Zeichen), was in einer Klausur am wahrscheinlichsten abgefragt wird (Rechnung, Herleitung, Definition, Vergleich).`
  : `Außerdem "overview": 4 bis 6 Sätze, worum es in der ganzen Unterlage geht, wie die Themen aufeinander aufbauen und was man für die Klausur unbedingt können muss.
Und "examFocus": 3 bis 6 kurze Punkte (je höchstens 140 Zeichen), was in einer Klausur am wahrscheinlichsten abgefragt wird.`;

const SECTION_TASK = `- "summary": 2 bis 4 Sätze. Kernaussage, wichtige Zusammenhänge und – falls vorhanden – die wichtigste Formel samt Bedeutung.
- "keyPoints": 3 bis 6 prüfungsrelevante Stichpunkte, je höchstens 160 Zeichen, ohne Aufzählungszeichen.
Außerdem "terms": die wichtigsten Fachbegriffe dieses Teils mit Erklärung in 1 bis 2 Sätzen und der Seite ("page", wie oben gezählt). Höchstens 8, nur echte Fachbegriffe, deren Erklärung in den Unterlagen steht; im Zweifel weglassen.
Außerdem "formulas": die Formeln dieses Teils ("expression" genau wie in den Unterlagen, "label" kurze Bezeichnung, "symbols" je Größe „Zeichen: Bedeutung [Einheit]“, "page"). Keine Zahlenbeispiele; ohne Formeln leer.`;

/** Nachtlauf: gründlicher und ausführlicher, aber weiterhin nur Lernstoff. */
const DEEP_SECTION_TASK = `- "summary": 3 bis 6 Sätze. Kernaussage, Begründung oder Herleitung, Zusammenhang mit den anderen Abschnitten und – falls vorhanden – die wichtigsten Formeln mit Bedeutung und Einheit jeder Größe.
- "keyPoints": 4 bis 8 prüfungsrelevante Stichpunkte, je höchstens 220 Zeichen, ohne Aufzählungszeichen: Definitionen, Bedingungen, Vorgehen, typische Fehler, Grenzfälle.
Außerdem "terms": alle wichtigen Fachbegriffe dieses Teils mit Erklärung in 1 bis 3 Sätzen und der Seite ("page", wie oben gezählt). Höchstens 12, nur echte Fachbegriffe, deren Erklärung in den Unterlagen steht, keine Allgemeinwörter; im Zweifel weglassen.
Außerdem "formulas": die Formeln dieses Teils ("expression" genau wie in den Unterlagen, "label" kurze Bezeichnung, "symbols" je Größe „Zeichen: Bedeutung [Einheit]“, "page"). Keine Zahlenbeispiele; ohne Formeln leer.`;

/** Damit das Modell vergangene Termine erkennt. */
const todayLine = (day = today()) =>
  `Heute ist der ${day} (JJJJ-MM-TT). Termine und Fristen davor sind vorbei und gehören nicht ins Ergebnis; künftige Klausur- und Abgabetermine dürfen in den Notizen stehen.`;

/** Text eines Abschnitts samt Hinweisen des Nutzers. */
const body = (s: AISection) => (s.text || "(kein Text – siehe Seitenbild)") + (s.hints ? `\nHinweise des Nutzers:\n${s.hints}` : "");
const pagesOf = (s: AISection) => `Seite ${s.firstPage + 1}${s.lastPage > s.firstPage ? `–${s.lastPage + 1}` : ""}`;
const hintRule = (b: AIBatch) => (b.sections.some((s) => s.hints) ? ANNOTATION_RULE + "\n" : "");

export function notesPrompt(o: { documentTitle: string; kind: DocumentKind; batch: AIBatch; part: number; parts: number; withOverview?: boolean; depth?: Depth; today?: string }): string {
  const secs = o.batch.sections.map((s, i) => `[${i + 1}] ${s.title} (${pagesOf(s)})\n${body(s)}`).join("\n\n");
  const imgs = o.batch.imagePages.length ? `\nBeigefügt sind Bilder der Seiten ${o.batch.imagePages.map((p) => p + 1).join(", ")} (in dieser Reihenfolge). ${FIGURE_NOTE}\n` : "";
  return `Unterlage: „${o.documentTitle}“ (${KIND_LABELS[o.kind] ?? "Unterlage"})${o.parts > 1 ? `, Teil ${o.part} von ${o.parts}` : ""}.
${todayLine(o.today)}
${imgs}
Aufgabe für jeden Abschnitt [n] mit Lernstoff:
${o.depth === "deep" ? DEEP_SECTION_TASK : SECTION_TASK}
${o.withOverview ? overviewTask(o.depth) + "\n" : ""}${hintRule(o.batch)}
Format: {"sections":[{"n":1,"summary":"…","keyPoints":["…"]}],"terms":[{"term":"…","explanation":"…","page":3}],"formulas":[{"expression":"…","label":"…","symbols":["…"],"page":3}]${o.withOverview ? `,"overview":"…","examFocus":["…"]` : ""}}

Abschnitte:
${secs}`;
}

/** Neue Markierungen/Kommentare in einer schon ausgewerteten Datei: nur ergänzen, was dazu noch fehlt. Antwort wie `NOTES_SCHEMA`. */
export function supplementPrompt(o: { documentTitle: string; kind: DocumentKind; batch: AIBatch; existing: string[] }): string {
  const secs = o.batch.sections.map((s, i) => `[${i + 1}] ${s.title} (${pagesOf(s)})\n${body(s)}`).join("\n\n");
  const imgs = o.batch.imagePages.length ? `\nBeigefügt sind Bilder der Seiten ${o.batch.imagePages.map((p) => p + 1).join(", ")} (in dieser Reihenfolge).\n` : "";
  const known = o.existing.length ? `\nDas steht schon in den Notizen (nicht wiederholen):\n${o.existing.slice(0, 40).map((k) => `- ${k}`).join("\n")}\n` : "";
  return `Unterlage: „${o.documentTitle}“ (${KIND_LABELS[o.kind] ?? "Unterlage"}). Sie ist schon ausgewertet; neu sind Hinweise des Nutzers.
${imgs}
Ergänze je Abschnitt [n] nur, was zu den Hinweisen des Nutzers noch fehlt:
- "keyPoints": höchstens 3 Stichpunkte, je höchstens 220 Zeichen: Kernaussage der markierten Stelle oder Antwort auf die Frage im Kommentar. Fehlt nichts, leer lassen.
- "summary": immer leer ("").
Außerdem "terms": Fachbegriffe aus den markierten Stellen mit Erklärung in 1 bis 2 Sätzen und Seite ("page"), sonst leer.
${ANNOTATION_RULE}
${known}
Format: {"sections":[{"n":1,"summary":"","keyPoints":["…"]}],"terms":[{"term":"…","explanation":"…","page":3}],"formulas":[]}

Abschnitte:
${secs}`;
}

export const OVERVIEW_SCHEMA = {
  type: "object",
  properties: { overview: { type: "string" }, examFocus: { type: "array", items: { type: "string" } } },
  required: ["overview", "examFocus"],
};

export function overviewPrompt(o: { documentTitle: string; kind: DocumentKind; summaries: { title: string; summary: string }[]; depth?: Depth; today?: string }): string {
  const list = o.summaries.map((s) => `- ${s.title}: ${s.summary}`).join("\n").slice(0, o.depth === "deep" ? 16000 : 9000);
  return `Unterlage: „${o.documentTitle}“ (${KIND_LABELS[o.kind] ?? "Unterlage"}).
${todayLine(o.today)}
${overviewTask(o.depth).replace('Außerdem "overview"', 'Schreibe "overview"')}

Format: {"overview":"…","examFocus":["…"]}

Themen-Kurzfassungen:
${list}`;
}

// MARK: Bilder (Fotos, Screenshots, Scans als Bilddatei) ---------------------------------------

export const IMAGE_SCHEMA = {
  type: "object",
  properties: {
    title: { type: "string" }, overview: { type: "string" },
    keyPoints: { type: "array", items: { type: "string" } },
    terms: { type: "array", items: { type: "object", properties: { term: { type: "string" }, explanation: { type: "string" } }, required: ["term", "explanation"] } },
  },
  required: ["title", "overview", "keyPoints", "terms"],
};

export function imagePrompt(o: { fileTitle: string; ocrText: string; hints?: string; today?: string }): string {
  return `Das Bild „${o.fileTitle}“ stammt aus Uni-Unterlagen (z. B. Foto eines Tafelbilds, Screenshot, Scan, Diagramm).
${todayLine(o.today)}
${o.ocrText.trim() ? `Automatisch erkannter Text (kann Fehler enthalten):\n${o.ocrText.trim().slice(0, 3000)}\n` : ""}${o.hints ? `${ANNOTATION_RULE}\nHinweise des Nutzers:\n${o.hints}\n` : ""}
Erstelle:
- "title": kurzer, aussagekräftiger Titel (höchstens 60 Zeichen).
- "overview": 2 bis 5 Sätze, was das Bild zeigt und was man daraus lernen soll (Diagramme, Formeln, Tabellen erklären).
- "keyPoints": 2 bis 6 prüfungsrelevante Stichpunkte (je höchstens 160 Zeichen).
- "terms": wichtige Fachbegriffe mit Erklärung (höchstens 6, sonst leer).

Format: {"title":"…","overview":"…","keyPoints":["…"],"terms":[{"term":"…","explanation":"…"}]}`;
}

// MARK: Erklärung auf Abruf ---------------------------------------------------------------------

export function explanationPrompt(o: { topicTitle: string; keyPoints: string[]; sourceText: string; imagePages?: number[]; hints?: string }): string {
  return `Erkläre das Vorlesungsthema „${o.topicTitle}“ verständlich in 3 bis 6 Sätzen, so dass man es für die Klausur wirklich versteht (Idee, Zusammenhang, ggf. Formel mit Bedeutung der Größen, typischer Fehler).
Antworte nur mit dem Erklärungstext, ohne JSON, ohne Einleitung.${o.imagePages?.length ? `\nBeigefügt sind Bilder der Seiten ${o.imagePages.map((p) => p + 1).join(", ")}; beziehe Abbildungen, Diagramme und Formeln darauf ein.` : ""}${o.hints ? `\n${ANNOTATION_RULE}\n\nHinweise des Nutzers:\n${o.hints}` : ""}

Stichpunkte:
${o.keyPoints.map((k) => `- ${k}`).join("\n") || "- (keine)"}

Quelltext (Auszug):
${clean(o.sourceText).slice(0, 7000)}`;
}

// MARK: Lernkarten -------------------------------------------------------------------------------

export const CARDS_SCHEMA = {
  type: "object",
  properties: {
    cards: { type: "array", items: { type: "object", properties: {
      type: { type: "string", enum: ["basic", "reversed", "cloze"] },
      front: { type: "string" }, back: { type: "string" },
      tags: { type: "array", items: { type: "string" } }, page: { type: "integer" },
    }, required: ["type", "front", "back", "tags", "page"] } },
  },
  required: ["cards"],
};

/** Nachtlauf: ausführliche Antworten, die erklären statt nur zu nennen. */
export const DEEP_CARD_RULES = `- Antworten vollständig, aber ohne Füllsätze (2 bis 5 Sätze): die Aussage, warum sie gilt oder wie man vorgeht, und – wenn die Unterlagen es hergeben – ein kurzes Beispiel oder typischer Fehler.
- Mische Verständnis-, Rechen- und Vergleichsfragen; Lückentext nur für zentrale Begriffe.`;

export function cardsPrompt(o: { moduleTitle: string; documentTitle: string; batch: AIBatch; count: number; focus?: string; existingFronts?: string[]; depth?: Depth; today?: string }): string {
  const secs = o.batch.sections.map((s) => `### ${s.title} (${pagesOf(s)})\n${body(s)}`).join("\n\n");
  const imgs = o.batch.imagePages.length ? `Beigefügt sind Bilder der Seiten ${o.batch.imagePages.map((p) => p + 1).join(", ")}. ${FIGURE_CARDS_NOTE}\n` : "";
  const avoid = o.existingFronts?.length ? `\nDiese Fragen gibt es schon (nicht wiederholen):\n${o.existingFronts.slice(0, 40).map((f) => `- ${f}`).join("\n")}\n` : "";
  return `Modul: „${o.moduleTitle}“, Unterlage: „${o.documentTitle}“.
${todayLine(o.today)}
${imgs}${o.focus ? `Schwerpunkt: ${o.focus}\n` : ""}
Erstelle etwa ${o.count} hochwertige Lernkarten (Spaced Repetition wie Anki) ausschließlich aus diesem Inhalt.
- Jede Karte prüft genau EINEN klausurrelevanten Gedanken: Definition, Zusammenhang, Formel samt Bedeutung der Größen, Unterschied, Vorgehen, typischer Fehler.
${o.depth === "deep" ? DEEP_CARD_RULES : "- Antworten vollständig, aber knapp (1 bis 3 Sätze)."}
- Fragen im Stil einer Klausur und ohne die Folie verständlich: „Erklären Sie …“, „Berechnen Sie …“, „Nennen Sie …“, „Worin unterscheiden sich …?“. Nie „Was zeigt die Folie?“ oder Fragen, deren Antwort schon in der Frage steht.
- Formeln in Klartext mit Bedeutung und Einheit jeder Größe. Rechenfragen enthalten alle nötigen Werte, die Antwort den Rechenweg.
- Frage und Antwort müssen durch den Inhalt unten belegt sein. Gibt er weniger her, mach weniger Karten.
- Keine Karten zu Organisatorischem, Terminen, Gliederung, Lernzielen ohne Inhalt, Folientiteln, Bildunterschriften oder Quellenangaben.
- "type": "basic" für Frage/Antwort, "cloze" für einen Satz mit zentralem Begriff als Lücke ({{c1::Begriff}} in "front", "back" leer). Jede Karte braucht "front", "back", "tags" und "page".
- "page": Seite, auf der die Antwort steht (wie unten gezählt). "tags": 1 bis 2 kurze Themen-Schlagwörter.
${hintRule(o.batch)}${avoid}
Format: {"format":"${AI_FORMAT}","cards":[{"type":"basic","front":"Frage","back":"Antwort","tags":["Thema"],"page":3},{"type":"cloze","front":"Die {{c1::Lorentzkraft}} wirkt senkrecht zur Bewegungsrichtung.","back":"","tags":["Thema"],"page":5}]}

Inhalt:
${secs}`;
}

// MARK: Antworten auswerten ---------------------------------------------------------------------

/** Holt das erste JSON-Objekt aus einer Antwort (Markdown-Zäune, Text davor/danach, abgeschnittene Antworten). */
export function extractJSON(text: string): any | null {
  let body = text.trim();
  const fence = /```(?:json)?\s*([\s\S]*?)(```|$)/i.exec(body);
  if (fence && fence[1].includes("{")) body = fence[1].trim();
  const start = body.search(/[[{]/);
  if (start < 0) return null;
  const end = Math.max(body.lastIndexOf("}"), body.lastIndexOf("]"));
  if (end > start) { try { return JSON.parse(body.slice(start, end + 1)); } catch { /* weiter unten reparieren */ } }
  return repairTruncated(body.slice(start));
}

/** Versucht, eine abgeschnittene JSON-Antwort zu retten: offene Zeichenkette und Klammern schließen. */
function repairTruncated(s: string): any | null {
  for (let cut = s.length; cut > Math.max(0, s.length - 4000); cut = s.lastIndexOf(",", cut - 1)) {
    if (cut <= 0) break;
    const part = s.slice(0, cut);
    const stack: string[] = []; let inStr = false; let esc = false;
    for (const ch of part) {
      if (inStr) { if (esc) esc = false; else if (ch === "\\") esc = true; else if (ch === '"') inStr = false; continue; }
      if (ch === '"') inStr = true; else if (ch === "{" || ch === "[") stack.push(ch); else if (ch === "}" || ch === "]") stack.pop();
    }
    const closed = part + (inStr ? '"' : "") + stack.reverse().map((c) => (c === "{" ? "}" : "]")).join("");
    try { return JSON.parse(closed); } catch { /* weiter kürzen */ }
  }
  return null;
}

const str = (v: unknown) => (typeof v === "string" ? v : typeof v === "number" ? String(v) : "");
/** Entfernt Markdown, Aufzählungszeichen und doppelte Leerzeichen. */
export function tidy(s: string, max = 1200): string {
  let t = s.replace(/\*\*|__|`/g, "").replace(/^\s*(#+|[-*•–]|\d+[.)])\s+/gm, "").replace(/[ \t]+/g, " ").replace(/\s*\n\s*/g, " ").trim();
  if (t.length > max) { const cut = t.lastIndexOf(" ", max); t = `${t.slice(0, cut > max * 0.6 ? cut : max).trim()} …`; }
  return t;
}

export interface NotesResult { summaries: (string | null)[]; keyPoints: { text: string; pageIndex: number }[]; terms: { term: string; explanation: string; pageIndex: number }[]; formulas?: Omit<FormulaEntry, "id">[] }

/** Wertet eine Notizen-Antwort für einen Aufruf aus. Seiten der Stichpunkte = erste Seite des Abschnitts. */
export function parseNotes(text: string, batch: AIBatch): NotesResult {
  const j = extractJSON(text);
  const out: NotesResult = { summaries: batch.sections.map(() => null), keyPoints: [], terms: [] };
  if (!j || typeof j !== "object") return out;
  const list: any[] = Array.isArray(j.sections) ? j.sections : [];
  list.forEach((s, i) => {
    const n = Number.isInteger(s?.n) && s.n >= 1 && s.n <= batch.sections.length ? s.n - 1 : i;
    const sec = batch.sections[n];
    if (!sec) return;
    const summary = tidy(str(s?.summary), 900);
    if (summary.length >= 20 && !out.summaries[n]) out.summaries[n] = summary;
    const kps: unknown[] = Array.isArray(s?.keyPoints) ? s.keyPoints : [];
    for (const k of kps.slice(0, 8)) { const t = tidy(str(k), 220); if (t.length >= 8) out.keyPoints.push({ text: t, pageIndex: sec.firstPage }); }
  });
  const first = batch.sections[0]?.firstPage ?? 0, last = batch.sections[batch.sections.length - 1]?.lastPage ?? first;
  for (const t of (Array.isArray(j.terms) ? j.terms : []).slice(0, 12)) {
    const term = tidy(str(t?.term), 80).replace(/[:：]$/, ""), explanation = tidy(str(t?.explanation), 400);
    if (term.length < 2 || explanation.length < 12 || explanation.toLowerCase() === term.toLowerCase()) continue;
    const p = Number(t?.page);
    out.terms.push({ term, explanation, pageIndex: Number.isFinite(p) && p - 1 >= first && p - 1 <= last ? p - 1 : first });
  }
  const formulas: NonNullable<NotesResult["formulas"]> = [];
  for (const f of (Array.isArray(j.formulas) ? j.formulas : []).slice(0, 15)) {
    const expression = tidy(str(f?.expression), 180), label = tidy(str(f?.label), 80), p = Number(f?.page);
    if (expression.length < 3 || !/[=≈≤≥≠∝<>]/.test(expression)) continue;
    const pageIndex = Number.isFinite(p) && p - 1 >= first && p - 1 <= last ? p - 1 : first;
    formulas.push({ expression, ...(label ? { label } : {}), symbols: (Array.isArray(f?.symbols) ? f.symbols : []).map((x: unknown) => tidy(str(x), 120)).filter((x: string) => x.length >= 3).slice(0, 10),
      pageIndex, topicTitle: batch.sections.filter((s) => s.firstPage <= pageIndex && pageIndex <= s.lastPage).pop()?.title });
  }
  return { ...out, formulas };
}

export function parseOverview(text: string): { overview: string | null; examFocus: string[] } {
  const j = extractJSON(text);
  if (!j || typeof j !== "object") {
    // Ohne JSON: ganzer Text als Überblick, sofern sinnvoll.
    const t = tidy(text, 1400);
    return { overview: t.length >= 40 && !t.includes("{") ? t : null, examFocus: [] };
  }
  const overview = tidy(str(j.overview), 1400);
  const focus = (Array.isArray(j.examFocus) ? j.examFocus : []).map((x: unknown) => tidy(str(x), 200)).filter((x: string) => x.length >= 8).slice(0, 8);
  return { overview: overview.length >= 40 ? overview : null, examFocus: focus };
}

export function parseImage(text: string): { title: string | null; overview: string | null; keyPoints: string[]; terms: { term: string; explanation: string }[] } {
  const j = extractJSON(text) ?? {};
  const title = tidy(str(j.title), 80);
  const overview = tidy(str(j.overview), 1200);
  return {
    title: title.length >= 3 ? title : null,
    overview: overview.length >= 20 ? overview : null,
    keyPoints: (Array.isArray(j.keyPoints) ? j.keyPoints : []).map((x: unknown) => tidy(str(x), 220)).filter((x: string) => x.length >= 8).slice(0, 8),
    terms: (Array.isArray(j.terms) ? j.terms : []).map((t: any) => ({ term: tidy(str(t?.term), 80), explanation: tidy(str(t?.explanation), 400) }))
      .filter((t: { term: string; explanation: string }) => t.term.length >= 2 && t.explanation.length >= 12).slice(0, 8),
  };
}

export interface AICard extends ImportedCard { pageIndex?: number }

/** Karten aus einer Antwort. Seite wird auf den Bereich des Aufrufs begrenzt. */
export function parseCards(text: string, batch: AIBatch): AICard[] {
  const j = extractJSON(text);
  const list: any[] = Array.isArray(j) ? j : Array.isArray(j?.cards) ? j.cards : [];
  const first = batch.sections[0]?.firstPage ?? 0, last = batch.sections[batch.sections.length - 1]?.lastPage ?? first;
  const out: AICard[] = [];
  for (const c of list) {
    const type = str(c?.type).toLowerCase();
    const p = Number(c?.page);
    const pageIndex = Number.isFinite(p) && p - 1 >= first && p - 1 <= last ? p - 1 : first;
    const tags = (Array.isArray(c?.tags) ? c.tags.map(String) : typeof c?.tags === "string" ? [c.tags] : []).flatMap(parseTags).slice(0, 3);
    const extra = tidy(str(c?.extra), 300) || undefined;
    const clozeText = str(c?.text).trim() || (type === "cloze" ? str(c?.front).trim() : "");
    if ((type === "cloze" || /\{\{c\d+::/.test(clozeText)) && clozeNumbers(clozeText).length) {
      out.push({ type: "cloze", front: clozeText.replace(/\s+/g, " "), back: "", extra, tags, pageIndex });
      continue;
    }
    const front = tidy(str(c?.front) || str(c?.question) || str(c?.frage), 300), back = tidy(str(c?.back) || str(c?.answer) || str(c?.antwort), 1000);
    if (front.length >= 6 && back.length >= 2 && front.toLowerCase() !== back.toLowerCase()) out.push({ type: type === "reversed" ? "reversed" : "basic", front, back, extra, tags, pageIndex });
  }
  return out;
}

// MARK: Ergebnisse in die Notizen übernehmen ----------------------------------------------------

/** Kürzt reihum über alle Seiten statt hinten abzuschneiden, sonst fehlt bei langen Unterlagen das Ende. */
function fairlyCapped<T extends { pageIndex: number }>(items: T[], max: number): T[] {
  if (items.length <= max) return items;
  const perPage = new Map<number, number>();
  const ranked = items.map((x, index) => { const rank = (perPage.get(x.pageIndex) ?? 0) + 1; perPage.set(x.pageIndex, rank); return { rank, index }; });
  return ranked.sort((a, b) => a.rank - b.rank || a.index - b.index).slice(0, max).map((x) => x.index).sort((a, b) => a - b).map((i) => items[i]);
}

/** Stichpunkte deduplizieren (gleicher Text, Groß/Klein egal) und als KeyPoints mit stabiler Reihenfolge liefern. */
export function toKeyPoints(items: { text: string; pageIndex: number }[], newID: () => string, max = 60): KeyPoint[] {
  const seen = new Set<string>(); const out: KeyPoint[] = [];
  for (const it of items) {
    const k = it.text.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, " ").trim();
    if (!k || seen.has(k)) continue; seen.add(k);
    out.push({ id: newID(), text: it.text, kind: "keyPoint", pageIndex: it.pageIndex, score: 0 });
  }
  return fairlyCapped(out, max).map((k, i) => ({ ...k, score: 1 - i / (max * 2) }));
}

export function toDefinitions(items: { term: string; explanation: string; pageIndex: number }[], newID: () => string, max = 40): DefinitionEntry[] {
  const seen = new Set<string>(); const out: DefinitionEntry[] = [];
  for (const it of items) {
    const k = it.term.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, " ").trim();
    if (!k || seen.has(k)) continue; seen.add(k);
    out.push({ id: newID(), term: it.term, explanation: it.explanation, pageIndex: it.pageIndex });
  }
  return fairlyCapped(out, max);
}
