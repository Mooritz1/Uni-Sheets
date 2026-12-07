import fs from "node:fs";
import path from "node:path";
import type { ModuleEvent } from "../core/types";

const BAD = /[<>:"/\\|?*\x00-\x1f]/g;
export const safeFolderName = (title: string) => title.replace(BAD, " ").replace(/\s+/g, " ").trim().replace(/[. ]+$/, "") || "Termin";

export function uniqueFolderName(parent: string, wanted: string): string {
  let name = safeFolderName(wanted), n = 2;
  while (fs.existsSync(path.join(parent, name))) name = `${safeFolderName(wanted)} ${n++}`;
  return name;
}

export interface MoveRecord { from: string; to: string; copied: boolean }

/** Ordner für einen Termin im Modulordner anlegen. */
export function createEventFolder(moduleDir: string, title: string): string {
  const name = uniqueFolderName(moduleDir, title);
  fs.mkdirSync(path.join(moduleDir, name), { recursive: true });
  return name;
}

export function renameEventFolder(moduleDir: string, oldName: string, newTitle: string): string {
  const from = path.join(moduleDir, oldName);
  if (safeFolderName(newTitle) === oldName || !fs.existsSync(from)) return oldName;
  const name = uniqueFolderName(moduleDir, newTitle);
  fs.renameSync(from, path.join(moduleDir, name));
  return name;
}

/** Dateien in den Terminordner verschieben (innerhalb des Moduls) bzw. kopieren (von außerhalb). Rückgängig über Records. */
export function addFilesToEvent(moduleDir: string, folderName: string, files: string[]): MoveRecord[] {
  const dest = path.join(moduleDir, folderName);
  fs.mkdirSync(dest, { recursive: true });
  const records: MoveRecord[] = [];
  const moduleReal = path.resolve(moduleDir) + path.sep;
  for (const f of files) {
    const base = path.basename(f);
    let target = path.join(dest, base), n = 2;
    const ext = path.extname(base), stem = path.basename(base, ext);
    while (fs.existsSync(target)) target = path.join(dest, `${stem} ${n++}${ext}`);
    const inside = (path.resolve(f) + path.sep).startsWith(moduleReal) || path.resolve(f).startsWith(moduleReal);
    if (inside) { try { fs.renameSync(f, target); } catch { fs.copyFileSync(f, target); fs.rmSync(f); } records.push({ from: f, to: target, copied: false }); }
    else { fs.copyFileSync(f, target); records.push({ from: f, to: target, copied: true }); }
  }
  return records;
}

export function undoMoves(records: MoveRecord[]) {
  for (const r of [...records].reverse()) {
    try {
      if (r.copied) fs.rmSync(r.to, { force: true });
      else { fs.mkdirSync(path.dirname(r.from), { recursive: true }); fs.renameSync(r.to, r.from); }
    } catch { /* bereits verändert */ }
  }
}

// ---------- Kalender (ICS statt EventKit) ----------
const icsEsc = (s: string) => s.replace(/\\/g, "\\\\").replace(/;/g, "\;").replace(/,/g, "\\,").replace(/\r?\n/g, "\\n");
const utc = (d: Date) => d.toISOString().replace(/[-:]/g, "").replace(/\.\d{3}/, "");
const dateOnly = (d: Date) => `${d.getFullYear()}${String(d.getMonth() + 1).padStart(2, "0")}${String(d.getDate()).padStart(2, "0")}`;

export interface IcsEvent { uid: string; title: string; date: Date; hasTime: boolean; durationMinutes?: number; location?: string; note?: string }

export function buildICS(events: IcsEvent[]): string {
  const lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Uni-Sheets//DE", "CALSCALE:GREGORIAN"];
  for (const e of events) {
    lines.push("BEGIN:VEVENT", `UID:${e.uid}@uni-sheets`, `DTSTAMP:${utc(new Date())}`);
    if (e.hasTime) {
      lines.push(`DTSTART:${utc(e.date)}`, `DTEND:${utc(new Date(e.date.getTime() + (e.durationMinutes ?? 90) * 60000))}`);
    } else {
      const next = new Date(e.date); next.setDate(next.getDate() + 1);
      lines.push(`DTSTART;VALUE=DATE:${dateOnly(e.date)}`, `DTEND;VALUE=DATE:${dateOnly(next)}`);
    }
    lines.push(`SUMMARY:${icsEsc(e.title)}`);
    if (e.location) lines.push(`LOCATION:${icsEsc(e.location)}`);
    if (e.note) lines.push(`DESCRIPTION:${icsEsc(e.note)}`);
    lines.push("BEGIN:VALARM", "TRIGGER:-P1D", "ACTION:DISPLAY", `DESCRIPTION:${icsEsc(e.title)}`, "END:VALARM", "END:VEVENT");
  }
  lines.push("END:VCALENDAR");
  return lines.join("\r\n") + "\r\n";
}

export function eventToIcs(ev: ModuleEvent, moduleName: string): IcsEvent | null {
  if (!ev.date) return null;
  return { uid: ev.id, title: `${ev.title} – ${moduleName}`, date: new Date(ev.date), hasTime: ev.hasTime, durationMinutes: ev.durationMinutes, location: ev.location, note: ev.note };
}
