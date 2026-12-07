import { lectureNumber } from "../classifier";
import type { DocumentKind, TitleSource } from "../types";
import { type ExtractedPage } from "./extracted";
import { isOrganisational, isPageArtifact, titleFromFileName } from "./structurer";

const NB = "(?<![a-zäöü])";
const NA = "(?![a-zäöü])";
const solutionRe = new RegExp(`${NB}(musterlösung|musterloesung|lösungsvorschlag|loesungsvorschlag|lösungen|loesungen|lösung|loesung|losung|solutions?|lsg)${NA}`, "i");
const examRe = /(?<![a-zäöü])(altklausur|probeklausur|klausur|exam|prüfung|pruefung|pruefungsaufgaben)/i;
const examExclusionRe = /(termin|plan|ergebnis|anmeldung|info|einsicht|organisation|hinweise)/i;
const organisationalRe = new RegExp(`${NB}(orga|organisatorisch\\w*|modulbeschreibung|modulhandbuch|syllabus|terminplan|prüfungsplan|pruefungsplan|semesterplan|zeitplan|ablaufplan|einführung ins modul|infos?|hinweise|merkblatt)${NA}`, "i");
const exerciseRe = new RegExp(`${NB}(übungsblatt|uebungsblatt|übungsaufgaben|uebungsaufgaben|übungen|uebungen|übung|uebung|ubung|aufgabenblatt|aufgaben|blatt|exercises?|sheet|tutorium|tutorial|hausübung|hausaufgabe|assignment|praktikum)${NA}`, "i");
const scriptRe = new RegExp(`${NB}(skript|script|lecture notes|vorlesungsskript|lehrbuch|buch)${NA}`, "i");
const lectureWordRe = new RegExp(`${NB}(vorlesung|vl|lecture|folien|slides)${NA}`, "i");

export function kindFromName(name: string): DocumentKind | null {
  if (solutionRe.test(name)) return "solution";
  if (examRe.test(name) && !examExclusionRe.test(name)) return "exam";
  if (organisationalRe.test(name)) return "organisational";
  if (exerciseRe.test(name)) return "exercise";
  if (scriptRe.test(name)) return "script";
  if (lectureNumber(name) !== null || lectureWordRe.test(name)) return "lecture";
  return null;
}

export const isPractice = (k: DocumentKind) => k === "exercise" || k === "solution" || k === "exam";

export function classifyKind(relativePath: string, firstPagesText: string, taskCount: number, slides: boolean, pageCount: number): DocumentKind {
  const comps = relativePath.split("/");
  const fileName = (comps[comps.length - 1] ?? relativePath).replace(/\.[^.]+$/, "");
  const folders = comps.slice(0, -1).join(" ");
  const nameKind = kindFromName(fileName);
  const folderKind = folders ? kindFromName(folders) : null;
  if (nameKind === "exercise" && folderKind && (folderKind === "solution" || folderKind === "exam")) return folderKind;
  if (nameKind) return nameKind;
  if (folderKind) return folderKind;
  const head = firstPagesText.slice(0, 3000);
  if (/(musterlösung|musterloesung|lösungsvorschlag|loesungsvorschlag|lösungshinweise|solution)/i.test(head)) return "solution";
  if (/(klausur|prüfung|pruefung|exam)/i.test(head) && /(bearbeitungszeit|hilfsmittel|erreichbare punkte|gesamtpunkt|matrikelnummer|punkte\s*:|unterschrift)/i.test(head)) return "exam";
  if (taskCount >= 2 && !slides) return "exercise";
  if (/^\s*(übungsblatt|übung|uebung|exercise sheet|aufgabenblatt)\s*\d/i.test(head)) return "exercise";
  if (slides) return "lecture";
  if (pageCount >= 40) return "script";
  if (lectureNumber(fileName) !== null) return "lecture";
  return "other";
}

export function sequenceNumber(fileName: string, kind: DocumentKind): number | null {
  const base = fileName.replace(/\.[^.]+$/, "");
  if (isPractice(kind) || kind === "other") {
    const m = /(?<![a-zäöü])(?:übungsblatt|uebungsblatt|übung|uebung|ubung|blatt|sheet|exercise|tutorium|aufgabenblatt|lösung|loesung|solution|lsg|assignment|hausaufgabe|hausübung|ü|ue)[\s_\-.]*0*(\d{1,2})(?!\d)/i.exec(base);
    if (m) return parseInt(m[1], 10);
  }
  const n = lectureNumber(base);
  if (n !== null) return n;
  if (isPractice(kind) && kind !== "exam") {
    const nums = [...base.matchAll(/(?<![\d.])0*(\d{1,2})(?![\d.])/g)].map((m) => parseInt(m[1], 10));
    if (nums.length === 1) return nums[0];
  }
  return null;
}

export const normalize = (s: string) => s.toLowerCase().normalize("NFD").replace(/\p{M}/gu, "").replace(/[^\p{L}\p{N}]+/gu, " ").trim();

const REMOVALS: RegExp[] = [
  /(?<![a-zäöü])(?:vl|vorlesung|lecture|lec|kapitel|kap|chapter|woche|week|einheit|session|termin|teil|part|folie|foliensatz)(?:[\s\-.]*(?:nr\.?\s*)?0*\d{1,3}(?!\d)|(?![\p{L}]))/giu,
  /(?<![a-zäöü])(?:übungsblatt|uebungsblatt|übungsaufgaben|übungen|uebungen|übung|uebung|ubung|aufgabenblatt|aufgaben|blatt|exercises?|sheet|tutorium|tutorial|hausübung|hausaufgabe|assignment|musterlösung|lösungsvorschlag|lösungen|lösung|loesung|solutions?|lsg|altklausur|probeklausur|klausur|exam)(?:[\s_\-.]*(?:nr\.?\s*)?0*\d{1,3}(?!\d))?(?![a-zäöü])/giu,
  /(?<!\d)\d{1,2}[.\-]\d{1,2}[.\-](?:\d{4}|\d{2})(?!\d)/g,
  /(?<!\d)(?:19|20)\d{2}[.\-]?\d{2}[.\-]?\d{2}(?!\d)/g,
  /(?<![a-zäöü])(?:ws|ss|wise|sose|sommersemester|wintersemester)[\s\-]*\d{2,4}(?:\s*\/\s*\d{2,4})?/gi,
  /(?<!\d)(?:19|20)\d{2}(?!\d)/g,
  /(?<![a-zäöü])(?:v\d+(?:\.\d+)?|version\s*\d*|final|neu|new|korr|korrigiert|update|updated|druck|druckversion|print|handout|handzettel|kopie|copy|komprimiert|compressed|annotiert|annotated)(?![a-zäöü])/gi,
  /(?<![a-zäöü])(?:folien|slides|skript|script|präsentation|praesentation|presentation|vorlesungsfolien|unterlagen|dokument|document|scan|datei|file|pdf)(?![a-zäöü])/gi,
  /(?<![\p{L}\d])\p{Lu}{1,5}-?\d{1,4}(?![\p{L}\d])/gu,
  /(?<![\p{L}\d-])(?:\d{1,3}|[a-zA-Z])(?![\p{L}\d-])/gu,
];

export function topicPart(raw: string, moduleName: string | null, isFileName = true): string | null {
  let text = isFileName ? raw.replace(/\.[^.]+$/, "") : raw;
  text = text.replace(/_+/g, " ").replace(/(\d)(\p{Lu}\p{Ll})/gu, "$1 $2");
  if (moduleName && moduleName.length >= 3) {
    const esc = moduleName.replace(/[.*+?^${}()|[\]\\]/g, "\\$&").replace(/\\? /g, "[\\s_\\-]+");
    text = text.replace(new RegExp(esc, "gi"), " ");
  }
  for (const r of REMOVALS) text = text.replace(r, " ");
  text = text.replace(/\(\s*\)|\[\s*\]/g, " ").replace(/\s+/g, " ")
    .replace(/^[\s\-–—:.,;+&|/]+|[\s\-–—:.,;+&|/]+$/g, "")
    .replace(/\s*([-–—:])\s*[-–—:]+\s*/g, " $1 ").replace(/\s+/g, " ").trim();
  const ws = text.split(" ").filter((w) => /\p{L}/u.test(w));
  const letters = [...text].filter((c) => /\p{L}/u.test(c)).length;
  if (letters < 4 || !ws.some((w) => [...w].filter((c) => /\p{L}/u.test(c)).length >= 4)) return null;
  if (moduleName && normalize(text) === normalize(moduleName)) return null;
  if (text === text.toLowerCase()) text = text.charAt(0).toUpperCase() + text.slice(1);
  return text;
}

export function isPlausibleContentTitle(text: string): boolean {
  const w = text.split(" ").filter(Boolean).length;
  if (w < 1 || w > 14 || text.length > 110) return false;
  if (/(prof\.|dr\.|dipl\.|m\.\s?sc|b\.\s?sc|universität|universitaet|university|hochschule|fakultät|fachbereich|institut|lehrstuhl|@|www\.|https?:|\bcopyright\b|©)/i.test(text)) return false;
  if (isOrganisational(text)) return false;
  const letters = [...text].filter((c) => /\p{L}/u.test(c)).length;
  return letters >= 4 && letters / Math.max(1, text.length) >= 0.55;
}

export function contentCandidates(pages: ExtractedPage[]): string[] {
  const lines: { text: string; size: number; order: number }[] = [];
  let order = 0;
  for (const page of pages.slice(0, 2)) {
    for (const line of page.lines.slice(0, 14)) {
      const text = line.text.trim();
      if (!text || isPageArtifact(text)) continue;
      lines.push({ text, size: line.isMarkedTitle ? line.fontSize + 100 : line.fontSize, order: order++ });
    }
    if (lines.length >= 3) break;
  }
  return lines.sort((a, b) => b.size - a.size || a.order - b.order).map((l) => l.text);
}

export function examTerm(name: string): string | null {
  const m = /(?<![a-zäöü])(ws|ss|wise|sose|wintersemester|sommersemester)[\s_\-]*(\d{2,4}(?:\s*\/\s*\d{2,4})?)/i.exec(name);
  if (m) return `${m[1].toLowerCase().startsWith("w") ? "WS" : "SS"} ${m[2].replace(/ /g, "")}`;
  const y = /(?<!\d)((?:19|20)\d{2})(?!\d)/.exec(name);
  return y ? y[1] : null;
}

export function resolveTitle(p: {
  fileName: string; moduleName: string | null; kind: DocumentKind; metadataTitle: string | null;
  contentCandidates: string[]; taskTitles: string[]; topicTitles: string[]; keywords: string[];
}): { title: string; source: TitleSource } {
  if (p.kind === "exam") {
    const base = p.fileName.replace(/\.[^.]+$/, "");
    const term = examTerm(base);
    const topic = topicPart(base, p.moduleName);
    if (topic) return { title: term ? `${topic} (${term})` : topic, source: "fileName" };
    if (term) return { title: `Klausur ${term}`, source: "fileName" };
  }
  const fromName = topicPart(p.fileName, p.moduleName);
  if (fromName) return { title: fromName, source: "fileName" };
  const meta = p.metadataTitle ? topicPart(p.metadataTitle, p.moduleName, false) : null;
  if (meta) return { title: meta, source: "metadata" };
  if (isPractice(p.kind)) {
    const titled = p.taskTitles.filter(Boolean);
    if (titled.length) return { title: titled.slice(0, 2).join(" · "), source: "content" };
  }
  for (const c of p.contentCandidates) {
    const cleaned = topicPart(c, p.moduleName, false);
    if (cleaned && isPlausibleContentTitle(cleaned)) return { title: cleaned, source: "content" };
  }
  const topics = p.topicTitles.filter((t) => t !== "Einleitung" && isPlausibleContentTitle(t));
  if (topics.length && !isPractice(p.kind)) return { title: topics.slice(0, 2).join(" · "), source: "content" };
  const terms = p.keywords.slice(0, 2).map((k) => k.charAt(0).toUpperCase() + k.slice(1));
  if (terms.length) return { title: terms.join(" · "), source: "keywords" };
  return { title: titleFromFileName(p.fileName), source: "fileName" };
}
