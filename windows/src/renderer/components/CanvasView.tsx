import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { bubbleMenu } from "../bubbleMenu";
import { api } from "../lib/bridge";
import { type Body, curve, idleOffset, step } from "../lib/physics";
import { buildScene, defaultOffsets, type SceneItem } from "../lib/scene";
import { useApp } from "../store";
import { promptText, showMenu } from "../ui";

export function CanvasView() {
  const app = useApp();
  const wrap = useRef<HTMLDivElement>(null);
  const [size, setSize] = useState({ w: 1000, h: 700 });
  const bodies = useRef(new Map<string, Body>());
  const els = useRef(new Map<string, HTMLDivElement>());
  const linkEls = useRef(new Map<string, SVGPathElement>());
  const [LooseOpen, setLooseOpen] = useState(false);
  const drag = useRef<{ key: string; dx: number; dy: number; sx: number; sy: number; moved: boolean } | null>(null);
  const awake = useRef(true);

  const items = useMemo(() => buildScene(app.nodes, app.rootID, app.settings), [app.nodes, app.rootID, app.settings.canvasShowsLooseFiles, app.settings.canvasLooseFilesOffset]); // eslint-disable-line
  const defaults = useMemo(() => defaultOffsets(items), [items]);

  useEffect(() => {
    const ro = new ResizeObserver(([e]) => setSize({ w: e.contentRect.width, h: e.contentRect.height }));
    if (wrap.current) ro.observe(wrap.current);
    return () => ro.disconnect();
  }, []);

  // Körper abgleichen (Positionen bleiben, neue Körper starten am Anker)
  useEffect(() => {
    const map = bodies.current;
    const keep = new Set(items.map((i) => i.key));
    for (const k of [...map.keys()]) if (!keep.has(k)) map.delete(k);
    const mainItem = items.find((i) => i.main);
    const mainPos = mainItem ? mainItem.canvasPosition ?? { x: 0.5, y: 0.5 } : { x: 0.5, y: 0.5 };
    const anchorOf = (i: SceneItem): { x: number; y: number } => {
      if (i.fixed) return { x: i.fixed.x >= 0 ? i.fixed.x : size.w + i.fixed.x, y: i.fixed.y >= 0 ? i.fixed.y : size.h + i.fixed.y };
      if (i.main) return { x: mainPos.x * size.w, y: mainPos.y * size.h - 10 };
      return { x: 0, y: 0 };
    };
    for (const i of items) {
      let b = map.get(i.key);
      const off = i.canvasPosition ?? defaults.get(i.key) ?? { x: 0, y: 0 };
      const a = anchorOf(i);
      if (!b) {
        const par = i.parentKey ? map.get(i.parentKey) : undefined;
        b = { id: i.key, x: par ? par.x + off.x * 0.4 : a.x, y: par ? par.y + off.y * 0.4 : a.y, vx: 0, vy: 0, r: i.r, ax: a.x, ay: a.y, seed: i.seed };
        map.set(i.key, b);
      }
      b.r = i.r; b.seed = i.seed;
      if (i.parentKey && !i.fixed) { b.parent = i.parentKey; b.ox = off.x; b.oy = off.y; } else { b.parent = undefined; b.ax = a.x; b.ay = a.y; }
    }
    awake.current = true;
  }, [items, defaults, size]);

  // Animations-Schleife
  useEffect(() => {
    let raf = 0, last = performance.now();
    const loop = (now: number) => {
      const dt = Math.min(0.033, (now - last) / 1000); last = now;
      const list = [...bodies.current.values()];
      if (awake.current) awake.current = step(list, dt) ;
      const t = now / 1000, idle = app.settings.canvasIdleMotion && !app.settings.reduceMotion;
      const pos = new Map<string, { x: number; y: number }>();
      for (const b of list) {
        const o = idle && !b.held ? idleOffset(b.seed, t, b.r > 80 ? 3 : 5) : { x: 0, y: 0 };
        const p = { x: b.x + o.x, y: b.y + o.y };
        pos.set(b.id, p);
        const el = els.current.get(b.id);
        if (el) { el.style.left = `${p.x}px`; el.style.top = `${p.y}px`; }
      }
      for (const i of items) {
        if (!i.parentKey) continue;
        const a = pos.get(i.parentKey), c = pos.get(i.key), path = linkEls.current.get(i.key);
        if (a && c && path) path.setAttribute("d", curve(a, c, idle ? t : 0, i.seed));
      }
      raf = requestAnimationFrame(loop);
    };
    raf = requestAnimationFrame(loop);
    return () => cancelAnimationFrame(raf);
  }, [items, app.settings.canvasIdleMotion, app.settings.reduceMotion]);

  const persist = useCallback((key: string) => {
    const b = bodies.current.get(key), item = items.find((i) => i.key === key);
    if (!b || !item) return;
    if (item.fixed) return;
    if (item.main) { void api.setCanvasPosition(item.id!, { x: b.x / size.w, y: (b.y + 10) / size.h }); b.ax = b.x; b.ay = b.y; return; }
    const par = item.parentKey ? bodies.current.get(item.parentKey) : undefined;
    if (!par) return;
    const off = { x: b.x - par.x, y: b.y - par.y };
    b.ox = off.x; b.oy = off.y;
    void api.setCanvasPosition(item.id ?? "__looseFiles", off);
  }, [items, size]);

  const onDown = (e: React.PointerEvent, item: SceneItem) => {
    if (e.button !== 0) return;
    const b = bodies.current.get(item.key)!;
    (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
    const rect = wrap.current!.getBoundingClientRect();
    drag.current = { key: item.key, dx: e.clientX - rect.left - b.x, dy: e.clientY - rect.top - b.y, sx: e.clientX, sy: e.clientY, moved: false };
  };
  const onMove = (e: React.PointerEvent) => {
    const d = drag.current; if (!d) return;
    if (!d.moved && Math.hypot(e.clientX - d.sx, e.clientY - d.sy) < 5) return;
    d.moved = true;
    const b = bodies.current.get(d.key)!, rect = wrap.current!.getBoundingClientRect();
    b.held = true;
    b.x = Math.min(size.w - b.r, Math.max(b.r, e.clientX - rect.left - d.dx));
    b.y = Math.min(size.h - b.r, Math.max(b.r + 56, e.clientY - rect.top - d.dy));
    awake.current = true;
  };
  const onUp = (e: React.PointerEvent, item: SceneItem) => {
    const d = drag.current; drag.current = null;
    if (!d) return;
    const b = bodies.current.get(d.key)!;
    b.held = false;
    if (d.moved) { persist(d.key); awake.current = true; return; }
    const rect = wrap.current!.getBoundingClientRect();
    const origin = { x: ((e.clientX - rect.left) / rect.width) * 100, y: ((e.clientY - rect.top) / rect.height) * 100 };
    if (item.kind === "looseFiles") { setLooseOpen((v) => !v); return; }
    if (item.id) app.open(item.id, origin);
  };

  const onBgMenu = (e: React.MouseEvent) => {
    const docs = items.find((i) => i.main);
    if (!docs?.id) return;
    const node = app.node(docs.id)!;
    showMenu(e, [
      { label: "Neue Bubble (virtuell) …", onClick: async () => { const t = await promptText("Neue Bubble", "", "Name", "Anlegen"); if (t) await api.addBubble(node.id, t); } },
      { label: "Neue Bubble mit Ordner verknüpfen …", onClick: () => void api.addLinkedChild(node.id, "folder") },
      { sep: true },
      { label: node.link ? "Uni-Ordner wechseln …" : "Uni-Ordner verknüpfen …", onClick: () => void api.linkFolder(node.id, true) },
    ]);
  };

  const docs = items.find((i) => i.main);
  const docsNode = docs?.id ? app.node(docs.id) : undefined;
  const looseFiles = docsNode ? app.children(docsNode.id).filter((n) => n.kind === "file") : [];

  return (
    <div className="canvas" ref={wrap} onContextMenu={onBgMenu}>
      <svg className="links">{items.filter((i) => i.parentKey).map((i) => <path key={i.key} ref={(el) => { if (el) linkEls.current.set(i.key, el); else linkEls.current.delete(i.key); }} />)}</svg>
      {items.map((i) => {
        const n = i.id ? app.node(i.id) : undefined;
        return (
          <div key={i.key} ref={(el) => { if (el) els.current.set(i.key, el); else els.current.delete(i.key); }}
            className={`bubble ${i.main ? "main" : ""} ${i.missing ? "missing" : ""} ${drag.current?.key === i.key ? "dragging" : ""}`}
            style={{ width: i.r * 2, height: i.r * 2, fontSize: i.main ? 18 : i.kind === "settings" ? 10.5 : i.r < 45 ? 12 : 14, padding: i.kind === "settings" ? 4 : undefined }}
            onPointerDown={(e) => onDown(e, i)} onPointerMove={onMove} onPointerUp={(e) => onUp(e, i)}
            onContextMenu={(e) => { e.stopPropagation(); if (n) showMenu(e, bubbleMenu(n, { toast: app.toast, open: () => app.open(n.id) })); }}>
            <div className="label">{i.kind === "timer" ? "⏱ Timer" : i.kind === "settings" ? "⚙ Einstellungen" : i.title}</div>
            {i.sub && <div className="sub">{i.sub}</div>}
            {app.scanning.includes(i.id ?? "") && <div className="sub">synchronisiert …</div>}
          </div>
        );
      })}
      {!docsNode?.link && (
        <div style={{ position: "absolute", left: "50%", bottom: 36, transform: "translateX(-50%)", textAlign: "center" }} className="muted">
          <div style={{ marginBottom: 10 }}>Verknüpfe deinen Uni-Ordner, um die Bubbles zu füllen.</div>
          <button className="btn primary" onClick={() => docsNode && void api.linkFolder(docsNode.id, true)}>Uni-Ordner verknüpfen …</button>
        </div>
      )}
      {LooseOpen && (
        <div className="glass-card" style={{ position: "absolute", right: 24, top: 80, width: 300, maxHeight: "60%", overflow: "auto", padding: 10, zIndex: 8 }}>
          <div style={{ fontWeight: 600, padding: "4px 8px" }}>Lose Dateien</div>
          {looseFiles.map((f) => <div key={f.id} className="row-item" onClick={() => app.open(f.id)}>{f.title}</div>)}
        </div>
      )}
    </div>
  );
}
