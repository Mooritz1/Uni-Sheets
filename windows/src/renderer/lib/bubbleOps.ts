import { SORT_MODES, tagLabel } from "../../core/graph";
import type { BubbleNode } from "../../core/types";
import { api } from "./bridge";
import { confirmWithOptOut, promptText, type MenuItem } from "../ui";

/** Wird vom Store mit den Einstellungen gefüllt (Menüs brauchen sie ohne Prop-Durchreichen). */
export const bubbleOpsConfig = { confirmRemoval: true };

/** „Aus Uni-Sheets entfernen“: ausblenden mit Rückfrage (abschaltbar), wiederholbar per Rechtsklick ins Leere. */
export async function removeFromUniSheets(node: BubbleNode, toast: (t: string, a?: { label: string; run: () => void }) => void) {
  if (bubbleOpsConfig.confirmRemoval) {
    const r = await confirmWithOptOut("Aus Uni-Sheets entfernen?",
      `„${node.title}“ wird in Uni-Sheets ausgeblendet. Die Datei bzw. der Ordner auf der Platte bleibt unberührt, Analysen und Notizen bleiben erhalten. Per Rechtsklick auf freie Fläche lässt sich die Bubble wieder holen.`,
      "Entfernen");
    if (!r.ok) return;
    if (r.optOut) await api.updateSettings({ confirmBubbleRemoval: false });
  }
  await api.hideBubble(node.id);
  toast(`„${node.title}“ entfernt`, { label: "Rückgängig", run: () => void api.restoreBubble(node.id) });
}

/** Menüpunkte für die Sortierung der Unter-Bubbles einer Ebene. */
export function sortItems(node: BubbleNode): MenuItem[] {
  const cur = node.sortMode ?? "name";
  return SORT_MODES.map((m) => ({ label: `${cur === m.id ? "✓ " : "   "}Sortieren: ${m.label}`, onClick: () => void api.setSortMode(node.id, m.id) }));
}

/** Menüpunkte „Entfernte Bubbles wiederholen“ für eine Ebene. */
export function restoreItems(hidden: BubbleNode[]): MenuItem[] {
  if (!hidden.length) return [];
  return [
    { sep: true },
    ...hidden.slice(0, 12).map((h) => ({ label: `Wiederholen: ${h.title}`, onClick: () => void api.restoreBubble(h.id) })),
    ...(hidden.length > 1 ? [{ label: `Alle ${hidden.length} entfernten Bubbles wiederholen`, onClick: () => hidden.forEach((h) => void api.restoreBubble(h.id)) }] : []),
  ];
}

/** Tag-Menüpunkte (automatisch / kein Tag / eigener Text). */
export function tagItems(node: BubbleNode): MenuItem[] {
  return [
    { sep: true },
    { label: `Tag automatisch (${tagLabel({ ...node, tag: undefined }) || "keiner"})`, onClick: () => void api.setBubbleTag(node.id, undefined), disabled: node.tag === undefined },
    { label: "Tag ausblenden", onClick: () => void api.setBubbleTag(node.id, ""), disabled: node.tag === "" },
    { label: "Eigener Tag …", onClick: async () => { const t = await promptText("Tag unter dem Namen", node.tag ?? "", "Tag", "Speichern"); if (t !== null) await api.setBubbleTag(node.id, t); } },
  ];
}
