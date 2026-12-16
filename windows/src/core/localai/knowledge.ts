// Modul-Wissen: die Kontext-Dateien im Datenordner (`Kontext/<Semester>/<Modul>/Modul.md`, nie im Repo und nie im Modulordner).
// Abschnitte zwischen `<!-- auto:NAME -->` und `<!-- /auto:NAME -->` erzeugt ein Werkzeug neu und bleiben hier unangetastet;
// Abschnitte zwischen `<!-- keep:NAME -->` und `<!-- /keep:NAME -->` gehören dem Nutzer und der KI (Kurzbeschreibung, Notizen).
// Rein funktional (Dateizugriff macht der Main-Prozess). Spiegel: UniSheets/LocalAI/ModuleKnowledge.swift.
import type { BubbleNode, IndexedDocument, ModuleIndex } from "../types";
import { extractJSON, tidy } from "./prompts";

export const KNOWLEDGE_FOLDER = "Kontext";
export const STATUS_UNCHECKED = "_Status: ungeprüft_";

// ----- Datei finden -----

const safeName = (s: string) => s.normalize("NFC").replace(/[/:\\]/g, "-").trim();

/**
 * Relativer Pfad von `Modul.md` unterhalb von `Kontext/`: aus `manifest.json` (Modul-ID → Pfad) oder,
 * wenn dort nicht eingetragen, aus der Bubble-Kette (ohne Wurzel und „Unterlagen“).
 */
export function knowledgeRelPath(moduleID: string, manifest: unknown, nodes: Record<string, BubbleNode>): string[] {
  const entries = (manifest as { eintraege?: { nodeID?: string; modul?: string }[] } | null)?.eintraege;
  const hit = Array.isArray(entries) ? entries.find((e) => typeof e?.nodeID === "string" && e.nodeID.toLowerCase() === moduleID.toLowerCase()) : undefined;
  if (hit && typeof hit.modul === "string" && hit.modul && !hit.modul.split(/[\\/]/).includes("..")) return hit.modul.split(/[\\/]/).filter(Boolean);
  const titles: string[] = [];
  let id: string | null = moduleID;
  const seen = new Set<string>();
  while (id && nodes[id] && !seen.has(id)) {
    seen.add(id);
    const n: BubbleNode = nodes[id];
    if (n.kind !== "root" && n.kind !== "documents") titles.unshift(safeName(n.title));
    id = n.parentID;
  }
  return [...titles, "Modul.md"];
}

// ----- Lesen -----

export function frontmatter(text: string): Record<string, string> {
  if (!text.startsWith("---\n")) return {};
  const end = text.indexOf("\n---", 4);
  if (end < 0) return {};
  const out: Record<string, string> = {};
  for (const line of text.slice(4, end).split("\n")) {
    const colon = line.indexOf(":");
    if (colon < 0) continue;
    let value = line.slice(colon + 1).trim();
    if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) value = value.slice(1, -1);
    out[line.slice(0, colon).trim()] = value;
  }
  return out;
}

/** Verwaltungsordner (Bescheinigungen, Bewerbung …): nur Dateinamen, Inhalte werden nicht übernommen. */
export function isLean(text: string): boolean {
  const inhalte = frontmatter(text).inhalte;
  return inhalte !== undefined && !inhalte.toLowerCase().startsWith("vollständig");
}

const trimNewlines = (s: string) => s.replace(/^\n+|\n+$/g, "");

export function keepBlock(name: string, text: string): string | null {
  const open = `<!-- keep:${name} -->`, close = `<!-- /keep:${name} -->`;
  const a = text.indexOf(open);
  if (a < 0) return null;
  const b = text.indexOf(close, a + open.length);
  if (b < 0) return null;
  return trimNewlines(text.slice(a + open.length, b));
}

/** Ersetzt den Inhalt eines keep-Blocks; fehlt er, kommt er als neuer Abschnitt ans Ende. Der Rest bleibt Zeichen für Zeichen gleich. */
export function replacingKeep(name: string, body: string, text: string, heading: string): string {
  const open = `<!-- keep:${name} -->`, close = `<!-- /keep:${name} -->`;
  const block = `${open}\n${body.trim()}\n${close}`;
  const a = text.indexOf(open);
  const b = a < 0 ? -1 : text.indexOf(close, a + open.length);
  if (a < 0 || b < 0) return `${text.trim()}\n\n## ${heading}\n${block}\n`;
  return text.slice(0, a) + block + text.slice(b + close.length);
}

/** Kurzbeschreibung darf die KI ersetzen, solange sie ein Entwurf ist oder von der KI stammt (nie eigenen Text des Nutzers). */
export function summaryIsReplaceable(text: string): boolean {
  const body = keepBlock("kurzbeschreibung", text);
  if (body === null) return true;
  return body.includes(STATUS_UNCHECKED) || body.includes("Status: von KI geprüft") || body === "";
}

/** Lesbare Fassung für den Prompt: ohne Kopfdaten, Kommentare und Hinweise an Modelle, gekürzt. */
export function knowledgeDigest(text: string, limit = 6000): string {
  let body = text;
  if (text.startsWith("---\n")) { const end = text.indexOf("\n---", 4); if (end >= 0) body = text.slice(end + 4); }
  const lines = body.split("\n").filter((line) => {
    const t = line.trim();
    return !(t.startsWith("<!--") && t.endsWith("-->")) && !t.startsWith(">") && !t.startsWith("_Hier dürfen") && !t.startsWith("_Entwurf aus");
  });
  const joined = lines.join("\n").replace(/\n{3,}/g, "\n\n").trim();
  return joined.length > limit ? `${joined.slice(0, limit)} …` : joined;
}

// ----- Schreiben -----

/** Neue Datei für ein Modul, das noch keine hat (das Kontext-Werkzeug ergänzt später die auto-Abschnitte). */
export function knowledgeSkeleton(title: string, moduleID: string, date: string): string {
  return `---
typ: "modul"
titel: "${title.replace(/"/g, "'")}"
modul_id: "${moduleID.toLowerCase()}"
erzeugt: "${date}"
inhalte: "vollständig"
---

# ${title}

> **Für lokale KI-Modelle:** Ändere nur Text zwischen \`<!-- keep:… -->\` und \`<!-- /keep:… -->\`.
> Belege Ergänzungen mit Datei und Seite, rate nicht.

## Kurzbeschreibung
<!-- keep:kurzbeschreibung -->
${STATUS_UNCHECKED}
<!-- /keep:kurzbeschreibung -->

## Notizen und Ergänzungen
<!-- keep:notizen -->
_Hier dürfen Moritz und lokale KI-Modelle Erkenntnisse ergänzen. Format je Eintrag: \`- Aussage (Datei, S. n; Modell, Datum)\`_
<!-- /keep:notizen -->`;
}

/** Vergleichsform einer Notiz (ohne Quelle in Klammern am Ende, ohne Satzzeichen). */
export function noteKey(s: string): string {
  return s.replace(/\s*\([^()]*\)\s*$/, "").toLowerCase().replace(/[^\p{L}\p{N}]/gu, "");
}

/** Hängt Notizen an den keep-Block „notizen“ an (Dubletten werden übersprungen). */
export function appendingNotes(entries: string[], text: string): { text: string; added: number } {
  const current = keepBlock("notizen", text) ?? "";
  const known = new Set(current.split("\n").map(noteKey).filter(Boolean));
  const lines = current ? current.split("\n") : [];
  let added = 0;
  for (const entry of entries) {
    const line = entry.startsWith("- ") ? entry : `- ${entry}`;
    const key = noteKey(line);
    if (key.length < 12 || known.has(key)) continue;
    known.add(key); lines.push(line); added++;
  }
  if (!added) return { text, added: 0 };
  return { text: replacingKeep("notizen", lines.join("\n"), text, "Notizen und Ergänzungen"), added };
}

/** Eintrag im vereinbarten Format: `- Aussage (Datei, S. n; Modell, Datum)`. */
export function noteLine(statement: string, sources: string[], model: string, date: string): string {
  const clean = statement.replace(/\s*\[\d+(?:[,;] ?\d+)*\]/g, "").replace(/\s+/g, " ").trim();
  return `- ${clean} (${sources.length ? `${sources.join("; ")}; ` : ""}${model}, ${date})`;
}

export function today(d = new Date()): string {
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
}

// ----- Nachtlauf: verbessern -----

export const IMPROVE_SCHEMA = {
  type: "object",
  properties: {
    kurzbeschreibung: { type: "string" },
    notizen: { type: "array", items: { type: "object", properties: { aussage: { type: "string" }, datei: { type: "string" }, seite: { type: "integer" } }, required: ["aussage", "datei"] } },
  },
  required: ["kurzbeschreibung", "notizen"],
};

const KIND_ORDER = ["lecture", "script", "exercise", "solution", "exam", "other"];
const baseName = (p: string) => p.split("/").pop() ?? p;
const bestOverview = (d: IndexedDocument) => d.notes?.aiOverview || d.notes?.overview || "";

/** Stoff für die Verbesserung: je Datei Überblick und Klausur-Schwerpunkte (Lernstoff zuerst), gekürzt. */
export function knowledgeMaterial(idx: ModuleIndex, limit = 14000): string {
  const rank = (d: IndexedDocument) => { const i = KIND_ORDER.indexOf(d.kind ?? "other"); return i < 0 ? 9 : i; };
  const docs = idx.documents.filter((d) => d.kind !== "organisational" && d.notes)
    .sort((a, b) => rank(a) - rank(b) || (a.relativePath < b.relativePath ? -1 : a.relativePath > b.relativePath ? 1 : 0));
  let out = "";
  for (const d of docs) {
    let block = `### ${baseName(d.relativePath)} (${d.pageCount} S.)\n${bestOverview(d)}`;
    if (d.notes?.aiExamFocus?.length) block += `\nKlausur: ${d.notes.aiExamFocus.join("; ")}`;
    const topics = d.topics.slice(0, 8).map((t) => `${t.title} (S. ${t.pageIndex + 1})`).join(", ");
    if (topics) block += `\nThemen: ${topics}`;
    if (out.length + block.length > limit) break;
    out += `${block}\n\n`;
  }
  return out.trim();
}

export function improvePrompt(o: { moduleTitle: string; knowledge: string; material: string; existingNotes: string; replaceSummary: boolean }): string {
  return `Modul: „${o.moduleTitle}“. Du pflegst das Modul-Wissen, eine Zusammenfassung der Unterlagen für Lernende und andere KI-Modelle.

Aufgaben:
${o.replaceSummary ? `- "kurzbeschreibung": 3 bis 6 Sätze: worum es im Modul geht, wie die Themen zusammenhängen, welche Methoden und Formeln zentral sind und worauf es in der Klausur ankommt.` : `- "kurzbeschreibung": leer lassen (Moritz hat sie selbst geschrieben).`}
- "notizen": bis zu 6 neue, wichtige Erkenntnisse, die so noch nicht in den Notizen stehen: Zusammenhänge zwischen Dateien, typische Klausuraufgaben, häufige Fehler, zentrale Formeln mit Bedeutung. Je Erkenntnis 1 bis 2 Sätze, dazu "datei" (genauer Dateiname wie unten) und "seite" (falls bekannt).
- Nur was aus den Unterlagen unten hervorgeht. Nichts Organisatorisches, keine Allgemeinplätze, keine Wiederholung der Notizen.

Format: {"kurzbeschreibung":"…","notizen":[{"aussage":"…","datei":"VL3.pdf","seite":12}]}

Bisheriges Modul-Wissen:
${o.knowledge || "(noch keins)"}

Vorhandene Notizen:
${o.existingNotes || "(keine)"}

Unterlagen (Überblick je Datei):
${o.material}`;
}

export interface KnowledgeImprovement { summary: string | null; notes: string[] }

/** Antwort prüfen: Datei muss zum Modul gehören, Seite im Bereich; daraus Einträge im vereinbarten Format. */
export function parseImprovement(text: string, idx: ModuleIndex, model: string, date: string): KnowledgeImprovement {
  const j = extractJSON(text);
  if (!j || typeof j !== "object" || Array.isArray(j)) return { summary: null, notes: [] };
  const summary = tidy(typeof j.kurzbeschreibung === "string" ? j.kurzbeschreibung : "", 1400);
  const notes: string[] = [];
  const eq = (a: string, b: string) => a.localeCompare(b, undefined, { sensitivity: "accent" }) === 0;
  for (const n of (Array.isArray(j.notizen) ? j.notizen : []).slice(0, 6)) {
    const statement = tidy(typeof n?.aussage === "string" ? n.aussage : "", 400);
    const file = (typeof n?.datei === "string" ? n.datei : "").trim();
    if (statement.length < 20 || !file) continue;
    const doc = idx.documents.find((d) => {
      const name = baseName(d.relativePath);
      return eq(name, file) || eq(d.relativePath, file) || eq(name.replace(/\.[^.]+$/, ""), file);
    });
    if (!doc) continue;
    let source = baseName(doc.relativePath);
    const page = Math.trunc(Number(n?.seite));
    if (Number.isFinite(page) && page >= 1 && page <= Math.max(1, doc.pageCount)) source += `, S. ${page}`;
    notes.push(noteLine(statement, [source], model, date));
  }
  return { summary: summary.length >= 80 ? summary : null, notes };
}

/** Wendet eine Verbesserung an: Kurzbeschreibung (nur wenn ersetzbar) mit Status-Zeile, neue Notizen ans Ende. */
export function applyingImprovement(imp: KnowledgeImprovement, text: string, model: string, date: string): string {
  let out = text;
  if (imp.summary && summaryIsReplaceable(out)) {
    out = replacingKeep("kurzbeschreibung", `${imp.summary}\n\n_Status: von KI geprüft, ${model}, ${date}_`, out, "Kurzbeschreibung");
  }
  return appendingNotes(imp.notes, out).text;
}
