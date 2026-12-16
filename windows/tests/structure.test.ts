import { describe, expect, it } from "vitest";
import { fileTitle } from "../src/core/sync";
import { parseOutline, planKinds, sanitizeFolderName, uniqueName } from "../src/core/structure";

describe("Struktur anlegen (Entwurf → Ordner)", () => {
  it("liest Einrückung als Ebenen, auch mit Aufzählungszeichen", () => {
    const { nodes } = parseOutline("Inhalt\n  1. Semester\n    Mathe\n    - Physik\n  2. Semester\nPraxissemester\n  Mercedes");
    expect(nodes.map((n) => n.path.join("/"))).toEqual(["Inhalt", "Inhalt/1. Semester", "Inhalt/1. Semester/Mathe", "Inhalt/1. Semester/Physik", "Inhalt/2. Semester", "Praxissemester", "Praxissemester/Mercedes"]);
    expect(nodes.map((n) => n.depth)).toEqual([0, 1, 2, 2, 1, 0, 1]);
  });

  it("bestimmt die Art: Semester nach Namen, Kind eines Semesters = Modul, Markierung gewinnt", () => {
    const { nodes } = parseOutline("Inhalt\n  3. Semester\n    Regelungstechnik\n    Labor (Ordner)\n  Sonstiges (Modul)\nWS 24/25\n  Fach");
    expect(planKinds(nodes)).toEqual(["folder", "semester", "module", "folder", "module", "semester", "module"]);
    expect(nodes.find((n) => n.name === "Labor")?.explicit).toBe("folder");
  });

  it("bereinigt Namen und überspringt Dubletten und Leeres", () => {
    expect(sanitizeFolderName('A/B: "C"? ')).toBe("A-B- -C--");
    expect(sanitizeFolderName("..")).toBe("");
    const r = parseOutline("A\nA\n  \n..\nB");
    expect(r.nodes.map((n) => n.name)).toEqual(["A", "B"]);
    expect(r.skipped).toBe(2);
  });

  it("findet freie Dateinamen ohne etwas zu überschreiben", () => {
    const taken = new Set(["Skript.pdf", "Skript (2).pdf"]);
    expect(uniqueName("Skript.pdf", (n) => taken.has(n))).toBe("Skript (3).pdf");
    expect(uniqueName("Neu.pdf", (n) => taken.has(n))).toBe("Neu.pdf");
  });
});

describe("Dateiendungen ausblenden", () => {
  it("entfernt nur echte Endungen", () => {
    expect(fileTitle("Skript.pdf", true)).toBe("Skript");
    expect(fileTitle("Skript.pdf", false)).toBe("Skript.pdf");
    expect(fileTitle("Vorlesung 1.2 Teil.pptx", true)).toBe("Vorlesung 1.2 Teil");
    expect(fileTitle(".gitignore", true)).toBe(".gitignore");
    expect(fileTitle("Notiz", true)).toBe("Notiz");
  });
});
