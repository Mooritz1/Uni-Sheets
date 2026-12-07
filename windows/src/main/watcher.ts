import fs from "node:fs";
import path from "node:path";

/** Live-Überwachung (Ersatz für FSEvents): fs.watch rekursiv, gebündelt mit Debounce. */
export class FolderWatcher {
  private watchers = new Map<string, fs.FSWatcher>();
  private timers = new Map<string, NodeJS.Timeout>();
  constructor(private onChange: (rootPath: string, changed: string[]) => void, private debounceMs = 1500) {}
  private pending = new Map<string, Set<string>>();

  setRoots(roots: string[]) {
    for (const [r, w] of this.watchers) if (!roots.includes(r)) { w.close(); this.watchers.delete(r); }
    for (const r of roots) {
      if (this.watchers.has(r) || !fs.existsSync(r)) continue;
      try {
        const w = fs.watch(r, { recursive: true }, (_ev, name) => {
          if (name && /(^|[\\/])(\.|~\$)/.test(String(name))) return;
          // macOS meldet kurz nach dem Start noch das Anlegen des überwachten Ordners selbst – keine Änderung darin.
          if (name && String(name) === path.basename(r) && !fs.existsSync(path.join(r, String(name)))) return;
          const set = this.pending.get(r) ?? new Set<string>();
          if (name) set.add(String(name));
          this.pending.set(r, set);
          clearTimeout(this.timers.get(r));
          this.timers.set(r, setTimeout(() => { const c = [...(this.pending.get(r) ?? [])]; this.pending.delete(r); this.onChange(r, c); }, this.debounceMs));
        });
        w.on("error", () => { w.close(); this.watchers.delete(r); });
        this.watchers.set(r, w);
      } catch { /* Ordner nicht überwachbar */ }
    }
  }
  stop() { for (const w of this.watchers.values()) w.close(); this.watchers.clear(); for (const t of this.timers.values()) clearTimeout(t); }
}
