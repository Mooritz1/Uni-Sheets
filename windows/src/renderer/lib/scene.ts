import type { AppSettings, BubbleNode } from "../../core/types";

export interface SceneItem { key: string; id: string | null; title: string; sub?: string; kind: BubbleNode["kind"] | "looseFiles"; parentKey: string | null; r: number; missing?: boolean; main?: boolean; fixed?: { x: number; y: number }; offset?: { x: number; y: number } | null; canvasPosition: { x: number; y: number } | null; seed: number }

const isHiddenByDefault = (n: BubbleNode) => n.kind === "file";
/** Orb-Radien wie macOS (`PillSize.orbDiameter`): Haupt 138, direkt darunter 102, tiefer und Systembubbles kleiner. */
export const RADIUS = { main: 69, regular: 51, compact: 42 };
export const TITLE_BAND = 128;
export const MARGIN = 20;
/** Oberkante des freien Bereichs: darüber liegen Titel und Pfad-Pille, Bubbles dürfen dort nicht abgeschnitten werden. */
export const MIN_TOP = 96;
const hash = (s: string) => { let h = 0; for (const c of s) h = (h * 31 + c.charCodeAt(0)) | 0; return (Math.abs(h) % 1000) / 1000; };

/** Auswahl-Regeln des Start-Canvas (Port von CanvasScene.swift). */
export function buildScene(nodes: Record<string, BubbleNode>, rootID: string, settings: AppSettings): SceneItem[] {
  const root = nodes[rootID];
  const docs = root?.childIDs.map((c) => nodes[c]).find((n) => n?.kind === "documents");
  const items: SceneItem[] = [];
  if (!docs) return items;
  const timer = root.childIDs.map((c) => nodes[c]).find((n) => n?.kind === "timer");
  const cardsNode = root.childIDs.map((c) => nodes[c]).find((n) => n?.kind === "flashcards");
  const sets = root.childIDs.map((c) => nodes[c]).find((n) => n?.kind === "settings");
  items.push({ key: docs.id, id: docs.id, title: docs.title, kind: "documents", parentKey: null, r: RADIUS.main, main: true, missing: docs.isMissing, canvasPosition: docs.canvasPosition, seed: hash(docs.id) });
  if (timer) items.push({ key: timer.id, id: timer.id, title: timer.title, kind: "timer", parentKey: null, r: RADIUS.compact, fixed: { x: MARGIN + 12 + RADIUS.compact, y: 100 }, canvasPosition: timer.canvasPosition, seed: hash(timer.id) });
  if (sets) items.push({ key: sets.id, id: sets.id, title: sets.title, kind: "settings", parentKey: null, r: RADIUS.compact, canvasPosition: sets.canvasPosition, fixed: { x: MARGIN + 8 + RADIUS.compact, y: -(MARGIN + 8 + RADIUS.compact) }, seed: hash(sets.id) });
  if (cardsNode) items.push({ key: cardsNode.id, id: cardsNode.id, title: cardsNode.title, kind: "flashcards", parentKey: null, r: RADIUS.compact, canvasPosition: cardsNode.canvasPosition, fixed: { x: MARGIN + 8 + RADIUS.compact * 3 + 16, y: -(MARGIN + 8 + RADIUS.compact) }, seed: hash(cardsNode.id) });
  const visible = (n: BubbleNode, parentVisible: boolean): boolean => n.showsOnCanvas ?? (parentVisible && !isHiddenByDefault(n));
  const walk = (parentKey: string, parentID: string, parentIsDocs: boolean, depth = 1) => {
    for (const cid of nodes[parentID].childIDs) {
      const n = nodes[cid];
      if (!n || n.isHidden) continue;
      const shown = parentIsDocs ? visible(n, true) : n.showsOnCanvas === true;
      if (shown && n.kind !== "file") {
        items.push({ key: n.id, id: n.id, title: n.title, kind: n.kind, parentKey, r: depth <= 1 ? RADIUS.regular : RADIUS.compact, missing: n.isMissing, canvasPosition: n.canvasPosition, sub: n.kind === "module" ? "Modul" : n.kind === "semester" ? "Semester" : undefined, seed: hash(n.id) });
        walk(n.id, n.id, false, depth + 1);
      } else walk(parentKey, n.id, false, depth);
    }
  };
  walk(docs.id, docs.id, true);
  const loose = docs.childIDs.map((c) => nodes[c]).filter((n) => n?.kind === "file" && !n.isHidden);
  if (settings.canvasShowsLooseFiles && loose.length)
    items.push({ key: "__looseFiles", id: null, title: "Dateien", sub: `${loose.length}`, kind: "looseFiles", parentKey: docs.id, r: RADIUS.regular, canvasPosition: settings.canvasLooseFilesOffset, seed: 0.37 });
  return items;
}

/** Ruhelage der Haupt-Bubble ohne gespeicherte Position (wie `CanvasLayout.anchors`: unter dem Titelband). */
export const defaultMainPosition = (size: { w: number; h: number }) => ({ x: 0.5, y: (TITLE_BAND + (size.h - TITLE_BAND) * 0.26) / size.h });

/** Standard-Layout (Port von `CanvasLayout.anchors`): Kinder der Haupt-Bubble als Fächer darunter, tiefere Ebenen
 *  weiter weg vom Großelternteil. Alle Ruhelagen bleiben innerhalb des freien Bereichs (unter Titel/Pfad-Leiste),
 *  damit keine Bubble oben abgeschnitten wird. Ergebnis: Versatz je Bubble relativ zur Eltern-Bubble. */
export function defaultOffsets(items: SceneItem[], size: { w: number; h: number }, mainAnchor: { x: number; y: number }): Map<string, { x: number; y: number }> {
  const out = new Map<string, { x: number; y: number }>();
  const abs = new Map<string, { x: number; y: number }>();
  const rootItem = items.find((i) => i.main);
  if (!rootItem) return out;
  abs.set(rootItem.key, mainAnchor);
  const kidsOf = new Map<string, SceneItem[]>();
  for (const i of items) if (i.parentKey && !i.fixed) kidsOf.set(i.parentKey, [...(kidsOf.get(i.parentKey) ?? []), i]);
  const parentOf = new Map(items.filter((i) => i.parentKey).map((i) => [i.key, i.parentKey!]));
  const queue = [rootItem.key];
  while (queue.length) {
    const pk = queue.shift()!;
    const p = abs.get(pk)!, kids = kidsOf.get(pk) ?? [], n = kids.length;
    const isMain = pk === rootItem.key;
    let base = Math.PI / 2, step = 0.62, rx = 140, ry = 120;
    if (isMain) {
      step = n > 1 ? Math.min(0.62, (2 * Math.PI * 0.82) / (n - 1)) : 0;
      rx = Math.min(size.w * 0.24, 280); ry = Math.min((size.h - TITLE_BAND) * 0.42, 230);
    } else {
      const g = abs.get(parentOf.get(pk) ?? "") ?? mainAnchor;
      if (Math.hypot(p.x - g.x, p.y - g.y) > 1) base = Math.atan2(p.y - g.y, p.x - g.x);
    }
    kids.forEach((k, idx) => {
      const ang = base + (idx - (n - 1) / 2) * step;
      const raw = { x: p.x + Math.cos(ang) * rx, y: p.y + Math.sin(ang) * ry };
      const minX = MARGIN + k.r, maxX = Math.max(minX, size.w - MARGIN - k.r), minY = MIN_TOP + k.r, maxY = Math.max(minY, size.h - MARGIN - k.r);
      const q = { x: Math.min(maxX, Math.max(minX, raw.x)), y: Math.min(maxY, Math.max(minY, raw.y)) };
      abs.set(k.key, q);
      out.set(k.key, { x: q.x - p.x, y: q.y - p.y });
      queue.push(k.key);
    });
  }
  return out;
}
