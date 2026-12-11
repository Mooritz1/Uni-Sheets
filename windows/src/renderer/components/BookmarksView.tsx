import { useMemo, useState } from "react";
import { collect, docOf, type CollectionItem, type CollectionKind } from "../../core/annotations";
import type { ModuleIndex } from "../../core/types";
import { displayTitle } from "../../core/outline";
import type { AnnotationsHandle } from "../lib/useAnnotations";
import { confirmDialog, promptText, showMenu } from "../ui";
import { api } from "../lib/bridge";

const ICON: Record<CollectionKind, string> = { bookmark: "🔖", highlight: "🖍", comment: "💬", handnote: "📎" };
const LABEL: Record<CollectionKind | "all", string> = { all: "Alle", bookmark: "Lesezeichen", highlight: "Markierungen", comment: "Kommentare", handnote: "Mitschriften" };

/** Lesezeichen-Tab: alle Lesezeichen, Markierungen, Kommentare und Mitschriften eines Moduls an einem Ort. */
export function BookmarksView({ moduleID, index, annotations, onOpen }: {
  moduleID: string; index: ModuleIndex | null; annotations: AnnotationsHandle; onOpen: (path: string, page: number, handID?: string) => void;
}) {
  const [filter, setFilter] = useState<CollectionKind | "all">("all");
  const ann = annotations;
  const order = useMemo(() => index?.documents.map((d) => d.relativePath), [index]);
  const titleOf = (path: string) => { const d = index?.documents.find((x) => x.relativePath === path); return d ? displayTitle(d) : path.split("/").pop() ?? path; };
  const items = useMemo(() => collect(ann.ann, order), [ann.ann, order]);
  const counts = useMemo(() => { const c: Record<string, number> = { all: items.length }; for (const i of items) c[i.kind] = (c[i.kind] ?? 0) + 1; return c; }, [items]);
  const shown = items.filter((i) => filter === "all" || i.kind === filter);
  const groups = useMemo(() => { const m = new Map<string, CollectionItem[]>(); for (const i of shown) m.set(i.documentPath, [...(m.get(i.documentPath) ?? []), i]); return [...m.entries()]; }, [shown]);

  const remove = async (i: CollectionItem) => {
    if (i.kind === "handnote") {
      const h = docOf(ann.ann, i.documentPath).handnotes.find((x) => x.id === i.id); if (!h) return;
      if (!(await confirmDialog("Mitschrift entfernen?", `„${h.title}“ wird aus Uni-Sheets entfernt.`, "Entfernen", true))) return;
      ann.change(i.documentPath, (d) => ({ ...d, handnotes: d.handnotes.filter((x) => x.id !== i.id) }), false);
      void api.deleteHandnoteFile(moduleID, h.fileName); return;
    }
    ann.change(i.documentPath, (d) => ({ ...d,
      bookmarks: d.bookmarks.filter((x) => x.id !== i.id), marks: d.marks.filter((x) => x.id !== i.id), comments: d.comments.filter((x) => x.id !== i.id) }));
  };
  const rename = async (i: CollectionItem) => {
    const v = await promptText(i.kind === "comment" ? "Kommentar bearbeiten" : "Umbenennen", i.title, "Text", "Speichern");
    if (!v?.trim()) return;
    ann.change(i.documentPath, (d) => ({ ...d,
      bookmarks: d.bookmarks.map((x) => (x.id === i.id ? { ...x, title: v.trim() } : x)),
      comments: d.comments.map((x) => (x.id === i.id ? { ...x, text: v.trim() } : x)),
      handnotes: d.handnotes.map((x) => (x.id === i.id ? { ...x, title: v.trim() } : x)) }), false);
  };

  return (
    <div className="glass-card" style={{ flex: 1, minHeight: 0, display: "flex", flexDirection: "column" }}>
      <div className="bm-chips">
        {(["all", "bookmark", "highlight", "comment", "handnote"] as const).map((k) => (
          <button key={k} className={`chip btn-chip ${filter === k ? "on" : ""}`} onClick={() => setFilter(k)}>{LABEL[k]} · {counts[k] ?? 0}</button>
        ))}
      </div>
      <div className="bm-list">
        {!items.length && (
          <div className="muted" style={{ textAlign: "center", padding: 40, lineHeight: 1.6 }}>
            Noch nichts markiert.<br />Setze in den Unterlagen Lesezeichen (🔖), markiere Text, schreibe Kommentare oder verknüpfe Mitschriften (📎) – alles erscheint hier.
          </div>
        )}
        {groups.map(([path, list]) => (
          <div key={path}>
            <div className="bm-doc">{titleOf(path)}</div>
            {list.map((i) => (
              <div key={`${i.kind}-${i.id}`} className="bm-item" onClick={() => onOpen(i.documentPath, i.pageIndex, i.kind === "handnote" ? i.id : undefined)}
                onContextMenu={(e) => showMenu(e, [
                  { label: "Öffnen", onClick: () => onOpen(i.documentPath, i.pageIndex, i.kind === "handnote" ? i.id : undefined) },
                  ...(i.kind !== "highlight" ? [{ label: i.kind === "comment" ? "Bearbeiten …" : "Umbenennen …", onClick: () => void rename(i) }] : []),
                  { label: "Entfernen", onClick: () => void remove(i) },
                ])}>
                <span className="ic" style={{ color: i.color ? `var(--mark-${i.color}, inherit)` : undefined }}>{ICON[i.kind]}</span>
                <span className="tx">{i.title}</span>
                <span className="pg-n">S. {i.pageIndex + 1}</span>
                <button className="icon-btn" title="Entfernen" onClick={(e) => { e.stopPropagation(); void remove(i); }}>✕</button>
              </div>
            ))}
          </div>
        ))}
      </div>
    </div>
  );
}
