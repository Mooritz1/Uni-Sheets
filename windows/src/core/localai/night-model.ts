import { assessModel, verdictOf } from "./benchmark";
import type { InstalledModel, LocalAIError, ModelInfo } from "./client";
import { sameModel } from "./settings";

/**
 * Vorabprüfung zu Beginn jedes Nachtlaufs: Lädt das Nachtmodell überhaupt? Sonst das nächstkleinere geeignete Modell,
 * zuletzt das Tagesmodell. Gilt nur für diesen Lauf. Spiegel: `UniSheets/LocalAI/NightModelCheck.swift`.
 */
export interface NightModelInput { night: string; day: string; installed: InstalledModel[]; infos: Record<string, ModelInfo | null>; ramGB: number }
/** `model` null = keins lädt, der Lauf beginnt nicht. `notes` = Zeilen fürs Protokoll. */
export interface NightModelResult { model: string | null; notes: string[] }

/**
 * Ersatz in dieser Reihenfolge: installierte, laut `assessModel` gut geeignete Modelle, kleiner als das Nachtmodell, größte
 * zuerst; zuletzt das Tagesmodell. Cloud-Modelle von Ollama nie: Unterlagen verlassen den Rechner nicht.
 */
export function nightFallbacks({ night, day, installed, infos, ramGB }: NightModelInput): string[] {
  const nightSize = installed.find((m) => sameModel(m.name, night))?.sizeBytes ?? Infinity;
  let out = installed
    .filter((m) => !m.name.toLowerCase().endsWith("cloud") && !sameModel(m.name, night) && m.sizeBytes !== undefined && m.sizeBytes < nightSize
      && verdictOf(assessModel(m, infos[m.name], ramGB), infos[m.name]) === "suitable")
    .sort((a, b) => b.sizeBytes! - a.sizeBytes! || a.name.localeCompare(b.name))
    .map((m) => m.name);
  if (day && !sameModel(day, night)) out = [...out.filter((n) => !sameModel(n, day)), day];
  return out;
}

/** `probe` lädt das Modell mit einer kurzen Anfrage (null = klappt). */
export async function checkNightModel(input: NightModelInput, probe: (model: string) => Promise<LocalAIError | null>): Promise<NightModelResult> {
  const { night, installed } = input;
  let reason = "";
  for (const [i, name] of [night, ...nightFallbacks(input)].entries()) {
    const error = await probe(name);
    if (error && (error.kind === "unreachable" || error.kind === "cancelled")) return { model: null, notes: [error.message] };
    if (error) {
      if (i === 0) reason = installed.length && !installed.some((m) => sameModel(m.name, night)) ? "ist nicht installiert"
        : error.outOfMemory ? "passt nicht in den Speicher" : `lässt sich nicht laden (${error.message})`;
      continue;
    }
    if (i === 0) return { model: name, notes: [] };
    return { model: name, notes: [`„${night}“ ${reason}, stattdessen „${name}“ verwendet.`, `Empfehlung: in den Einstellungen unter „Lokale KI“ das Nachtmodell auf „${name}“ umstellen.`] };
  }
  return { model: null, notes: [`„${night}“ ${reason}, und kein kleineres Modell lässt sich laden. Nichts ausgewertet.`,
    "Empfehlung: in den Einstellungen unter „Lokale KI“ ein kleineres Nachtmodell wählen oder Programme schließen."] };
}
