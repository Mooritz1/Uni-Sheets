import { bubbleMenu } from "../bubbleMenu";
import { api } from "../lib/bridge";
import { useApp } from "../store";
import { promptText, showMenu } from "../ui";
import { Icon, nodeIcon, nodeTag } from "../icons";

// Durchmesser wächst in Stufen mit dem Titel, bis er ohne Wortumbruch mitten im Wort vollständig hineinpasst (wie GridOrbSizing auf macOS).
const STEPS = [112, 128, 144, 160, 176, 192, 212];
let ctx: CanvasRenderingContext2D | null = null;
function textWidth(t: string) { ctx ??= document.createElement("canvas").getContext("2d"); if (!ctx) return t.length * 7; ctx.font = '500 13px "Segoe UI Variable", "Segoe UI", system-ui, sans-serif'; return ctx.measureText(t).width; }
export function orbDiameter(title: string): number {
  for (const d of STEPS) {
    const w = d * 0.74;
    if (title.split(/\s+/).some((x) => textWidth(x) > w)) continue;
    // grobe Zeilenzahl: Text darf etwa die untere Hälfte füllen (wie macOS)
    const lines = Math.max(1, Math.ceil(textWidth(title) / w) + (title.includes(" ") ? 0 : 0));
    if (lines * 16.5 <= d * 0.46) return d;
  }
  return STEPS[STEPS.length - 1];
}



export function GridView({ id }: { id: string }) {
  const app = useApp();
  const node = app.node(id)!;
  const kids = app.children(id).slice().sort((a, b) => (a.kind === "file" ? 1 : 0) - (b.kind === "file" ? 1 : 0) || a.title.localeCompare(b.title, "de", { numeric: true }));
  const fullPath = node.link ? [node.link.rootPath, node.link.relativePath].filter(Boolean).join("\\").replace(/[\\/]+/g, "\\") : "";
  const settingsNode = Object.values(app.nodes).find((x) => x.kind === "settings");
  const menu = (e: React.MouseEvent) => showMenu(e, [
    { label: "Neue Bubble (virtuell) …", onClick: async () => { const t = await promptText("Neue Bubble", "", "Name", "Anlegen"); if (t) await api.addBubble(id, t); } },
    { label: "Neue Bubble mit Ordner verknüpfen …", onClick: () => void api.addLinkedChild(id, "folder") },
    { label: "Neue Bubble mit Datei verknüpfen …", onClick: () => void api.addLinkedChild(id, "file") },
    { sep: true },
    { label: node.link ? "Jetzt synchronisieren" : "Mit Finder-Ordner verknüpfen …", onClick: () => (node.link ? void api.syncNode(id) : void api.linkFolder(id, true)) },
  ]);
  return (
    <div className="grid-view" onContextMenu={menu}>
      <div className="grid-head"><h1>{node.title}</h1>{node.link && <div className="path" title={fullPath}>{fullPath}</div>}</div>
      {kids.map((k) => {
        const d = orbDiameter(k.title);
        return (
          <div key={k.id} className={`orb ${k.isMissing ? "missing" : ""}`} style={{ width: d, height: d }}
            onClick={(e) => { const r = (e.currentTarget as HTMLElement).getBoundingClientRect(); app.open(k.id, { x: ((r.left + r.width / 2) / innerWidth) * 100, y: ((r.top + r.height / 2) / innerHeight) * 100 }); }}
            onContextMenu={(e) => { e.stopPropagation(); showMenu(e, bubbleMenu(k, { toast: app.toast, open: () => app.open(k.id), children: app.children(k.id) })); }}>
            <Icon name={nodeIcon(k)} size={Math.round(d * 0.17)} weight={1.2} className="orb-icon" />
            <div className="label" style={{ width: d * 0.74 }}>{k.title}</div>
            <div className="sub">{nodeTag(k)}{k.isMissing ? " · fehlt" : ""}</div>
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
