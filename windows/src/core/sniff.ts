import fs from "node:fs";
import { fileTypeFor } from "./classifier";
import type { DocumentFileType } from "./types";

/** Erkennt den Dateityp am Inhalt (für Dateien ohne oder mit unbekannter Endung, z. B. wenn Endungen ausgeblendet
 *  und dabei entfernt wurden). `head` = die ersten Bytes der Datei (bis 64 KB). Gleiche Regeln wie
 *  `DocumentFileType.sniff` in Swift. Office-Dateien sind ZIPs; „word/“ bzw. „ppt/“ in den Dateinamen der
 *  ersten Einträge unterscheidet docx und pptx. */
export function sniffType(head: Uint8Array): DocumentFileType | null {
  const b = (i: number) => head[i] ?? 0;
  if (head.length >= 5 && b(0) === 0x25 && b(1) === 0x50 && b(2) === 0x44 && b(3) === 0x46 && b(4) === 0x2d) return "pdf";
  if (b(0) === 0x89 && b(1) === 0x50 && b(2) === 0x4e && b(3) === 0x47) return "image";
  if (b(0) === 0xff && b(1) === 0xd8 && b(2) === 0xff) return "image";
  if (b(0) === 0x47 && b(1) === 0x49 && b(2) === 0x46 && b(3) === 0x38) return "image";
  if (b(0) === 0x42 && b(1) === 0x4d && head.length > 14) return "image";
  if ((b(0) === 0x49 && b(1) === 0x49 && b(2) === 0x2a && b(3) === 0) || (b(0) === 0x4d && b(1) === 0x4d && b(2) === 0 && b(3) === 0x2a)) return "image";
  if (b(0) === 0x52 && b(1) === 0x49 && b(2) === 0x46 && b(3) === 0x46 && b(8) === 0x57 && b(9) === 0x45 && b(10) === 0x42 && b(11) === 0x50) return "image";
  if (b(0) === 0x50 && b(1) === 0x4b && b(2) === 0x03 && b(3) === 0x04) {
    const text = Buffer.from(head).toString("latin1");
    if (text.includes("ppt/")) return "pptx";
    if (text.includes("word/")) return "docx";
  }
  return null;
}

/** Dateityp einer Datei: Endung zuerst, sonst Inhalt (nur bei fehlender oder unbekannter Endung). */
export function detectFileType(fullPath: string, name: string): DocumentFileType | null {
  const byName = fileTypeFor(name);
  if (byName) return byName;
  const ext = name.includes(".") ? name.split(".").pop()!.toLowerCase() : "";
  // Bekannte Fremdformate (txt, zip, mp4 …) nicht aufwendig lesen; leere Endung oder reine Zahlen/Kurzstücke („v1.2“) schon.
  if (ext && /^[a-z]{2,5}$/.test(ext) && !/^\d/.test(ext)) return null;
  let fd: number | null = null;
  try {
    fd = fs.openSync(fullPath, "r");
    const buf = Buffer.alloc(65536);
    const n = fs.readSync(fd, buf, 0, buf.length, 0);
    return sniffType(buf.subarray(0, n));
  } catch { return null; } finally { if (fd !== null) try { fs.closeSync(fd); } catch { /* ignore */ } }
}
