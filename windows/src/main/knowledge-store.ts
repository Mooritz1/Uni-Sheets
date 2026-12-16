// Modul-Wissen auf der Platte: `Kontext/…/Modul.md` im Datenordner (nie im Modulordner, nie im Repo).
// Lesen für den Modul-Chat, Schreiben für „Merken“ und den Nachtlauf (atomar). Spiegel: `ModuleKnowledge.locate/read/write`.
import fs from "node:fs";
import path from "node:path";
import { KNOWLEDGE_FOLDER, knowledgeRelPath } from "../core/localai";
import type { BubbleNode } from "../core/types";

export class KnowledgeStore {
  constructor(private dataDir: string, private nodes: () => Record<string, BubbleNode>) {}

  get folder() { return path.join(this.dataDir, KNOWLEDGE_FOLDER); }

  private manifest(): unknown {
    try { return JSON.parse(fs.readFileSync(path.join(this.folder, "manifest.json"), "utf8")); } catch { return null; }
  }

  file(moduleID: string): string {
    return path.join(this.folder, ...knowledgeRelPath(moduleID, this.manifest(), this.nodes()));
  }

  read(moduleID: string): string | null {
    try { return fs.readFileSync(this.file(moduleID), "utf8"); } catch { return null; }
  }

  write(moduleID: string, text: string) {
    const file = this.file(moduleID);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    const tmp = `${file}.${process.pid}.tmp`;
    fs.writeFileSync(tmp, `${text.trim()}\n`, "utf8");
    fs.renameSync(tmp, file);
  }
}
