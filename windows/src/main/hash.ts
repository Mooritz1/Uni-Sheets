import fs from "node:fs";
import { createHash } from "node:crypto";

/**
 * SHA-256 der kompletten Dateibytes, hexadezimal und kleingeschrieben; null, wenn die Datei nicht lesbar ist.
 * Liest in 1-MB-Stücken (speicherschonend). Spiegel: `ContentHash.sha256(of:)` in `UniSheets/Models/ModuleIndex.swift`.
 */
export async function sha256File(file: string): Promise<string | null> {
  const hash = createHash("sha256");
  try { for await (const chunk of fs.createReadStream(file, { highWaterMark: 1 << 20 })) hash.update(chunk as Buffer); } catch { return null; }
  return hash.digest("hex");
}
