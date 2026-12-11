import { createContext, useCallback, useContext, useEffect, useRef, useState } from "react";
import { normalizeStore, type FlashStore } from "../../../core/cards";
import { api, onEvent } from "../../lib/bridge";

export const tzMin = () => -new Date().getTimezoneOffset();

interface Ctx { store: FlashStore; update: (fn: (s: FlashStore) => FlashStore) => void; reload: () => Promise<void> }
const C = createContext<Ctx | null>(null);
export const useFlash = () => useContext(C)!;

/** Hält den Lernkarten-Speicher im Renderer (reine Funktionen aus core/cards) und sichert gebündelt über den Hauptprozess. */
export function FlashProvider({ children }: { children: React.ReactNode }) {
  const [store, setStore] = useState<FlashStore | null>(null);
  const ref = useRef<FlashStore | null>(null);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const reload = useCallback(async () => { const s = normalizeStore(await api.getCards()); ref.current = s; setStore(s); }, []);
  useEffect(() => { void reload(); return onEvent((e) => { if (e.type === "cards") void reload(); }); }, [reload]);
  const save = useCallback(() => { if (timer.current) clearTimeout(timer.current); timer.current = setTimeout(() => { timer.current = null; if (ref.current) void api.saveCards(ref.current); }, 400); }, []);
  const update = useCallback((fn: (s: FlashStore) => FlashStore) => { if (!ref.current) return; const n = fn(ref.current); if (n === ref.current) return; ref.current = n; setStore(n); save(); }, [save]);
  useEffect(() => () => { if (timer.current && ref.current) { clearTimeout(timer.current); void api.saveCards(ref.current); } }, []);
  if (!store) return <div className="cards-loading muted">Lade Lernkarten …</div>;
  return <C.Provider value={{ store, update, reload }}>{children}</C.Provider>;
}
