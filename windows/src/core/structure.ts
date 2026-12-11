// Struktur von null anlegen: ein grober Entwurf (eingerückte Liste) wird zu echten Ordnern + Bubbles.
// Spiegel von UniSheets/Sync/StructurePlan.swift – gleiche Regeln auf macOS und Windows.
import { isSemester } from "./classifier";

export type PlanKind = "semester" | "module" | "folder";
export interface PlanNode {
  /** Ordnername (bereinigt). */
  name: string;
  depth: number;
  /** Ausdrücklich gewählte Art („(Modul)“ am Zeilenende), sonst automatisch. */
  explicit?: PlanKind;
  /** Namen aller Vorfahren inklusive dieses Ordners. */
  path: string[];
}

const KIND_WORDS: Record<string, PlanKind> = { semester: "semester", modul: "module", module: "module", ordner: "folder", folder: "folder" };
const MARKER = /\s*[([]\s*(semester|modul|module|ordner|folder)\s*[)\]]\s*$/i;
const BULLET = /^[-*•–·]\s+(?=\S)/;

/** Ungültige Zeichen für Ordnernamen ersetzen, Länge begrenzen, abschließende Punkte/Leerzeichen entfernen (Windows). */
export function sanitizeFolderName(raw: string): string {
  const s = raw.replace(/[\\/:*?"<>|\u0000-\u001f]/g, "-").replace(/\s+/g, " ").trim().replace(/[. ]+$/, "").slice(0, 120).trim();
  return s === "." || s === ".." ? "" : s;
}

/** Eingerückte Liste lesen. Einrückung (Leerzeichen/Tabs) = Ebene; Aufzählungszeichen und Markierungen am Zeilenende sind erlaubt. */
export function parseOutline(text: string): { nodes: PlanNode[]; skipped: number } {
  const nodes: PlanNode[] = [];
  const stack: { indent: number; name: string }[] = [];
  const seen = new Set<string>();
  let skipped = 0;
  for (const line of text.split(/\r?\n/)) {
    if (!line.trim()) continue;
    const indent = (/^[ \t]*/.exec(line)![0]).replace(/\t/g, "    ").length;
    let body = line.trim().replace(BULLET, "");
    let explicit: PlanKind | undefined;
    const m = MARKER.exec(body);
    if (m) { explicit = KIND_WORDS[m[1].toLowerCase()]; body = body.slice(0, m.index); }
    const name = sanitizeFolderName(body);
    if (!name) { skipped++; continue; }
    while (stack.length && stack[stack.length - 1].indent >= indent) stack.pop();
    const path = [...stack.map((s) => s.name), name];
    stack.push({ indent, name });
    const key = path.map((p) => p.toLowerCase()).join("/");
    if (seen.has(key)) { skipped++; continue; }
    seen.add(key);
    nodes.push({ name, depth: path.length - 1, explicit, path });
  }
  return { nodes, skipped };
}

/** Art eines Ordners: ausdrücklich gewählt, sonst Semester nach Namen, Ordner direkt in einem Semester = Modul, sonst Ordner. */
export function planKind(node: PlanNode, parentKind: PlanKind | undefined): PlanKind {
  if (node.explicit) return node.explicit;
  if (isSemester(node.name)) return "semester";
  if (parentKind === "semester") return "module";
  return "folder";
}

/** Arten aller Knoten (Reihenfolge wie `nodes`). */
export function planKinds(nodes: PlanNode[]): PlanKind[] {
  const byPath = new Map<string, PlanKind>();
  return nodes.map((n) => {
    const parent = byPath.get(n.path.slice(0, -1).join("/").toLowerCase());
    const k = planKind(n, parent);
    byPath.set(n.path.join("/").toLowerCase(), k);
    return k;
  });
}

/** Freien Dateinamen finden („Name.pdf“, „Name (2).pdf“ …), ohne etwas zu überschreiben. */
export function uniqueName(name: string, exists: (candidate: string) => boolean): string {
  if (!exists(name)) return name;
  const dot = name.lastIndexOf(".");
  const stem = dot > 0 ? name.slice(0, dot) : name, ext = dot > 0 ? name.slice(dot) : "";
  for (let i = 2; i < 1000; i++) { const c = `${stem} (${i})${ext}`; if (!exists(c)) return c; }
  return `${stem} (${Date.now()})${ext}`;
}
