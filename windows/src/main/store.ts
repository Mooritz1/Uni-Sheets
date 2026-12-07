import fs from "node:fs";
import path from "node:path";

/** JSON-Dateien mit atomaren Writes; beschädigte Dateien werden zu *.corrupt-<ts>.json umbenannt. */
export class JSONStore {
  constructor(public root: string) { fs.mkdirSync(root, { recursive: true }); }
  file(rel: string) { return path.join(this.root, rel); }
  read<T>(rel: string): T | null {
    const f = this.file(rel);
    try { return JSON.parse(fs.readFileSync(f, "utf8")) as T; }
    catch (e: any) {
      if (e?.code === "ENOENT") return null;
      try { fs.renameSync(f, f.replace(/\.json$/, `.corrupt-${Date.now()}.json`)); } catch { /* ignore */ }
      return null;
    }
  }
  write(rel: string, value: unknown) {
    const f = this.file(rel);
    fs.mkdirSync(path.dirname(f), { recursive: true });
    const tmp = f + ".tmp";
    fs.writeFileSync(tmp, JSON.stringify(value));
    fs.renameSync(tmp, f);
  }
  delete(rel: string) { try { fs.rmSync(this.file(rel), { force: true }); } catch { /* ignore */ } }
}
