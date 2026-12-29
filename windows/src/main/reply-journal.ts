// Zwischenstand der KI-Auswertung: Antworten einer noch nicht fertigen Datei, damit ein unterbrochener Lauf an derselben
// Stelle weitermacht statt von vorn. Liegt in `Cache/KI/<Dokument-ID>.json` und verschwindet, sobald die Datei fertig ist.
// Spiegel: `UniSheets/LocalAI/ReplyJournal.swift`.
import { createHash } from "node:crypto";
import type { ReplyMemory } from "../core/localai";
import type { IndexedDocument } from "../core/types";
import type { JSONStore } from "./store";

export type JournalStore = Pick<JSONStore, "read" | "write" | "delete">;
interface JournalFile { source: string; replies: Record<string, string> }

export const sha256Text = (text: string) => createHash("sha256").update(text).digest("hex");
const fileOf = (documentID: string) => `Cache/KI/${documentID}.json`;

export class ReplyJournal implements ReplyMemory {
  private data: JournalFile;
  /** Zuletzt gelieferte Antwort: Scheitert ihre Verarbeitung, darf sie nicht wiederkommen. */
  private last: string | null = null;

  constructor(private store: JournalStore, private documentID: string, source: string) {
    const saved = store.read<JournalFile>(fileOf(documentID));
    this.data = saved?.source === source && saved.replies ? saved : { source, replies: {} };
  }
  /** Der Zwischenstand gilt nur für genau diesen Dateiinhalt. */
  static open(store: JournalStore, doc: IndexedDocument) {
    return new ReplyJournal(store, doc.id, doc.contentHash ?? `${doc.fingerprint.size}|${doc.fingerprint.modifiedAt}`);
  }
  static remove(store: JournalStore, documentID: string) { store.delete(fileOf(documentID)); }

  get(request: string): string | null {
    const key = sha256Text(request), hit = this.data.replies[key] ?? null;
    this.last = hit === null ? null : key;
    return hit;
  }
  set(request: string, reply: string) {
    this.last = sha256Text(request);
    this.data.replies[this.last] = reply;
    this.store.write(fileOf(this.documentID), this.data);
  }
  /** Auswertung gescheitert: die letzte Antwort beim nächsten Versuch neu anfragen. */
  dropLast() {
    if (!this.last) return;
    delete this.data.replies[this.last];
    this.last = null;
    this.store.write(fileOf(this.documentID), this.data);
  }
}
