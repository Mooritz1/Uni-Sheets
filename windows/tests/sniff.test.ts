import { describe, expect, it } from "vitest";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { scanFolder, noHiddenCheck } from "../src/core/scanner";
import { sniffType } from "../src/core/sniff";
import { makePDF } from "./helpers";

describe("Dateityp am Inhalt (Endungen entfernt)", () => {
  it("erkennt PDF, Bilder und Office-ZIPs ohne Endung", () => {
    expect(sniffType(Buffer.from("%PDF-1.7\n"))).toBe("pdf");
    expect(sniffType(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0, 0]))).toBe("image");
    expect(sniffType(Buffer.from([0xff, 0xd8, 0xff, 0xe0]))).toBe("image");
    expect(sniffType(Buffer.concat([Buffer.from([0x50, 0x4b, 3, 4]), Buffer.from("[Content_Types].xml ppt/slides/slide1.xml")]))).toBe("pptx");
    expect(sniffType(Buffer.concat([Buffer.from([0x50, 0x4b, 3, 4]), Buffer.from("word/document.xml")]))).toBe("docx");
    expect(sniffType(Buffer.from("just some text"))).toBeNull();
  });

  it("Scanner nimmt Dateien ohne Endung als Dokumente auf, Textdateien nicht", () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "us-sniff-"));
    fs.mkdirSync(path.join(root, "Modul"));
    fs.writeFileSync(path.join(root, "Modul", "Vorlesung 1"), makePDF([[{ text: "Hallo" }]]));
    fs.writeFileSync(path.join(root, "Modul", "Notiz"), "kein Dokument");
    fs.writeFileSync(path.join(root, "Modul", "x.txt"), "%PDF-1.4 (falsch benannt, bekannte Fremdendung)");
    const scan = scanFolder(root, 4, noHiddenCheck);
    const names = scan.children[0].children.map((c) => `${c.name}:${c.fileType}`);
    expect(names).toEqual(["Vorlesung 1:pdf"]);
  });
});
