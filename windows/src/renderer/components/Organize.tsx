import { useEffect, useState } from "react";
import { api } from "../lib/bridge";
import { useApp } from "../store";
import { parseOutline, planKinds } from "../../core/structure";
import { promptText } from "../ui";
import type { BubbleNode } from "../../core/types";

let openFn: (id: string) => void = () => {};
/** Öffnet die Organisations-Ansicht (Struktur, Arten, Sichtbarkeit, neue Ordner, Entwurf) für eine Bubble. */
export const openOrganize = (id: string) => openFn(id);

const KIND_LABEL: Record<string, string> = { folder: "Ordner", semester: "Semester", module: "Modul" };
const EXAMPLE = "Inhalt\n  1. Semester\n    Mathematik\n    Physik\n  2. Semester\nPraxissemester\n  Mercedes\nSonstiges";

export function OrganizeHost() {
  const app = useApp();
  const [rootID, setRootID] = useState<string | null>(null);
  const [open, setOpen] = useState<Set<string>>(new Set());
  const [draft, setDraft] = useState("");
  const [target, setTarget] = useState<string | null>(null);
  useEffect(() => { openFn = (id) => { setRootID(id); setTarget(null); setOpen(new Set([id])); }; }, []);
  const root = rootID ? app.nodes[rootID] : undefined;
  useEffect(() => { if (rootID && !app.nodes[rootID]) setRootID(null); }, [app.nodes, rootID]);
  if (!root) return null;

  const isSystem = (n: BubbleNode) => ["root", "timer", "documents", "settings", "flashcards"].includes(n.kind);
  const linked = (n: BubbleNode) => n.link?.target === "folder";
  const kids = (id: string) => app.children(id).filter((c) => c.kind !== "file" && !isSystem(c));
  const targets: BubbleNode[] = [];
  const collect = (n: BubbleNode, depth: number) => { if (linked(n) && n.kind !== "module") targets.push(n); for (const c of kids(n.id)) if (depth < 6) collect(c, depth + 1); };
  collect(root, 0);
  const targetNode = (target && app.nodes[target]) || targets[0];
  const parsed = parseOutline(draft);
  const kinds = planKinds(parsed.nodes);

  const row = (n: BubbleNode, depth: number): React.ReactNode => {
    const cs = kids(n.id), isOpen = open.has(n.id);
    return (
      <div key={n.id}>
        <div className="org-row" style={{ paddingLeft: 8 + depth * 18, opacity: n.isHidden ? 0.5 : 1 }}>
          <span className="org-arrow" onClick={() => setOpen((s) => { const x = new Set(s); x.has(n.id) ? x.delete(n.id) : x.add(n.id); return x; })}>{cs.length ? (isOpen ? "▾" : "▸") : ""}</span>
          <span className="org-name" title={n.link ? "Mit Ordner verknüpft" : "Virtuelle Bubble (kein Ordner)"}>{n.title}{n.isMissing ? " (fehlt)" : ""}</span>
          {!isSystem(n) ? (
            <select value={n.kind} onChange={(e) => void api.setBubbleKind(n.id, e.target.value as BubbleNode["kind"])} title="Art der Bubble">
              {Object.entries(KIND_LABEL).map(([k, l]) => <option key={k} value={k}>{l}</option>)}
            </select>
          ) : <span className="muted small" style={{ width: 86 }}>{n.kind === "documents" ? "Haupt-Bubble" : ""}</span>}
          {!isSystem(n) && (
            <select value={n.showsOnCanvas === true ? "yes" : n.showsOnCanvas === false ? "no" : "auto"} title="Auf dem Start-Canvas zeigen"
              onChange={(e) => void api.setShowsOnCanvas(n.id, e.target.value === "yes" ? true : e.target.value === "no" ? false : null)}>
              <option value="auto">Canvas: Standard</option><option value="yes">Canvas: zeigen</option><option value="no">Canvas: nicht zeigen</option>
            </select>
          )}
          {!isSystem(n) && <label className="small" title="Entfernt: in Uni-Sheets ausgeblendet, Dateien bleiben"><input type="checkbox" checked={!n.isHidden} onChange={(e) => void (e.target.checked ? api.restoreBubble(n.id) : api.hideBubble(n.id))} /> sichtbar</label>}
          {n.kind !== "module" && <button className="btn small" title="Neuer Ordner" onClick={async () => {
            const name = await promptText("Neuer Ordner", "", `Name (wird in „${n.title}“ angelegt)`, "Anlegen");
            if (!name?.trim()) return;
            if (linked(n)) { const id = await api.createFolder(n.id, name, n.kind === "semester" ? "module" : "folder"); if (id) setOpen((s) => new Set(s).add(n.id)); }
            else await api.addBubble(n.id, name);
          }}>+ Ordner</button>}
          {linked(n) && <button className="btn small" title="Dateien in diesen Ordner kopieren" onClick={() => void api.importFiles(n.id).then((c) => c && app.toast(`${c} ${c === 1 ? "Datei" : "Dateien"} eingespielt`))}>Dateien …</button>}
        </div>
        {isOpen && cs.map((c) => row(c, depth + 1))}
      </div>
    );
  };

  return (
    <div className="modal-back" onMouseDown={() => setRootID(null)}>
      <div className="modal glass-card org" style={{ background: "var(--glass-strong)" }} onMouseDown={(e) => e.stopPropagation()}>
        <h3>Organisieren: {root.title}</h3>
        <div className="muted small">Hier legst du grob fest, was ein Ordner ist (Semester, Modul, Ordner), was auf dem Start-Canvas erscheint und was ausgeblendet bleibt. Die App richtet Erkennung und Anzeige danach aus; Änderungen gelten sofort und bleiben bei jedem Scan erhalten. Dateien auf der Festplatte werden nie verschoben oder gelöscht.</div>
        <div className="org-tree">{row(root, 0)}</div>
        <h4 style={{ margin: "6px 0 0" }}>Struktur von null anlegen</h4>
        <div className="muted small">Eine eingerückte Liste schreiben, die App legt die Ordner auf der Festplatte und die Bubbles in dieser Reihenfolge an. Am Zeilenende optional „(Semester)“, „(Modul)“ oder „(Ordner)“. Bestehende Ordner bleiben unberührt.</div>
        <div style={{ display: "flex", gap: 10, alignItems: "center", flexWrap: "wrap" }}>
          <span className="small">Anlegen in</span>
          <select value={targetNode?.id ?? ""} onChange={(e) => setTarget(e.target.value)} disabled={!targets.length}>
            {targets.map((t) => <option key={t.id} value={t.id}>{t.title}</option>)}
          </select>
          {!targets.length && <span className="small muted">Zuerst eine Bubble mit einem Ordner verknüpfen.</span>}
        </div>
        <textarea rows={7} value={draft} placeholder={EXAMPLE} onChange={(e) => setDraft(e.target.value)} style={{ fontFamily: "ui-monospace, Consolas, monospace", fontSize: 12.5 }} />
        {!!parsed.nodes.length && <div className="small muted">Vorschau: {parsed.nodes.map((n, i) => `${"  ".repeat(n.depth)}${n.name} · ${KIND_LABEL[kinds[i]]}`).slice(0, 6).join("  |  ")}{parsed.nodes.length > 6 ? ` … (${parsed.nodes.length} Ordner)` : ""}</div>}
        <div className="row">
          <button className="btn" onClick={() => setDraft(EXAMPLE)}>Beispiel einfügen</button>
          <button className="btn" onClick={() => setRootID(null)}>Schließen</button>
          <button className="btn primary" disabled={!parsed.nodes.length || !targetNode} onClick={async () => {
            if (!targetNode) return;
            const r = await api.createStructure(targetNode.id, draft);
            if (r) { app.toast(`${r.created} Ordner angelegt${r.existing ? `, ${r.existing} gab es schon` : ""}`); setDraft(""); setOpen((s) => new Set(s).add(targetNode.id)); }
          }}>Struktur anlegen</button>
        </div>
      </div>
    </div>
  );
}
