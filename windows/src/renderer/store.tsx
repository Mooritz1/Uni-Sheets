import React, { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from "react";
import { sortBubbles } from "../core/graph";
import { bubbleOpsConfig } from "./lib/bubbleOps";
import type { AnalysisPhase, AppSettings, BubbleNode } from "../core/types";
import { defaultSettings } from "../core/types";
import type { AppState } from "../shared/api";
import { api, onEvent } from "./lib/bridge";
import { initialTimer, pause as tPause, reset as tReset, skip as tSkip, start as tStart, tick, type TimerState } from "./lib/timer";
import { startBatteryReports } from "./lib/power";
import { playSignal } from "./lib/sound";

export interface Nav { id: string; origin?: { x: number; y: number }; back?: boolean }
export interface Toast { text: string; action?: { label: string; run: () => void }; id: number }

interface Ctx {
  ready: boolean;
  nodes: Record<string, BubbleNode>;
  rootID: string;
  settings: AppSettings;
  phases: Record<string, AnalysisPhase>;
  scanning: string[];
  overall: AppState["overall"];
  ai: AppState["ai"];
  aiCards: { done: number; total: number; file?: string } | null;
  version: string;
  nav: Nav;
  open(id: string, origin?: { x: number; y: number }): void;
  back(): void;
  canBack: boolean;
  node(id: string | null | undefined): BubbleNode | undefined;
  path(id: string): BubbleNode[];
  children(id: string): BubbleNode[];
  /** Sichtbare Unter-Bubbles in der gewählten Sortierung. */
  sortedChildren(id: string): BubbleNode[];
  hiddenChildren(id: string): BubbleNode[];
  updateSettings(p: Partial<AppSettings>): void;
  timer: TimerState;
  timerCtl: { start(): void; pause(): void; skip(): void; reset(): void };
  flash: number;
  toast(text: string, action?: Toast["action"]): void;
  toasts: Toast[];
  indexVersion: Record<string, number>;
  alert: { title: string; message: string } | null;
  dismissAlert(): void;
}
const C = createContext<Ctx>(null as unknown as Ctx);
export const useApp = () => useContext(C);

export function AppProvider({ children: content }: { children: React.ReactNode }) {
  const [state, setState] = useState<AppState | null>(null);
  const [stack, setStack] = useState<Nav[]>([]);
  const [indexVersion, setIndexVersion] = useState<Record<string, number>>({});
  const [toasts, setToasts] = useState<Toast[]>([]);
  const [alertState, setAlert] = useState<Ctx["alert"]>(null);
  const [timer, setTimer] = useState<TimerState>(() => initialTimer(defaultSettings().timer));
  const [flash, setFlash] = useState(0);
  const [aiCards, setAICards] = useState<Ctx["aiCards"]>(null);
  const settingsRef = useRef<AppSettings>(defaultSettings());
  const lastToken = useRef(0);

  useEffect(() => {
    api.getState().then((s) => {
      setState(s); settingsRef.current = s.settings;
      setTimer(initialTimer(s.settings.timer));
      const start = s.settings.startScreen;
      const first: Nav = { id: s.graph.rootID };
      const target = start.type === "lastOpened" ? s.settings.lastOpenedNodeID : start.type === "node" ? start.id : null;
      setStack(target && s.graph.nodes[target] ? [first, { id: target }] : [first]);
    });
    return onEvent((e) => {
      if (e.type === "graph") setState((s) => (s ? { ...s, graph: e.graph } : s));
      else if (e.type === "settings") { settingsRef.current = e.settings; setState((s) => (s ? { ...s, settings: e.settings } : s)); }
      else if (e.type === "phase") setState((s) => { if (!s) return s; const p = { ...s.phases }; if (e.phase) p[e.moduleID] = e.phase; else delete p[e.moduleID]; return { ...s, phases: p, overall: e.overall }; });
      else if (e.type === "index") setIndexVersion((v) => ({ ...v, [e.moduleID]: (v[e.moduleID] ?? 0) + 1 }));
      else if (e.type === "scanning") setState((s) => (s ? { ...s, scanning: e.ids } : s));
      else if (e.type === "alert") setAlert({ title: e.title, message: e.message });
      else if (e.type === "ai") setState((s) => (s ? { ...s, ai: e.activity } : s));
      else if (e.type === "aiCards") setAICards(e.done >= e.total ? null : { done: e.done, total: e.total, file: e.file });
    });
  }, []);

  useEffect(() => startBatteryReports(), []);

  // Timer-Takt
  useEffect(() => {
    const h = setInterval(() => setTimer((t) => (t.running ? tick(t, settingsRef.current.timer, Date.now()) : t)), 250);
    return () => clearInterval(h);
  }, []);
  useEffect(() => {
    if (timer.signalToken !== lastToken.current) {
      lastToken.current = timer.signalToken;
      if (timer.signalToken > 0) {
        const sig = settingsRef.current.timer.signal;
        if (sig !== "acoustic") setFlash((f) => f + 1);
        if (sig !== "visual") playSignal(settingsRef.current.timer.soundName);
      }
    }
  }, [timer.signalToken]);
  // Timer folgt geänderten Einstellungen, solange er nicht läuft
  const tSettings = state?.settings.timer;
  useEffect(() => { if (tSettings) setTimer((t) => (t.running ? t : tReset(t, tSettings))); }, [tSettings?.focusMinutes, tSettings?.pauseMinutes, tSettings?.longPauseMinutes]); // eslint-disable-line

  const settings = state?.settings ?? defaultSettings();
  useEffect(() => {
    const root = document.documentElement;
    const apply = () => {
      const dark = settings.appearance === "dark" || (settings.appearance === "system" && matchMedia("(prefers-color-scheme: dark)").matches);
      root.dataset.theme = dark ? "dark" : "light";
    };
    apply();
    const mq = matchMedia("(prefers-color-scheme: dark)");
    mq.addEventListener("change", apply);
    root.dataset.contrast = settings.contrast;
    root.style.setProperty("--glow", String(settings.glowIntensity));
    const accents: Record<string, [string, string]> = { monochrome: ["", ""], graphite: ["#3a3f47", "#fff"], blue: ["#2563eb", "#fff"], indigo: ["#4f46e5", "#fff"], teal: ["#0f766e", "#fff"], green: ["#2f7d4f", "#fff"], orange: ["#c2570c", "#fff"], rose: ["#be3a62", "#fff"] };
    const [a, af] = accents[settings.accent];
    if (a) { root.style.setProperty("--accent", a); root.style.setProperty("--accent-fg", af); } else { root.style.removeProperty("--accent"); root.style.removeProperty("--accent-fg"); }
    document.body.classList.toggle("reduce", settings.reduceMotion);
    return () => mq.removeEventListener("change", apply);
  }, [settings.appearance, settings.accent, settings.contrast, settings.glowIntensity, settings.reduceMotion]);

  bubbleOpsConfig.confirmRemoval = settings.confirmBubbleRemoval !== false;
  const nodes = state?.graph.nodes ?? {};
  const node = useCallback((id: string | null | undefined) => (id ? nodes[id] : undefined), [nodes]);
  const path = useCallback((id: string) => { const out: BubbleNode[] = []; let c: string | null = id; while (c && nodes[c]) { out.unshift(nodes[c]); c = nodes[c].parentID; } return out; }, [nodes]);
  const children = useCallback((id: string) => (nodes[id]?.childIDs ?? []).map((c) => nodes[c]).filter(Boolean), [nodes]);

  const sortedChildren = useCallback((id: string) => sortBubbles(children(id).filter((n) => !n.isHidden), nodes[id]?.sortMode ?? "name"), [nodes, children]);
  const hiddenChildren = useCallback((id: string) => children(id).filter((n) => n.isHidden), [children]);

  const open = useCallback((id: string, origin?: { x: number; y: number }) => {
    setStack((s) => (s[s.length - 1]?.id === id ? s : [...s, { id, origin }]));
    api.updateSettings({ lastOpenedNodeID: id });
  }, []);
  const back = useCallback(() => setStack((s) => (s.length > 1 ? s.slice(0, -1).map((n, i, a) => (i === a.length - 1 ? { ...n, back: true } : n)) : s)), []);
  useEffect(() => {
    const h = (e: KeyboardEvent) => { if ((e.altKey && e.key === "ArrowLeft") || (e.ctrlKey && e.key === "[")) back(); };
    window.addEventListener("keydown", h);
    const m = (e: MouseEvent) => { if (e.button === 3) back(); };
    window.addEventListener("mouseup", m);
    return () => { window.removeEventListener("keydown", h); window.removeEventListener("mouseup", m); };
  }, [back]);
  // Navigierte Knoten, die es nicht mehr gibt (gelöscht) → zurück
  useEffect(() => { if (state && stack.length > 1 && !state.graph.nodes[stack[stack.length - 1].id]) setStack((s) => s.slice(0, -1)); }, [state, stack]);

  const toast = useCallback((text: string, action?: Toast["action"]) => {
    const id = Date.now() + Math.random();
    setToasts((t) => [...t, { text, action, id }]);
    setTimeout(() => setToasts((t) => t.filter((x) => x.id !== id)), action ? 9000 : 4000);
  }, []);

  const timerCtl = useMemo(() => ({
    start: () => setTimer((t) => tStart(t, Date.now())),
    pause: () => setTimer((t) => tPause(t, Date.now())),
    skip: () => setTimer((t) => tSkip(t, settingsRef.current.timer, Date.now())),
    reset: () => setTimer((t) => tReset(t, settingsRef.current.timer)),
  }), []);

  if (!state || !stack.length) return null;
  const value: Ctx = {
    ready: true, nodes, rootID: state.graph.rootID, settings, phases: state.phases, scanning: state.scanning, overall: state.overall, ai: state.ai, aiCards, version: state.version,
    nav: stack[stack.length - 1], open, back, canBack: stack.length > 1, node, path, children, sortedChildren, hiddenChildren,
    updateSettings: (p) => { void api.updateSettings(p); }, timer, timerCtl, flash, toast, toasts, indexVersion,
    alert: alertState, dismissAlert: () => setAlert(null),
  };
  return <C.Provider value={value}>{content}</C.Provider>;
}
