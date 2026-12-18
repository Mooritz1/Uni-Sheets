// Modul-Zusammenfassung für den Überblick im Lernzettel, gelesen aus dem Modul-Wissen (`Modul.md`, Blöcke
// `keep:kurzbeschreibung` und `keep:zusammenfassung`). Spiegel: UniSheets/ModuleViewer/ModuleSummary.swift.
import { keepBlock, STATUS_UNCHECKED } from "./localai/knowledge";

export interface ModuleSummary { intro: string; scope: string; topics: string[]; sections: { title: string; body: string }[] }

const withoutStatus = (s: string) => s.split("\n").filter((l) => !l.startsWith("_Status:")).join("\n").trim();

/** `null`, wenn es noch keine geprüfte Beschreibung gibt (automatischer Entwurf) oder nichts drinsteht. */
export function parseModuleSummary(text: string): ModuleSummary | null {
  const out: ModuleSummary = { intro: "", scope: "", topics: [], sections: [] };
  const intro = keepBlock("kurzbeschreibung", text);
  if (intro && !intro.includes(STATUS_UNCHECKED)) out.intro = withoutStatus(intro);
  for (const line of withoutStatus(keepBlock("zusammenfassung", text) ?? "").split("\n")) {
    const last = out.sections[out.sections.length - 1];
    if (line.startsWith("### ")) out.sections.push({ title: line.slice(4).trim(), body: "" });
    else if (last) last.body += `${line}\n`;
    else if (line.startsWith("**Umfang:**")) out.scope = line.slice(11).trim();
    else if (line.startsWith("**Themen:**")) out.topics = line.slice(11).split(" · ").map((t) => t.trim()).filter(Boolean);
  }
  out.sections = out.sections.map((s) => ({ ...s, body: s.body.trim() })).filter((s) => s.body);
  return out.intro || out.sections.length ? out : null;
}
