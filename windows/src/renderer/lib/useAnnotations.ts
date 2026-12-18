import { useCallback, useEffect, useRef, useState } from "react";
import { emptyAnnotations, renameAnnotationPaths, updateDoc, updateLayout, type DocAnnotations, type ModuleAnnotations } from "../../core/annotations";
import type { ModuleLayout } from "../../core/layout";
import { api, onEvent } from "./bridge";

export interface AnnotationsHandle {
  ann: ModuleAnnotations;
  loaded: boolean;
  /** Änderung an einem Dokument. `undoable` = Strg+Z nimmt sie zurück. */
  change(path: string, fn: (d: DocAnnotations) => DocAnnotations, undoable?: boolean): void;
  /** Änderung der Anordnung der Seitenleiste (Dateien/Abschnitte). */
  changeLayout(fn: (l: ModuleLayout | undefined) => ModuleLayout, undoable?: boolean): void;
  undo(): boolean;
  canUndo: boolean;
}

/** Eigene Ergänzungen eines Moduls: laden, ändern, verzögert speichern, rückgängig machen. */
export function useAnnotations(moduleID: string): AnnotationsHandle {
  const [ann, setAnn] = useState<ModuleAnnotations>(() => emptyAnnotations(moduleID));
  const [loaded, setLoaded] = useState(false);
  const ref = useRef(ann); ref.current = ann;
  const dirty = useRef(false);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const undoStack = useRef<ModuleAnnotations[]>([]);
  const [canUndo, setCanUndo] = useState(false);

  const flush = useCallback(() => {
    if (timer.current) { clearTimeout(timer.current); timer.current = null; }
    if (dirty.current) { dirty.current = false; void api.saveAnnotations(ref.current); }
  }, []);

  useEffect(() => {
    let cancelled = false;
    setLoaded(false); undoStack.current = []; setCanUndo(false);
    setAnn(emptyAnnotations(moduleID));
    api.getAnnotations(moduleID).then((a) => { if (!cancelled) { setAnn(a); ref.current = a; setLoaded(true); } });
    return () => { cancelled = true; flush(); };
  }, [moduleID, flush]);
  useEffect(() => { window.addEventListener("beforeunload", flush); return () => window.removeEventListener("beforeunload", flush); }, [flush]);

  const commit = useCallback((next: ModuleAnnotations) => {
    ref.current = next; setAnn(next); dirty.current = true;
    if (!timer.current) timer.current = setTimeout(flush, 400);
  }, [flush]);

  // Dateien umbenannt/verschoben: eigenen Stand nachziehen, sonst schriebe das nächste Speichern die alten Pfade zurück.
  useEffect(() => onEvent((e) => {
    if (e.type !== "renamed" || e.moduleID !== moduleID) return;
    undoStack.current = []; setCanUndo(false);
    const next = renameAnnotationPaths(ref.current, e.renames);
    ref.current = next; setAnn(next);
  }), [moduleID]);

  const change = useCallback((path: string, fn: (d: DocAnnotations) => DocAnnotations, undoable = true) => {
    if (undoable) { undoStack.current = [...undoStack.current.slice(-39), ref.current]; setCanUndo(true); }
    commit(updateDoc(ref.current, path, fn));
  }, [commit]);

  const changeLayout = useCallback((fn: (l: ModuleLayout | undefined) => ModuleLayout, undoable = true) => {
    if (undoable) { undoStack.current = [...undoStack.current.slice(-39), ref.current]; setCanUndo(true); }
    commit(updateLayout(ref.current, fn(ref.current.layout)));
  }, [commit]);

  const undo = useCallback(() => {
    const prev = undoStack.current.pop();
    setCanUndo(undoStack.current.length > 0);
    if (!prev) return false;
    commit(prev);
    return true;
  }, [commit]);

  return { ann, loaded, change, changeLayout, undo, canUndo };
}
