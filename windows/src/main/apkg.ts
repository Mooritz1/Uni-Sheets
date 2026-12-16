// Anki-Paket (.apkg) lesen: ZIP mit `collection.anki21`/`collection.anki2` (SQLite). Rein lokal, ohne Netz.
import fs from "node:fs";
import path from "node:path";
import JSZip from "jszip";
import { ankiNotesToCards } from "../core/cards/cardio";

export interface ApkgResult { cards: ReturnType<typeof ankiNotesToCards>["cards"]; withMedia: number; skipped: number; error?: string }

export async function readApkg(file: string): Promise<ApkgResult> {
  const empty = { cards: [], withMedia: 0, skipped: 0 };
  let zip: JSZip;
  try { zip = await JSZip.loadAsync(fs.readFileSync(file)); } catch { return { ...empty, error: "Die Datei ist kein gültiges Anki-Paket." }; }
  const entry = zip.file("collection.anki21") ?? zip.file("collection.anki2");
  if (!entry) {
    return { ...empty, error: zip.file("collection.anki21b") ? "Dieses Paket nutzt das neue Anki-Format. In Anki beim Export „Support older Anki versions“ (ältere Versionen unterstützen) einschalten und erneut exportieren." : "Im Paket fehlt die Kartensammlung." };
  }
  const data = await entry.async("uint8array");
  const wasmPath = path.join(path.dirname(require.resolve("sql.js")), "sql-wasm.wasm");
  const initSqlJs = (await import("sql.js")).default;
  const SQL = await initSqlJs({ wasmBinary: fs.readFileSync(wasmPath) as unknown as ArrayBuffer });
  const db = new SQL.Database(data);
  try {
    const res = db.exec("select flds, tags from notes order by id");
    const rows = (res[0]?.values ?? []).map((v) => ({ flds: String(v[0] ?? ""), tags: String(v[1] ?? "") }));
    return ankiNotesToCards(rows);
  } catch (e: any) {
    return { ...empty, error: `Sammlung nicht lesbar: ${e?.message ?? e}` };
  } finally { db.close(); }
}
