// Dateien mit gleichem Inhalt wiedererkennen (Inhalts-Hash) und Einträge auf neue Pfade umziehen.
// Spiegel: `ModuleAnalysisEngine.sameContent` und `.relocated` in Swift.
import type { FileFingerprint, IndexedDocument } from "../types";
import { overviewTopicTitles } from "./analyzer";
import { resolveTitle, sequenceNumber } from "./identity";

/** Gleicher Inhalt wie im Index? Mit Hash über den Hash, bei älteren Einträgen ohne Hash über den Fingerabdruck. */
export const sameContent = (d: IndexedDocument, hash: string | null | undefined, fp: FileFingerprint): boolean =>
  d.contentHash ? d.contentHash === hash : d.fingerprint.size === fp.size && d.fingerprint.modifiedAt === fp.modifiedAt;

const baseName = (p: string) => p.split("/").pop()!;

/**
 * Eintrag mit gleichem Inhalt unter neuem Pfad bzw. Fingerabdruck. Nach einer Umbenennung folgen Titel (soweit er aus
 * dem Dateinamen stammt) und Nummer dem neuen Namen.
 * shortcut: Die Art (Übung, Vorlesung …) bleibt; erst „Modul neu analysieren“ bestimmt sie nach einem Ordnerwechsel neu.
 */
export function relocatedDocument(old: IndexedDocument, to: { relativePath: string; fingerprint: FileFingerprint; contentHash?: string; moduleName: string }): IndexedDocument {
  const doc: IndexedDocument = { ...old, relativePath: to.relativePath, fingerprint: to.fingerprint, ...(to.contentHash ? { contentHash: to.contentHash } : {}) };
  const fileName = baseName(to.relativePath);
  if (fileName === baseName(old.relativePath)) return doc;
  const kind = old.kind ?? "other";
  const t = resolveTitle({ fileName, moduleName: to.moduleName, kind, metadataTitle: null, contentCandidates: [old.title],
    taskTitles: (old.notes?.tasks ?? []).map((x) => x.title), topicTitles: overviewTopicTitles(old.topics), keywords: old.keywords });
  if (t.source === "fileName" || old.titleSource === "fileName") { doc.displayTitle = t.title; doc.titleSource = t.source; }
  doc.sequenceNumber = sequenceNumber(fileName, kind);
  return doc;
}
