import type { DocumentFileType, ModuleMode, ScannedItem } from "./types";

const IMAGE_EXT = new Set(["png", "jpg", "jpeg", "heic", "tif", "tiff", "webp", "gif", "bmp"]);

export function fileTypeFor(name: string): DocumentFileType | null {
  const ext = name.split(".").pop()?.toLowerCase() ?? "";
  if (!name.includes(".")) return null;
  if (ext === "pdf") return "pdf";
  if (ext === "pptx") return "pptx";
  if (ext === "docx") return "docx";
  if (IMAGE_EXT.has(ext)) return "image";
  return null;
}

export const stripExtension = (name: string) => name.replace(/\.[^./\\]+$/, "");

/** „1. Semester“, „Semester 3“, „WS 23/24“, „SoSe 2024“, „3. Sem“ */
export function isSemester(name: string): boolean {
  return [
    /^\s*\d{1,2}\s*\.?\s*(semester|sem\.?)(?![a-zäöü])/i,
    /\bsemester\s*\d{1,2}\b/i,
    /^\s*(ws|wise|ss|sose)\s*\d{2,4}/i,
  ].some((r) => r.test(name));
}

/** „VL1“, „VL 02“, „Vorlesung 3“, „Lecture_4“, „Kapitel 5“, „L06“, „Woche 7“, „07 - …“ → Nummer oder null. */
export function lectureNumber(name: string): number | null {
  const base = stripExtension(name);
  const patterns = [
    /(?<![a-z])(?:vl|vorlesung|lecture|lec|kapitel|kap|chapter|woche|week|einheit|session|termin|teil)[\s_\-.]*0*(\d{1,3})(?!\d)/i,
    /^l[\s_-]?0*(\d{1,3})(?!\d)/i,
    /^0*(\d{1,3})[\s_\-.]+\D/i,
  ];
  for (const p of patterns) {
    const m = p.exec(base);
    if (m) return parseInt(m[1], 10);
  }
  return null;
}

export function detectMode(items: ScannedItem[]): ModuleMode {
  const relevant = items.filter((i) => i.isDirectory || i.fileType);
  if (relevant.length < 2) return "unstructured";
  const numbered = relevant.filter((i) => lectureNumber(i.name) !== null).length;
  return numbered >= 2 && numbered / relevant.length >= 0.5 ? "structured" : "unstructured";
}

export function isModule(item: ScannedItem, parentIsSemester: boolean): boolean {
  if (!item.isDirectory) return false;
  if (parentIsSemester) return true;
  const docs = item.children.filter((c) => c.fileType).length;
  const semesterChildren = item.children.filter((c) => c.isDirectory && isSemester(c.name)).length;
  return semesterChildren === 0 && docs >= 3;
}
