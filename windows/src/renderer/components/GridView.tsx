import { bubbleMenu } from "../bubbleMenu";
import { api } from "../lib/bridge";
import { useApp } from "../store";
import { promptText, showMenu } from "../ui";

const diameter = (title: string) => Math.min(190, Math.max(108, 96 + Math.sqrt(title.length) * 11));

export function GridView({ id }: { id: string }) {
  const app = useApp();
  const node = app.node(id)!;
  const kids = app.children(id).slice().sort((a, b) => (a.kind === "file" ? 1 : 0) - (b.kind === "file" ? 1 : 0) || a.title.localeCompare(b.title, "de", { numeric: true }));
  const menu = (e: React.MouseEvent) => showMenu(e, [
    { label: "Neue Bubble (virtuell) …", onClick: async () => { const t = await promptText("Neue Bubble", "", "Name", "Anlegen"); if (t) await api.addBubble(id, t); } },
    { label: "Neue Bubble mit Ordner verknüpfen …", onClick: () => void api.addLinkedChild(id, "folder") },
    { label: "Neue Bubble mit Datei verknüpfen …", onClick: () => void api.addLinkedChild(id, "file") },
    { sep: true },
    { label: node.link ? "Jetzt synchronisieren" : "Mit Finder-Ordner verknüpfen …", onClick: () => (node.link ? void api.syncNode(id) : void api.linkFolder(id, true)) },
  ]);
  return (
    <div className="grid-view" onContextMenu={menu}>
      {kids.map((k) => {
        const d = diameter(k.title);
        return (
          <div key={k.id} className={`orb ${k.isMissing ? "missing" : ""}`} style={{ width: d, height: d }}
            onClick={(e) => { const r = (e.currentTarget as HTMLElement).getBoundingClientRect(); app.open(k.id, { x: ((r.left + r.width / 2) / innerWidth) * 100, y: ((r.top + r.height / 2) / innerHeight) * 100 }); }}
            onContextMenu={(e) => { e.stopPropagation(); showMenu(e, bubbleMenu(k, { toast: app.toast, open: () => app.open(k.id), children: app.children(k.id) })); }}>
            <div><div className="label" style={{ fontSize: d > 140 ? 15 : 13.5 }}>{k.title}</div>
              <div className="sub">{k.kind === "module" ? "Modul" : k.kind === "semester" ? "Semester" : k.kind === "file" ? "Datei" : k.link ? "Ordner" : "Bubble"}{k.isMissing ? " · fehlt" : ""}</div></div>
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
    </div>
  );
}
