import { api } from "./lib/bridge";
import type { BubbleNode } from "../core/types";
import { confirmDialog, promptText, type MenuItem } from "./ui";
import { confirmDetach } from "./lib/reset";
import { detachableRoots } from "../core/detach";
import { openOrganize } from "./components/Organize";
import { removeFromUniSheets, restoreItems, sortItems, tagItems } from "./lib/bubbleOps";

export function bubbleMenu(node: BubbleNode, o: { toast: (t: string, a?: { label: string; run: () => void }) => void; hidden?: BubbleNode[]; canvas?: boolean; open?: () => void; children?: BubbleNode[] }): MenuItem[] {
  const system = ["root", "timer", "documents", "settings", "flashcards"].includes(node.kind);
  const items: MenuItem[] = [];
  if (o.open) items.push({ label: "Öffnen", onClick: o.open }, { sep: true });
  if (node.kind !== "timer" && node.kind !== "settings" && node.kind !== "flashcards" && node.kind !== "file") {
    items.push(
      { label: "Neue Bubble (virtuell) …", onClick: async () => { const t = await promptText("Neue Bubble", "", "Name", "Anlegen"); if (t) await api.addBubble(node.id, t); } },
      { label: "Neue Bubble mit Ordner verknüpfen …", onClick: () => void api.addLinkedChild(node.id, "folder") },
      { label: "Neue Bubble mit Datei verknüpfen …", onClick: () => void api.addLinkedChild(node.id, "file") },
      ...(node.link?.target === "folder" ? [
        { label: "Neuen Ordner auf der Festplatte anlegen …", onClick: async () => { const t = await promptText("Neuer Ordner", "", `Name (wird in „${node.title}“ angelegt)`, "Anlegen"); if (t?.trim()) await api.createFolder(node.id, t, node.kind === "semester" ? "module" : "folder"); } },
        { label: "Dateien in diesen Ordner einspielen …", onClick: () => void api.importFiles(node.id).then((c) => c && o.toast(`${c} ${c === 1 ? "Datei" : "Dateien"} eingespielt`)) },
      ] : []),
      { label: "Organisieren / Struktur anlegen …", onClick: () => openOrganize(node.id) },
      { sep: true },
    );
  }
  if (!["timer", "settings", "root", "flashcards"].includes(node.kind)) {
    if (node.kind !== "file" && node.kind !== "module") items.push(...sortItems(node), ...restoreItems(o.hidden ?? []), { sep: true });
    items.push({ label: "Umbenennen …", onClick: async () => { const t = await promptText("Umbenennen", node.title, "Name", "Speichern"); if (t) await api.renameBubble(node.id, t); } });
    if (!system) items.push(
      { label: "Als Ordner markieren", onClick: () => void api.setBubbleKind(node.id, "folder"), disabled: node.kind === "folder" },
      { label: "Als Semester markieren", onClick: () => void api.setBubbleKind(node.id, "semester"), disabled: node.kind === "semester" },
      { label: "Als Modul markieren", onClick: () => void api.setBubbleKind(node.id, "module"), disabled: node.kind === "module" },
    );
    items.push({ sep: true });
    if (node.kind !== "file") items.push({ label: node.link ? "Ordner neu verknüpfen …" : "Mit Finder-Ordner verknüpfen …", onClick: () => void api.linkFolder(node.id, true) });
    if (node.kind === "file" || !node.link) items.push({ label: "Mit Datei verknüpfen …", onClick: () => void api.linkFile(node.id) });
    if (node.link) items.push(
      { label: "Im Explorer zeigen", onClick: () => void api.revealNode(node.id) },
      { label: "Jetzt synchronisieren", onClick: () => void api.syncNode(node.id), disabled: node.link.target !== "folder" },
    );
    if (node.kind === "documents") {
      if (detachableRoots(node, o.children ?? []).length) items.push({ label: "Uni-Ordner trennen …", onClick: () => void confirmDetach(node) });
    } else if (node.link) items.push({ label: "Verknüpfung lösen", onClick: () => void api.unlink(node.id) });
    if (node.kind === "module") items.push({ label: "Neu analysieren", onClick: () => { void api.analyze(node.id, true); o.toast("Analyse gestartet"); } });
    if (!system) {
      items.push({ sep: true });
      if (node.kind !== "file") items.push(
        node.showsOnCanvas === true || (node.showsOnCanvas === null && node.kind !== "module" && false)
          ? { label: "Vom Start-Canvas ausblenden", onClick: () => void api.setShowsOnCanvas(node.id, false) }
          : { label: "Auf dem Start-Canvas anzeigen", onClick: () => void api.setShowsOnCanvas(node.id, true) },
        { label: "Standardsichtbarkeit", onClick: () => void api.setShowsOnCanvas(node.id, null) },
      );
      items.push({ label: "Position zurücksetzen", onClick: () => void api.setCanvasPosition(node.id, null) });
      items.push(...tagItems(node));
      items.push({ sep: true }, { label: "Nur diese Bubble in dieser Ebene zeigen", onClick: async () => {
        const ids = await api.showOnlyBubble(node.id);
        if (ids.length) o.toast(`${ids.length} andere Bubbles ausgeblendet`, { label: "Rückgängig", run: () => ids.forEach((i) => void api.restoreBubble(i)) });
      } });
      items.push({ sep: true }, { label: "Aus Uni-Sheets entfernen …", onClick: () => void removeFromUniSheets(node, o.toast) });
      if (!node.link) items.push({ label: "Endgültig löschen …", onClick: async () => { if (await confirmDialog("Bubble endgültig löschen?", `„${node.title}“ und alle Unterbubbles werden gelöscht (nicht wiederholbar). Dateien im Ordner bleiben unberührt.`, "Löschen", true)) await api.removeBubble(node.id); } });
    } else if (node.kind === "documents") items.push({ label: "Position zurücksetzen", onClick: () => void api.setCanvasPosition(node.id, null) });
  }
  if (node.kind === "flashcards") items.push({ sep: true }, { label: "Lernkarten-Bubble entfernen", onClick: () => void api.setFlashcardsEnabled(false) });
  return items;
}
