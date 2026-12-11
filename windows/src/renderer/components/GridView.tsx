import { useState } from "react";
import { BubbleGraph, tagLabel } from "../../core/graph";
import { bubbleMenu } from "../bubbleMenu";
import { api } from "../lib/bridge";
import { restoreItems, sortItems } from "../lib/bubbleOps";
import { useApp } from "../store";
import { promptText, showMenu } from "../ui";
import { Icon, nodeIcon } from "../icons";

/** Alle Bubbles einer Ebene sind gleich groß (Moritz, 2026-12-09). */
const DIAMETER = 150;
type Zone = "before" | "after" | "into";

export function GridView({ id }: { id: string }) {
  const app = useApp();
  const node = app.node(id)!;
  const kids = app.sortedChildren(id);
  const hidden = app.hiddenChildren(id);
  const [drag, setDrag] = useState<string | null>(null);
  const [over, setOver] = useState<{ id: string; zone: Zone } | null>(null);
  const graph = () => Object.assign(new BubbleGraph(), { nodes: app.nodes, rootID: app.rootID });
  const zoneOf = (e: React.DragEvent, target: string): Zone | null => {
    if (!drag || drag === target) return null;
    const r = (e.currentTarget as HTMLElement).getBoundingClientRect();
    const x = (e.clientX - r.left) / r.width;
    if (graph().canDropInto(drag, target) && x >= 0.28 && x <= 0.72) return "into";
    return x < 0.5 ? "before" : "after";
  };
  const drop = async (e: React.DragEvent, target: string) => {
    e.preventDefault();
    const z = over?.id === target ? over.zone : null;
    const dragged = drag;
    setDrag(null); setOver(null);
    if (!dragged || !z) return;
    if (z === "into") {
      if (await api.moveBubble(dragged, target)) app.toast(`„${app.node(dragged)?.title}“ nach „${app.node(target)?.title}“ verschoben`);
    } else await api.reorderBubble(dragged, target, z === "after");
  };
  const fullPath = node.link ? [node.link.rootPath, node.link.relativePath].filter(Boolean).join("\\").replace(/[\\/]+/g, "\\") : "";
  const settingsNode = Object.values(app.nodes).find((x) => x.kind === "settings");
  const menu = (e: React.MouseEvent) => showMenu(e, [
    { label: "Neue Bubble (virtuell) …", onClick: async () => { const t = await promptText("Neue Bubble", "", "Name", "Anlegen"); if (t) await api.addBubble(id, t); } },
    { label: "Neue Bubble mit Ordner verknüpfen …", onClick: () => void api.addLinkedChild(id, "folder") },
    { label: "Neue Bubble mit Datei verknüpfen …", onClick: () => void api.addLinkedChild(id, "file") },
    { sep: true },
    ...sortItems(node),
    ...restoreItems(hidden),
    { sep: true },
    { label: node.link ? "Jetzt synchronisieren" : "Mit Finder-Ordner verknüpfen …", onClick: () => (node.link ? void api.syncNode(id) : void api.linkFolder(id, true)) },
  ]);
  return (
    <div className="grid-view" onContextMenu={menu}>
      <div className="grid-head"><h1>{node.title}</h1>{node.link && <div className="path" title={fullPath}>{fullPath}</div>}</div>
      {kids.map((k) => {
        const d = DIAMETER;
        const tag = tagLabel(k);
        const zone = over?.id === k.id ? over.zone : null;
        return (
          <div key={k.id} className={`orb ${k.isMissing ? "missing" : ""} ${drag === k.id ? "dragging" : ""} ${zone ? `drop-${zone}` : ""}`} style={{ width: d, height: d }}
            draggable onDragStart={(e) => { setDrag(k.id); e.dataTransfer.setData("text/x-unisheets-bubble", k.id); e.dataTransfer.effectAllowed = "move"; }}
            onDragEnd={() => { setDrag(null); setOver(null); }}
            onDragOver={(e) => { const z = zoneOf(e, k.id); if (z) { e.preventDefault(); if (over?.id !== k.id || over.zone !== z) setOver({ id: k.id, zone: z }); } }}
            onDragLeave={() => setOver((o) => (o?.id === k.id ? null : o))}
            onDrop={(e) => void drop(e, k.id)}
            onClick={(e) => { const r = (e.currentTarget as HTMLElement).getBoundingClientRect(); app.open(k.id, { x: ((r.left + r.width / 2) / innerWidth) * 100, y: ((r.top + r.height / 2) / innerHeight) * 100 }); }}
            onContextMenu={(e) => { e.stopPropagation(); showMenu(e, bubbleMenu(k, { toast: app.toast, open: () => app.open(k.id), children: app.children(k.id), hidden: app.hiddenChildren(k.id) })); }}>
            <Icon name={nodeIcon(k)} size={Math.round(d * 0.17)} weight={1.2} className="orb-icon" />
            <div className="label" style={{ width: d * 0.74 }}>{k.title}</div>
            {(tag || k.isMissing) && <div className="sub">{tag}{k.isMissing ? `${tag ? " · " : ""}fehlt` : ""}</div>}
          </div>
        );
      })}
      {!kids.length && (
        <div className="empty"><div>
          <div style={{ fontSize: 18, fontWeight: 600 }}>{node.title}</div>
          <div>{node.link ? "Dieser Ordner enthält noch nichts Lesbares." : "Noch leer. Verknüpfe einen Ordner oder lege per Rechtsklick eine Bubble an."}</div>
          <button className="btn primary" onClick={() => (node.link ? void api.syncNode(id) : void api.linkFolder(id, true))}>{node.link ? "Neu einlesen" : "Ordner verknüpfen …"}</button>
        </div></div>
      )}
      {settingsNode && node.kind !== "settings" && (
        <button className="pill settings-pill" onClick={(e) => { e.stopPropagation(); app.open(settingsNode.id); }} onContextMenu={(e) => e.stopPropagation()}><Icon name="gear" size={15} />{settingsNode.title}</button>
      )}
    </div>
  );
}
