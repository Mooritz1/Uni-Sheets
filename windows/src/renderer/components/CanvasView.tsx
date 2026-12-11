import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { bubbleMenu } from "../bubbleMenu";
import { api } from "../lib/bridge";
import { type Body, curve, idleOffset, step } from "../lib/physics";
import { buildScene, defaultMainPosition, defaultOffsets, MIN_TOP, type SceneItem } from "../lib/scene";
import { Icon, nodeIcon } from "../icons";
import { fitView, IDENTITY, restoreView, storeView, toWorld, type View, ZOOM_STEP, zoomAt } from "../lib/viewport";
import { useApp } from "../store";
import { format, phaseMs } from "../lib/timer";
import { promptText, showMenu } from "../ui";
import { confirmDetach } from "../lib/reset";
import { detachableRoots } from "../../core/detach";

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
  // Zoom/Verschieben: Ansicht als State (Rendering) und Ref (Ereignis-Handler ohne veraltete Closures).
  const [view, setViewState] = useState<View>(IDENTITY);
  const viewRef = useRef<View>(IDENTITY);
  const restored = useRef(false);
  const saveTimer = useRef<number | null>(null);
  const pan = useRef<{ sx: number; sy: number; px: number; py: number } | null>(null);
  const [panning, setPanning] = useState(false);

  const items = useMemo(() => buildScene(app.nodes, app.rootID, app.settings), [app.nodes, app.rootID, app.settings.canvasShowsLooseFiles, app.settings.canvasLooseFilesOffset]); // eslint-disable-line
  const fixedKeys = useRef(new Set<string>());
  fixedKeys.current = new Set(items.filter((i) => i.fixed).map((i) => i.key));

  useEffect(() => {
    const ro = new ResizeObserver(([e]) => setSize({ w: e.contentRect.width, h: e.contentRect.height }));
    if (wrap.current) ro.observe(wrap.current);
    return () => ro.disconnect();
  }, []);

  const setView = useCallback((v: View, persist = true) => {
    viewRef.current = v; setViewState(v);
    if (!persist) return;
    if (saveTimer.current) window.clearTimeout(saveTimer.current);
    saveTimer.current = window.setTimeout(() => app.updateSettings({ canvasView: storeView(viewRef.current, sizeRef.current) }), 400);
  }, []); // eslint-disable-line
  const sizeRef = useRef(size);
  sizeRef.current = size;
  // Gespeicherte Ansicht einmal wiederherstellen, sobald die echte Fenstergröße bekannt ist.
  useEffect(() => {
    if (restored.current || !wrap.current || wrap.current.clientWidth === 0) return;
    restored.current = true;
    setView(restoreView(app.settings.canvasView, size), false);
  }, [size]); // eslint-disable-line
  useEffect(() => () => { if (saveTimer.current) window.clearTimeout(saveTimer.current); }, []);

  const zoomBy = useCallback((factor: number, at?: { x: number; y: number }) => {
    const s = sizeRef.current;
    setView(zoomAt(viewRef.current, factor, at ?? { x: s.w / 2, y: s.h / 2 }));
  }, [setView]);
  const fitAll = useCallback(() => {
    const list = [...bodies.current.values()].filter((b) => !fixedKeys.current.has(b.id));
    if (!list.length) { setView(IDENTITY); return; }
    const bounds = { minX: Infinity, minY: Infinity, maxX: -Infinity, maxY: -Infinity };
    for (const b of list) { bounds.minX = Math.min(bounds.minX, b.x - b.r); bounds.minY = Math.min(bounds.minY, b.y - b.r); bounds.maxX = Math.max(bounds.maxX, b.x + b.r); bounds.maxY = Math.max(bounds.maxY, b.y + b.r); }
    setView(fitView(bounds, sizeRef.current));
  }, [setView]);

  // Mausrad/Touchpad: zoomt zur Mausposition. Nativ mit passive:false, damit preventDefault greift.
  useEffect(() => {
    const el = wrap.current; if (!el) return;
    const onWheel = (e: WheelEvent) => {
      if ((e.target as HTMLElement).closest(".glass-card, .zoom-bar")) return;
      e.preventDefault();
      const dy = e.deltaMode === 1 ? e.deltaY * 16 : e.deltaMode === 2 ? e.deltaY * 400 : e.deltaY;
      const rect = el.getBoundingClientRect();
      zoomBy(Math.exp(-Math.max(-300, Math.min(300, dy)) * (e.ctrlKey ? 0.01 : 0.0015)), { x: e.clientX - rect.left, y: e.clientY - rect.top });
    };
    el.addEventListener("wheel", onWheel, { passive: false });
    return () => el.removeEventListener("wheel", onWheel);
  }, [zoomBy]);

  // Strg + / Strg − / Strg 0
  useEffect(() => {
    const h = (e: KeyboardEvent) => {
      if (!e.ctrlKey || e.altKey || e.metaKey) return;
      const t = e.target as HTMLElement;
      if (t?.closest("input, textarea, [contenteditable]")) return;
      if (e.key === "+" || e.key === "=" || e.code === "NumpadAdd") { e.preventDefault(); zoomBy(ZOOM_STEP); }
      else if (e.key === "-" || e.code === "NumpadSubtract") { e.preventDefault(); zoomBy(1 / ZOOM_STEP); }
      else if (e.key === "0" || e.code === "Numpad0") { e.preventDefault(); setView(IDENTITY); }
    };
    window.addEventListener("keydown", h);
    return () => window.removeEventListener("keydown", h);
  }, [zoomBy, setView]);

  // Körper abgleichen (Positionen bleiben, neue Körper starten am Anker)
  useEffect(() => {
    const map = bodies.current;
    const keep = new Set(items.map((i) => i.key));
    for (const k of [...map.keys()]) if (!keep.has(k)) map.delete(k);
    const mainItem = items.find((i) => i.main);
    const mainPos = mainItem?.canvasPosition ?? defaultMainPosition(size);
    const mainAnchor = { x: mainPos.x * size.w, y: mainPos.y * size.h };
    const defaults = defaultOffsets(items, size, mainAnchor);
    const anchorOf = (i: SceneItem): { x: number; y: number } => {
      // Timer/Einstellungen: frei verschiebbar, gespeichert normalisiert (0…1) im Fenster; sonst Standardplatz in der Ecke.
      if (i.fixed) return i.canvasPosition ? { x: i.canvasPosition.x * size.w, y: i.canvasPosition.y * size.h } : { x: i.fixed.x >= 0 ? i.fixed.x : size.w + i.fixed.x, y: i.fixed.y >= 0 ? i.fixed.y : size.h + i.fixed.y };
      if (i.main) return mainAnchor;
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
  }, [items, size]);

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
    if (item.fixed || item.main) { void api.setCanvasPosition(item.id!, { x: b.x / size.w, y: b.y / size.h }); b.ax = b.x; b.ay = b.y; return; }
    const par = item.parentKey ? bodies.current.get(item.parentKey) : undefined;
    if (!par) return;
    const off = { x: b.x - par.x, y: b.y - par.y };
    b.ox = off.x; b.oy = off.y;
    void api.setCanvasPosition(item.id ?? "__looseFiles", off);
  }, [items, size]);

  // Feste Bubbles (Timer, Einstellungen) liegen außerhalb der Zoom-Ebene, alle anderen in Weltkoordinaten.
  const pointerWorld = (e: { clientX: number; clientY: number }, item?: SceneItem) => {
    const rect = wrap.current!.getBoundingClientRect();
    const local = { x: e.clientX - rect.left, y: e.clientY - rect.top };
    return item?.fixed ? local : toWorld(viewRef.current, local);
  };
  const onBgDown = (e: React.PointerEvent) => {
    if (e.button !== 0 || (e.target as HTMLElement).closest(".bubble, .zoom-bar, .glass-card, button")) return;
    (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
    pan.current = { sx: e.clientX, sy: e.clientY, px: viewRef.current.panX, py: viewRef.current.panY };
  };
  const onBgMove = (e: React.PointerEvent) => {
    const p = pan.current; if (!p) return;
    if (!panning && Math.hypot(e.clientX - p.sx, e.clientY - p.sy) < 3) return;
    if (!panning) setPanning(true);
    setView({ ...viewRef.current, panX: p.px + e.clientX - p.sx, panY: p.py + e.clientY - p.sy });
  };
  const onBgUp = () => { pan.current = null; setPanning(false); };

  const onDown = (e: React.PointerEvent, item: SceneItem) => {
    if (e.button !== 0) return;
    const b = bodies.current.get(item.key)!;
    e.stopPropagation();
    (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
    const p = pointerWorld(e, item);
    drag.current = { key: item.key, dx: p.x - b.x, dy: p.y - b.y, sx: e.clientX, sy: e.clientY, moved: false };
  };
  const onMove = (e: React.PointerEvent) => {
    const d = drag.current; if (!d) return;
    if (!d.moved && Math.hypot(e.clientX - d.sx, e.clientY - d.sy) < 5) return;
    d.moved = true;
    const b = bodies.current.get(d.key)!, item = items.find((i) => i.key === d.key);
    const p = pointerWorld(e, item);
    b.held = true;
    b.x = Math.min(size.w - b.r, Math.max(b.r, p.x - d.dx));
    b.y = Math.min(size.h - b.r, Math.max(b.r + (item?.fixed ? 56 : MIN_TOP), p.y - d.dy));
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
    const hasCards = items.some((i) => i.kind === "flashcards");
    showMenu(e, [
      { label: "Neue Bubble (virtuell) …", onClick: async () => { const t = await promptText("Neue Bubble", "", "Name", "Anlegen"); if (t) await api.addBubble(node.id, t); } },
      { label: "Neue Bubble mit Ordner verknüpfen …", onClick: () => void api.addLinkedChild(node.id, "folder") },
      { sep: true },
      { label: node.link ? "Uni-Ordner wechseln …" : "Uni-Ordner verknüpfen …", onClick: () => void api.linkFolder(node.id, true) },
      ...(detachableRoots(node, app.children(node.id)).length ? [{ label: "Uni-Ordner trennen …", onClick: () => void confirmDetach(node) }] : []),
      { sep: true },
      { label: `${hasCards ? "☑" : "☐"} Lernkarten`, onClick: () => void api.setFlashcardsEnabled(!hasCards) },
      { sep: true },
      { label: "Alle Bubbles zeigen", onClick: fitAll },
      { label: "Zoom auf 100 %", onClick: () => setView(IDENTITY) },
    ]);
  };

  const renderBubble = (i: SceneItem) => {
    const n = i.id ? app.node(i.id) : undefined;
    const icon = i.kind === "looseFiles" ? "docs" : n ? nodeIcon(n) : "folder";
    const d = i.r * 2;
    const running = app.timer.running, active = i.kind === "timer" && (running || app.timer.completedFocus > 0 || app.timer.remainingMs !== phaseMs(app.settings.timer, app.timer.phase));
    return (
      <div key={i.key} ref={(el) => { if (el) els.current.set(i.key, el); else els.current.delete(i.key); }}
        className={`bubble ${i.main ? "main" : ""} ${i.missing ? "missing" : ""} ${drag.current?.key === i.key ? "dragging" : ""}`}
        style={{ width: d, height: d, fontSize: Math.max(11, d * (i.main ? 0.12 : 0.115)), ["--pad" as string]: `${Math.round(d * 0.07)}px` }}
        title={i.title}
        onPointerDown={(e) => onDown(e, i)} onPointerMove={onMove} onPointerUp={(e) => onUp(e, i)}
        onContextMenu={(e) => { e.stopPropagation(); if (n) showMenu(e, bubbleMenu(n, { toast: app.toast, open: () => app.open(n.id), children: app.children(n.id), hidden: app.hiddenChildren(n.id) })); }}>
        <div className="orb-body">
          <Icon name={icon} size={Math.round(d * 0.2)} weight={1.2} className="orb-icon" />
          <div className="label">{i.title}</div>
          {i.sub && <div className="sub">{i.sub}</div>}
          {app.scanning.includes(i.id ?? "") && <div className="sub">synchronisiert …</div>}
        </div>
        {i.kind === "timer" && (
          <button className={`orb-play glass ${active ? "active" : ""}`} aria-label={running ? "Timer pausieren" : "Timer starten"} title={running ? "Timer pausieren" : "Timer starten"}
            onPointerDown={(e) => e.stopPropagation()} onClick={(e) => { e.stopPropagation(); running ? app.timerCtl.pause() : app.timerCtl.start(); }}>
            <Icon name={running ? "pause" : "play"} size={13} weight={1.8} />{active && <span>{format(app.timer.remainingMs)}</span>}
          </button>
        )}
      </div>
    );
  };


  const docs = items.find((i) => i.main);
  const docsNode = docs?.id ? app.node(docs.id) : undefined;
  const looseFiles = docsNode ? app.children(docsNode.id).filter((n) => n.kind === "file" && !n.isHidden) : [];

  return (
    <div className={`canvas ${panning ? "panning" : ""}`} ref={wrap} onContextMenu={onBgMenu} onPointerDown={onBgDown} onPointerMove={onBgMove} onPointerUp={onBgUp} onPointerCancel={onBgUp}>
      <div className="world" style={{ transform: `translate(${view.panX}px, ${view.panY}px) scale(${view.zoom})` }}>
      <svg className="links">{items.filter((i) => i.parentKey).map((i) => <path key={i.key} ref={(el) => { if (el) linkEls.current.set(i.key, el); else linkEls.current.delete(i.key); }} />)}</svg>
      {items.filter((i) => !i.fixed).map(renderBubble)}
      </div>
      <div className="start-title" aria-hidden="true">Uni-Sheets</div>
      {items.filter((i) => i.fixed).map(renderBubble)}
      <div className="zoom-bar glass" onPointerDown={(e) => e.stopPropagation()} onContextMenu={(e) => e.stopPropagation()}>
        <button title="Verkleinern (Strg −)" onClick={() => zoomBy(1 / ZOOM_STEP)}>−</button>
        <button className="pct" title="Auf 100 % (Strg 0)" onClick={() => setView(IDENTITY)}>{Math.round(view.zoom * 100)} %</button>
        <button title="Vergrößern (Strg +)" onClick={() => zoomBy(ZOOM_STEP)}>+</button>
        <button className="fit" title="Alle Bubbles zeigen" onClick={fitAll}>Alles zeigen</button>
      </div>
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
