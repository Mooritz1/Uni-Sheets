import { spawnSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { detectFileType } from "./sniff";
import { naturalOrder } from "./scanner-util";
import type { ScannedItem } from "./types";

const IGNORED = new Set([".DS_Store", ".git", ".svn", "__MACOSX", ".Trash", "node_modules", "$RECYCLE.BIN", "System Volume Information", "Thumbs.db", "desktop.ini"]);

/** Erkennt versteckte Einträge (Windows-Attribut „versteckt“, z. B. versteckte Junctions auf alte Pfade).
 *  `prefetch` wird für die Wurzel und für jeden verfolgten Link aufgerufen, damit die Prüfung je Eintrag billig bleibt. */
export interface HiddenCheck {
  prefetch(dir: string): void;
  isHidden(fullPath: string): boolean;
}

export const noHiddenCheck: HiddenCheck = { prefetch() {}, isHidden: () => false };

/** Windows: ein `dir /s /b /a:h` je Teilbaum (UTF-16 über `cmd /u`), statt einem Prozess pro Ordner. */
export function windowsHiddenCheck(): HiddenCheck {
  const hidden = new Set<string>();
  const done = new Set<string>();
  const key = (p: string) => path.resolve(p).toLowerCase();
  return {
    prefetch(dir) {
      const k = key(dir);
      if (done.has(k)) return;
      done.add(k);
      try {
        const r = spawnSync("cmd.exe", ["/d", "/u", "/c", "dir", "/s", "/b", "/a:h", dir], { encoding: "buffer", windowsHide: true, maxBuffer: 64 * 1024 * 1024, timeout: 15000 });
        for (const line of r.stdout?.toString("utf16le").split(/\r?\n/) ?? []) if (line.trim()) hidden.add(key(line.trim()));
      } catch { /* Attribute nicht lesbar → nichts ausblenden */ }
    },
    isHidden: (p) => hidden.has(key(p)),
  };
}

export const defaultHiddenCheck = (): HiddenCheck => (process.platform === "win32" ? windowsHiddenCheck() : noHiddenCheck);

/** Liest einen Ordnerbaum (Tiefe max. 4 für Bubbles; tiefer liegende Inhalte liest die Analyse direkt).
 *  Versteckte Einträge (Punkt-Dateien, Windows-Attribut „versteckt“) werden übersprungen; ihre relativen Pfade
 *  stehen in `hiddenPaths` der Wurzel, damit der Sync alte Auto-Bubbles dazu entfernen kann. */
export function scanFolder(root: string, maxDepth = 4, hidden: HiddenCheck = defaultHiddenCheck()): ScannedItem {
  const stat = fs.statSync(root);
  const name = path.basename(root);
  if (!stat.isDirectory()) return { name, relativePath: "", isDirectory: false, fileType: detectFileType(root, name), children: [] };
  hidden.prefetch(root);
  const hiddenPaths: string[] = [];
  return { name, relativePath: "", isDirectory: true, fileType: null, children: scanChildren(root, "", 1, maxDepth, hidden, hiddenPaths), hiddenPaths };
}

function scanChildren(dir: string, rel: string, depth: number, maxDepth: number, hidden: HiddenCheck, hiddenPaths: string[]): ScannedItem[] {
  let entries: fs.Dirent[] = [];
  try { entries = fs.readdirSync(dir, { withFileTypes: true }); } catch { return []; }
  const items: ScannedItem[] = [];
  for (const e of entries) {
    const name = e.name;
    if (IGNORED.has(name) || name.startsWith("~$")) continue;
    const childRel = rel ? `${rel}/${name}` : name;
    const full = path.join(dir, name);
    if (name.startsWith(".") || hidden.isHidden(full)) { hiddenPaths.push(childRel); continue; }
    let isDir = e.isDirectory();
    if (e.isSymbolicLink()) {
      try { isDir = fs.statSync(full).isDirectory(); } catch { continue; }
      if (isDir) hidden.prefetch(full);
    }
    if (isDir) {
      items.push({ name, relativePath: childRel, isDirectory: true, fileType: null,
        children: depth < maxDepth ? scanChildren(full, childRel, depth + 1, maxDepth, hidden, hiddenPaths) : [] });
    } else {
      const type = detectFileType(full, name);
      if (type) items.push({ name, relativePath: childRel, isDirectory: false, fileType: type, children: [] });
    }
  }
  return items.sort((a, b) => naturalOrder(a.name, b.name));
}
