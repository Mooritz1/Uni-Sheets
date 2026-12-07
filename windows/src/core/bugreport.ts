// Anonyme Fehlerberichte: entfernt Pfade, Dateinamen, E-Mail-Adressen, Benutzernamen und IDs.
export const REPO_ISSUES_URL = "https://github.com/Mooritz1/Uni-Sheets/issues/new";

export function sanitize(input: string, extraSecrets: string[] = []): string {
  let s = String(input ?? "");
  for (const secret of extraSecrets) if (secret && secret.length >= 3) s = s.split(secret).join("<entfernt>");
  s = s
    // Pfade bis zum Zeilenende bzw. Anführungszeichen/Klammer/Doppelpunkt entfernen: Ordnernamen dürfen Leerzeichen
    // enthalten, lieber etwas zu viel schwärzen als zu wenig.
    .replace(/[A-Za-z]:[\\/][^\r\n'"“”:*?<>|)\]]*/g, "<pfad>")                                           // Windows-Pfade
    .replace(/\\\\[^\r\n'"“”:*?<>|)\]]+/g, "<pfad>")                                                         // UNC
    .replace(/file:\/\/[^\r\n'"“”)\]]*/g, "<pfad>")
    .replace(/\/(?:Users|home|Volumes|var|private|tmp|mnt)\/[^\r\n'"“”:)\]]*/g, "<pfad>")                     // macOS/Linux
    .replace(/„[^“”"\r\n]*[“”"]/g, "„<name>“")                                                              // Namen in Anführungszeichen
    .replace(/“[^”\r\n]*”/g, "“<name>”")
    .replace(/[\w.+-]+@[\w-]+\.[\w.-]+/g, "<e-mail>")
    .replace(/\b[\w\- äöüÄÖÜß().]+\.(?:pdf|pptx?|docx?|png|jpe?g|heic|tiff?|webp|gif|bmp|txt|json)\b/gi, "<datei>")
    .replace(/\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b/gi, "<id>")
    .replace(/(token|password|passwort|secret|key)\s*[=:]\s*\S+/gi, "$1=<entfernt>");
  return s;
}

export interface BugReportInput {
  app: string; version: string; platform: string; osVersion?: string;
  title: string; message: string; stack?: string; logs: string[];
  userNote?: string;
}

export function buildReport(i: BugReportInput, secrets: string[] = []): { title: string; body: string } {
  const clean = (t?: string) => sanitize(t ?? "", secrets);
  const stack = clean(i.stack).split("\n").slice(0, 12).join("\n");
  const logs = i.logs.slice(-40).map((l) => clean(l)).join("\n");
  const body = [
    "> Anonymer Fehlerbericht – automatisch bereinigt (keine Pfade, Dateinamen, E-Mail-Adressen). Bitte vor dem Absenden kurz prüfen.",
    "",
    `**App:** ${i.app} ${i.version}`,
    `**System:** ${i.platform}${i.osVersion ? " " + i.osVersion : ""}`,
    "",
    "### Fehler",
    "```",
    clean(i.message),
    "```",
    stack ? ["### Stacktrace", "```", stack, "```"].join("\n") : "",
    logs ? ["### Protokoll (letzte Einträge)", "```", logs, "```"].join("\n") : "",
    i.userNote?.trim() ? ["### Anmerkung", clean(i.userNote)].join("\n") : "",
  ].filter(Boolean).join("\n");
  return { title: `[Bug] ${clean(i.title).slice(0, 90)}`, body };
}

/** Vorbefüllte GitHub-Issue-URL (Länge begrenzt, damit sie sicher im Browser öffnet). */
export function issueURL(report: { title: string; body: string }, maxLen = 7000): string {
  let body = report.body;
  const make = () => `${REPO_ISSUES_URL}?labels=bug&title=${encodeURIComponent(report.title)}&body=${encodeURIComponent(body)}`;
  let url = make();
  while (url.length > maxLen && body.length > 200) { body = body.slice(0, Math.floor(body.length * 0.8)) + "\n…(gekürzt, vollständiger Bericht als Datei speicherbar)"; url = make(); }
  return url;
}

/** Ringpuffer für Protokollzeilen (nur im Speicher; wird erst nach Abfrage verwendet). */
export class LogBuffer {
  private lines: string[] = [];
  constructor(private max = 300) {}
  add(level: "info" | "warn" | "error", msg: string) {
    this.lines.push(`${new Date().toISOString()} ${level.toUpperCase()} ${msg}`);
    if (this.lines.length > this.max) this.lines.splice(0, this.lines.length - this.max);
  }
  all() { return [...this.lines]; }
}
