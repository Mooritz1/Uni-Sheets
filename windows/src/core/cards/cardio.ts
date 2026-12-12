import { clozeNumbers } from "./cloze";
import { addNote, deckAndDescendants, deckByID, parseTags, type Uid } from "./store";
import { randomUUID } from "../uuid";
import type { CardOrigin, CardType, FlashStore } from "./model";

export interface ImportedCard { type: CardType; front: string; back: string; extra?: string; tags: string[]; sourceText?: string }
const norm = (s: string) => s.toLowerCase().replace(/\s+/g, " ").trim();

// MARK: Anki-Textformat (TSV/CSV/Semikolon) -----------------------------------------------------

export function splitDelimited(line: string, sep: string): string[] {
  const out: string[] = []; let cur = ""; let q = false;
  for (let i = 0; i < line.length; i++) {
    const ch = line[i];
    if (q) { if (ch === '"') { if (line[i + 1] === '"') { cur += '"'; i++; } else q = false; } else cur += ch; }
    else if (ch === '"' && cur === "") q = true;
    else if (ch === sep) { out.push(cur); cur = ""; } else cur += ch;
  }
  out.push(cur); return out;
}
const cleanHTML = (s: string) => s.replace(/<br\s*\/?>/gi, "\n").replace(/<\/(div|p)>/gi, "\n").replace(/<[^>]+>/g, "").replace(/&nbsp;/g, " ").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&").trim();

/** Liest Anki-Exporte „Notizen als Text“ sowie einfache CSV/TSV-Dateien: Spalte 1 = Vorderseite, 2 = Rückseite, 3 = Tags. */
export function parseDelimitedText(text: string): ImportedCard[] {
  const lines = text.replace(/^﻿/, "").split(/\r?\n/);
  let sep = ""; let tagsCol = -1; const body: string[] = [];
  for (const l of lines) {
    if (l.startsWith("#")) {
      const m = /^#separator:(.+)$/i.exec(l);
      if (m) sep = ({ tab: "\t", semicolon: ";", comma: ",", pipe: "|", space: " " } as Record<string, string>)[m[1].trim().toLowerCase()] ?? m[1].trim();
      const t = /^#tags column:(\d+)/i.exec(l); if (t) tagsCol = Number(t[1]) - 1;
      continue;
    }
    if (l.trim()) body.push(l);
  }
  if (!body.length) return [];
  if (!sep) { const first = body[0]; sep = first.includes("\t") ? "\t" : (first.match(/;/g)?.length ?? 0) >= (first.match(/,/g)?.length ?? 0) && first.includes(";") ? ";" : ","; }
  const out: ImportedCard[] = [];
  for (const l of body) {
    const cols = splitDelimited(l, sep).map(cleanHTML);
    const tc = tagsCol >= 0 ? tagsCol : cols.length >= 3 ? 2 : -1;
    const tags = tc >= 0 && cols[tc] ? parseTags(cols[tc]) : [];
    const front = cols[0]?.trim() ?? ""; const back = cols[1]?.trim() ?? "";
    if (!front) continue;
    if (/\{\{c\d+::/.test(front)) out.push({ type: "cloze", front, back: "", extra: back || undefined, tags });
    else if (back) out.push({ type: "basic", front, back, tags });
  }
  return out;
}
const esc = (s: string) => s.replace(/\r?\n/g, "<br>");
export function exportDelimitedText(s: FlashStore, deckID: string): string {
  const ids = new Set(deckAndDescendants(s, deckID).map((d) => d.id));
  const seen = new Set<string>(); const rows: string[] = ["#separator:tab", "#html:true", "#tags column:3"];
  for (const c of s.cards) {
    if (!ids.has(c.deckID) || seen.has(c.noteID)) continue; seen.add(c.noteID);
    const f = c.type === "cloze" ? c.front : c.front; const b = c.type === "cloze" ? (c.back || c.extra || "") : c.back;
    rows.push([esc(f), esc(b), c.tags.join(" ")].map((x) => (/[\t"]/.test(x) ? `"${x.replace(/"/g, '""')}"` : x)).join("\t"));
  }
  return rows.join("\n") + "\n";
}

// MARK: KI-Import (JSON) ------------------------------------------------------------------------

export const AI_FORMAT = "unisheets-cards/1";
export interface AIParse { deckTitle?: string; cards: ImportedCard[]; skipped: number; error?: string }
/** Liest die Antwort einer KI. Toleriert Markdown-Zäune, Text drumherum, Listen statt Objekt und gängige Schlüsselvarianten. */
export function parseAIResponse(text: string): AIParse {
  let body = text.trim();
  const fence = /```(?:json)?\s*([\s\S]*?)```/i.exec(body); if (fence) body = fence[1].trim();
  const start = body.search(/[[{]/); if (start < 0) return { cards: [], skipped: 0, error: "Kein JSON gefunden." };
  const end = Math.max(body.lastIndexOf("}"), body.lastIndexOf("]"));
  let data: any;
  try { data = JSON.parse(body.slice(start, end + 1)); } catch { return { cards: [], skipped: 0, error: "Das JSON ist nicht lesbar (Klammern oder Anführungszeichen prüfen)." }; }
  const list: any[] = Array.isArray(data) ? data : Array.isArray(data?.cards) ? data.cards : [];
  const cards: ImportedCard[] = []; let skipped = 0;
  const str = (v: unknown) => (typeof v === "string" ? v.trim() : "");
  for (const it of list) {
    const type = str(it?.type).toLowerCase();
    const text = str(it?.text) || str(it?.cloze);
    const front = str(it?.front) || str(it?.question) || str(it?.frage) || str(it?.q) || str(it?.vorderseite);
    const back = str(it?.back) || str(it?.answer) || str(it?.antwort) || str(it?.a) || str(it?.rückseite);
    const tags = Array.isArray(it?.tags) ? it.tags.map(String).flatMap(parseTags) : typeof it?.tags === "string" ? parseTags(it.tags) : [];
    const extra = str(it?.extra) || str(it?.hint) || str(it?.hinweis) || undefined;
    const sourceText = str(it?.source) || str(it?.quelle) || undefined;
    if (type === "cloze" || /\{\{c\d+::/.test(text || front)) {
      const t = text || front;
      if (clozeNumbers(t).length) { cards.push({ type: "cloze", front: t, back: "", extra: extra ?? (back || undefined), tags, sourceText }); continue; }
    } else if (front && back) { cards.push({ type: type === "reversed" ? "reversed" : "basic", front, back, extra, tags, sourceText }); continue; }
    skipped++;
  }
  return { deckTitle: str(data?.deck) || str(data?.title) || undefined, cards, skipped, error: cards.length ? undefined : "Keine gültigen Karten gefunden." };
}

export interface PromptOptions { title: string; files: string[]; count: number; focus?: string }
/** Fertiger Prompt für eine Frontier-KI (ChatGPT, Claude, Gemini …) samt Aufgabe und exaktem Datenformat. */
export function buildAIPrompt(o: PromptOptions): string {
  const files = o.files.length ? o.files.map((f) => `- ${f}`).join("\n") : "- (die Unterlagen, die du anhängst)";
  return `Du bist ein erfahrener Dozent und erstellst Lernkarten für die Klausurvorbereitung (Spaced Repetition, wie Anki).

THEMA: ${o.title}
DATEIEN: Lies die angehängten Unterlagen vollständig. Hänge diese Dateien an:
${files}
${o.focus ? `SCHWERPUNKT: ${o.focus}\n` : ""}
AUFGABE: Erstelle etwa ${o.count} hochwertige Lernkarten ausschließlich aus dem Inhalt dieser Unterlagen.

QUALITÄTSREGELN:
- Jede Karte prüft genau EINEN klausurrelevanten Gedanken (Definition, Zusammenhang, Formel samt Bedeutung der Größen, Unterschied, Vorgehen, typische Fehler).
- Fragen müssen ohne Folie verständlich sein; keine Verweise wie „siehe Abb. 3“, „Folie 12“ oder „im Skript“.
- Keine Karten zu Organisatorischem, Titelseiten, Literaturlisten, Bildunterschriften oder Aufgabennummern.
- Antworten kurz und präzise (1–3 Sätze oder Stichpunkte). Formeln in Klartext (z. B. U = R · I).
- Nutze Lückentext-Karten (cloze) für Sätze mit einem zentralen Begriff, sonst Frage-Antwort-Karten (basic).
- Schreibe auf Deutsch, Fachbegriffe wie in den Unterlagen.

AUSGABEFORMAT: Antworte NUR mit einem JSON-Objekt (kein weiterer Text), exakt in diesem Format:
{
  "format": "${AI_FORMAT}",
  "deck": "${o.title}",
  "cards": [
    { "type": "basic", "front": "Frage", "back": "Antwort", "tags": ["Kapitel", "Thema"], "source": "Dateiname, Seite 4" },
    { "type": "cloze", "text": "Die {{c1::Lorentzkraft}} wirkt senkrecht zur {{c2::Bewegungsrichtung}}.", "extra": "optionaler Hinweis", "tags": ["Thema"], "source": "Dateiname, Seite 7" }
  ]
}
Erlaubte Werte für "type": "basic" (Vorder-/Rückseite), "reversed" (beide Richtungen), "cloze" (Lückentext mit {{c1::…}}, {{c2::…}}).`;
}

// MARK: Import in den Speicher ------------------------------------------------------------------

export function importCards(s: FlashStore, deckID: string, cards: ImportedCard[], origin: CardOrigin, now: number, uid: Uid = randomUUID): { store: FlashStore; added: number; duplicates: number } {
  let store = s; let added = 0, duplicates = 0;
  const seen = new Set(store.cards.filter((c) => c.deckID === deckID).map((c) => norm(c.front)));
  if (!deckByID(store, deckID)) return { store, added: 0, duplicates: 0 };
  for (const c of cards) {
    if (seen.has(norm(c.front))) { duplicates++; continue; }
    const r = addNote(store, { deckID, type: c.type, front: c.front, back: c.back, extra: c.extra, tags: c.tags, origin, source: c.sourceText ? { title: c.sourceText } : undefined }, now, uid);
    if (r.cards.length) { store = r.store; seen.add(norm(c.front)); added++; }
  }
  return { store, added, duplicates };
}

// MARK: Anki-Paket (.apkg) ------------------------------------------------------------------------

/** Anki-Feld bereinigen: Bilder → „[Bild: Datei]“, Ton entfernen, HTML zu Text. Medien selbst werden nicht übernommen. */
export function cleanAnkiField(s: string): string {
  return cleanHTML(
    s.replace(/\[sound:[^\]]*\]/gi, "")
      .replace(/<img\b[^>]*\bsrc\s*=\s*["']?([^"' >]+)["']?[^>]*>/gi, (_m, f: string) => ` [Bild: ${decodeURIComponent(f.split(/[\\/]/).pop() ?? f)}] `),
  ).replace(/[ \t]+/g, " ").trim();
}

/** Notizen aus `collection.anki2` (Felder durch U+001F getrennt, Tags durch Leerzeichen) in Karten umwandeln. Bilder werden zu Platzhaltern. */
export function ankiNotesToCards(notes: { flds: string; tags: string }[]): { cards: ImportedCard[]; withMedia: number; skipped: number } {
  const cards: ImportedCard[] = []; let withMedia = 0, skipped = 0;
  for (const n of notes) {
    const raw = n.flds.split("\x1f");
    if (/<img\b|\[sound:/i.test(n.flds)) withMedia++;
    const f = raw.map(cleanAnkiField);
    const tags = parseTags(n.tags ?? "");
    const front = f[0] ?? "", back = f[1] ?? "";
    if (!front) { skipped++; continue; }
    if (/\{\{c\d+::/.test(front)) cards.push({ type: "cloze", front, back: "", extra: back || undefined, tags });
    else if (back) cards.push({ type: "basic", front, back, tags });
    else skipped++;
  }
  return { cards, withMedia, skipped };
}
