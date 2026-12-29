/**
 * Stromschutz der lokalen KI (Spiegel: `UniSheets/LocalAI/AIPower.swift`).
 * Die KI-Auswertung läuft nur, solange Uni-Sheets offen ist **und** der Rechner am Netzteil hängt. Der Nutzer darf das
 * nach einer Warnung für genau einen Lauf übergehen; ohne Netzteil ist bei `LOW_BATTERY_PERCENT` trotzdem Schluss.
 * Im Zweifel (Stromquelle oder Akkustand nicht lesbar) wird nicht ausgewertet.
 */
export const LOW_BATTERY_PERCENT = 20;

export interface PowerState {
  /** Hängt der Rechner am Netzteil? null = nicht lesbar. */
  onAC: boolean | null;
  /** Akkustand 0–100, null = nicht lesbar (oder kein Akku). */
  percent: number | null;
  /** Lädt der Akku gerade (oder ist er voll)? */
  charging: boolean;
}
/** Warum die KI gerade nicht laufen darf. */
export type PowerBlock = "appClosed" | "battery" | "lowBattery" | "unknownLevel";
/** Wofür ein Override gilt: immer nur für einen Lauf dieser Art. */
export type PowerScope = "analysis" | "benchmark" | "cards";

export interface PowerInfo {
  /** Sperre ohne Override (null = die KI darf laufen). */
  block: PowerBlock | null;
  /** Läuft gerade etwas mit Override auf Akku? */
  override: PowerScope | null;
  /** Lässt sich die Sperre nach einer Warnung übergehen? */
  canOverride: boolean;
  percent: number | null;
}

export function powerBlock(p: PowerState, appOpen: boolean, override: boolean): PowerBlock | null {
  if (!appOpen) return "appClosed";
  const low = p.percent !== null && p.percent <= LOW_BATTERY_PERCENT;
  // Am Netzteil, aber der fast leere Akku lädt nicht: Das Netzteil ist zu schwach für die Last.
  if (p.onAC === true) return low && !p.charging ? "lowBattery" : null;
  if (low) return "lowBattery";
  if (!override) return "battery";
  return p.percent === null ? "unknownLevel" : null;
}

export function powerInfo(p: PowerState, appOpen: boolean, override: PowerScope | null): PowerInfo {
  return { block: powerBlock(p, appOpen, false), override, canOverride: p.onAC !== true && powerBlock(p, appOpen, true) === null, percent: p.percent };
}

/** Grund für Anzeige und Protokoll. */
export function powerText(block: PowerBlock, percent: number | null): string {
  const level = percent === null ? "" : ` (${percent} %)`;
  switch (block) {
    case "appClosed": return "Das Fenster von Uni-Sheets ist geschlossen.";
    case "battery": return `Der Rechner läuft auf Akku${level}.`;
    case "lowBattery": return `Der Akku ist fast leer${level} und lädt nicht.`;
    case "unknownLevel": return "Der Akkustand lässt sich nicht lesen.";
  }
}
/** Hinweis in den Einstellungen, solange die Auswertung wartet. */
export const pausedText = (block: PowerBlock, percent: number | null) =>
  `Pausiert: ${powerText(block, percent)} Am Netzteil geht es von selbst weiter.`;

export const OVERRIDE_TITLE = "Lokale KI auf Akku laufen lassen?";
export const OVERRIDE_BUTTON = "Trotzdem auf Akku starten";
export const overrideWarning = (percent: number | null) =>
  `Der Rechner hängt nicht am Netzteil${percent === null ? "" : ` (Akku ${percent} %)`}. Die lokale KI lastet ihn voll aus und kann den Akku in kurzer Zeit leeren. `
  + `Das gilt nur für diesen einen Lauf. Bei ${LOW_BATTERY_PERCENT} % stoppt Uni-Sheets automatisch; was bis dahin ausgewertet ist, bleibt erhalten.`;
