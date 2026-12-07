import fs from "node:fs";
import path from "node:path";
import { fileTypeFor, naturalOrder } from "./scanner-util";
import type { ScannedItem } from "./types";

const IGNORED = new Set([".DS_Store", ".git", ".svn", "__MACOSX", ".Trash", "node_modules", "$RECYCLE.BIN", "System Volume Information", "Thumbs.db", "desktop.ini"]);

/** Liest einen Ordnerbaum (Tiefe max. 4 für Bubbles; tiefer liegende Inhalte liest die Analyse direkt). */
export function scanFolder(root: string, maxDepth = 4): ScannedItem {
  const stat = fs.statSync(root);
  const name = path.basename(root);
  if (!stat.isDirectory()) return { name, relativePath: "", isDirectory: false, fileType: fileTypeFor(name), children: [] };
  return { name, relativePath: "", isDirectory: true, fileType: null, children: scanChildren(root, "", 1, maxDepth) };
}

function scanChildren(dir: string, rel: string, depth: number, maxDepth: number): ScannedItem[] {
  let entries: fs.Dirent[] = [];
  try { entries = fs.readdirSync(dir, { withFileTypes: true }); } catch { return []; }
  const items: ScannedItem[] = [];
  for (const e of entries) {
    const name = e.name;
    if (IGNORED.has(name) || name.startsWith(".") || name.startsWith("~$")) continue;
    const childRel = rel ? `${rel}/${name}` : name;
    const full = path.join(dir, name);
    let isDir = e.isDirectory();
    if (e.isSymbolicLink()) { try { isDir = fs.statSync(full).isDirectory(); } catch { continue; } }
    if (isDir) {
      items.push({ name, relativePath: childRel, isDirectory: true, fileType: null,
        children: depth < maxDepth ? scanChildren(full, childRel, depth + 1, maxDepth) : [] });
    } else {
      const type = fileTypeFor(name);
      if (type) items.push({ name, relativePath: childRel, isDirectory: false, fileType: type, children: [] });
    }
  }
  return items.sort((a, b) => naturalOrder(a.name, b.name));
}
