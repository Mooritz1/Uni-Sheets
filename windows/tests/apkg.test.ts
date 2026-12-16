import { describe, expect, it } from "vitest";
import JSZip from "jszip";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { ankiNotesToCards, cleanAnkiField } from "../src/core/cards";
import { readApkg } from "../src/main/apkg";

describe("Anki-Paket", () => {
  it("wandelt Notizen in Karten, Bilder werden Platzhalter", () => {
    expect(cleanAnkiField('Skizze<br><img src="a%20b.png"> [sound:x.mp3]')).toBe("Skizze\n [Bild: a b.png]");
    const r = ankiNotesToCards([
      { flds: "Frage?\x1fAntwort", tags: "Mathe Analysis" },
      { flds: "Die {{c1::Ableitung}} von x²\x1fExtra", tags: "" },
      { flds: '<img src="b.jpg">\x1fBild', tags: "" },
      { flds: "\x1fnur Rückseite", tags: "" },
    ]);
    expect(r.cards.map((c) => c.type)).toEqual(["basic", "cloze", "basic"]);
    expect(r.cards[0].tags).toEqual(["Mathe", "Analysis"]);
    expect(r.cards[1].extra).toBe("Extra");
    expect(r.withMedia).toBe(1);
    expect(r.skipped).toBe(1);
  });

  it("liest eine echte SQLite-Sammlung aus dem ZIP", async () => {
    const initSqlJs = (await import("sql.js")).default;
    const SQL = await initSqlJs({ wasmBinary: fs.readFileSync(path.join(path.dirname(require.resolve("sql.js")), "sql-wasm.wasm")) as unknown as ArrayBuffer });
    const db = new SQL.Database();
    db.run("create table notes (id integer, flds text, tags text)");
    db.run("insert into notes values (1, ?, ?)", ["Hauptstadt?\x1fBerlin", " Geo "]);
    const zip = new JSZip(); zip.file("collection.anki2", db.export()); zip.file("media", "{}");
    const f = path.join(os.tmpdir(), `t-${Date.now()}.apkg`);
    fs.writeFileSync(f, await zip.generateAsync({ type: "nodebuffer" }));
    const r = await readApkg(f);
    expect(r.error).toBeUndefined();
    expect(r.cards).toEqual([{ type: "basic", front: "Hauptstadt?", back: "Berlin", tags: ["Geo"] }]);
    fs.rmSync(f);
  });
});
