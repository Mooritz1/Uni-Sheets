import type { AppSettings, BubbleNode } from "../../core/types";

export interface SceneItem { key: string; id: string | null; title: string; sub?: string; kind: BubbleNode["kind"] | "looseFiles"; parentKey: string | null; r: number; missing?: boolean; main?: boolean; fixed?: { x: number; y: number }; offset?: { x: number; y: number } | null; canvasPosition: { x: number; y: number } | null; seed: number }

const isHiddenByDefault = (n: BubbleNode) => n.kind === "file";
export const radiusFor = (title: string, base = 52) => Math.min(base + 24, base + Math.max(0, title.length - 8) * 1.3);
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
  items.push({ key: docs.id, id: docs.id, title: docs.title, kind: "documents", parentKey: null, r: 92, main: true, missing: docs.isMissing, canvasPosition: docs.canvasPosition, seed: hash(docs.id) });
  if (timer) items.push({ key: timer.id, id: timer.id, title: timer.title, kind: "timer", parentKey: null, r: 40, fixed: { x: 74, y: 48 }, canvasPosition: null, seed: hash(timer.id) });
  if (sets) items.push({ key: sets.id, id: sets.id, title: sets.title, kind: "settings", parentKey: null, r: 46, canvasPosition: null, fixed: { x: 70, y: -70 }, seed: hash(sets.id) });
  if (cardsNode) items.push({ key: cardsNode.id, id: cardsNode.id, title: cardsNode.title, kind: "flashcards", parentKey: null, r: 46, canvasPosition: null, fixed: { x: 190, y: -70 }, seed: hash(cardsNode.id) });
  const visible = (n: BubbleNode, parentVisible: boolean): boolean => n.showsOnCanvas ?? (parentVisible && !isHiddenByDefault(n));
  const walk = (parentKey: string, parentID: string, parentIsDocs: boolean) => {
    for (const cid of nodes[parentID].childIDs) {
      const n = nodes[cid];
      if (!n || n.isHidden) continue;
      const shown = parentIsDocs ? visible(n, true) : n.showsOnCanvas === true;
      if (shown && n.kind !== "file") {
        items.push({ key: n.id, id: n.id, title: n.title, kind: n.kind, parentKey, r: radiusFor(n.title), missing: n.isMissing, canvasPosition: n.canvasPosition, sub: n.kind === "module" ? "Modul" : n.kind === "semester" ? "Semester" : undefined, seed: hash(n.id) });
        walk(n.id, n.id, false);
      } else walk(parentKey, n.id, false);
    }
  };
  walk(docs.id, docs.id, true);
  const loose = docs.childIDs.map((c) => nodes[c]).filter((n) => n?.kind === "file" && !n.isHidden);
  if (settings.canvasShowsLooseFiles && loose.length)
    items.push({ key: "__looseFiles", id: null, title: "Dateien", sub: `${loose.length}`, kind: "looseFiles", parentKey: docs.id, r: 48, canvasPosition: settings.canvasLooseFilesOffset, seed: 0.37 });
  return items;
}

/** Standard-Layout: Kinder auf einem Ring um den Eltern-Anker. */
export function defaultOffsets(items: SceneItem[]): Map<string, { x: number; y: number }> {
  const out = new Map<string, { x: number; y: number }>();
  const byParent = new Map<string, SceneItem[]>();
  for (const i of items) if (i.parentKey && !i.fixed) byParent.set(i.parentKey, [...(byParent.get(i.parentKey) ?? []), i]);
  const rootItem = items.find((i) => i.main);
  for (const [pk, kids] of byParent) {
    const parent = items.find((i) => i.key === pk)!;
    const n = kids.length;
    const isMain = parent === rootItem;
    kids.forEach((k, idx) => {
      const ring = parent.r + k.r + (isMain ? 60 + n * 7 : 56);
      const ang = -Math.PI / 2 + (idx * 2 * Math.PI) / n + (isMain ? 0.35 : 0.9);
      out.set(k.key, { x: Math.cos(ang) * ring * (isMain ? 1.35 : 1), y: Math.sin(ang) * ring * (isMain ? 0.9 : 1) });
    });
  }
  return out;
}
