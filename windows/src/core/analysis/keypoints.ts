import type { KeyPointKind } from "../types";
import { isCaptionLine, isNoiseTerm } from "./noise";

export function isFormula(text: string): boolean {
  const math = new Set([..."=≈≠≤≥∑∏∫√∂∆Δπ±×÷^→⇒∞∈"]);
  const chars = [...text];
  const symbolCount = chars.filter((c) => math.has(c)).length;
  if (symbolCount === 0 || !chars.some((c) => "=≈≤≥⇒→".includes(c))) return false;
  const letters = chars.filter((c) => /\p{L}/u.test(c)).length;
  const words = text.split(" ").filter((w) => w.length > 3 && /^\p{L}+$/u.test(w)).length;
  return letters / Math.max(1, chars.length) < 0.6 || words <= 3;
}

export function isDefinition(text: string): boolean {
  if (isCaptionLine(text)) return false; // „Abb. 1: …“ ist eine Bildunterschrift
  const label = /^([^:–]{1,40}?)\s*(?::|\s–\s|\s-\s)\s/.exec(text);
  if (label && isNoiseTerm(label[1])) return false; // „Beispiel 3: …“, „Hinweis: …“
  if (/^(definition|def\.)(\s*\d+(\.\d+)*)?\s*[:\-–.]?\s/i.test(text)) return true;
  let m = /^(?:ein|eine|der|die|das|unter)?\s*([^,.:;]{2,50}?)\s+(ist|sind)\s+(ein|eine|einer|der|die|das|definiert|diejenige|derjenige|dasjenige)\b/i.exec(text);
  if (m && m[1].split(" ").filter(Boolean).length <= 5) return true;
  if (/\b(versteht man|bezeichnet man|nennt man|wird als .{1,60}? bezeichnet|wird definiert als|ist definiert als|heißt man|spricht man von)\b/i.test(text)) return true;
  m = /^([^:–]{2,40}?)\s*(?::|\s–\s|\s-\s)\s*(\S.{14,})$/.exec(text);
  if (m && m[1].split(" ").filter(Boolean).length <= 4 && /^\p{Lu}/u.test(m[1].trim())) return true;
  if (/\b(is defined as|are defined as|refers to|is called|are called|is known as)\b/i.test(text)) return true;
  m = /^(?:an?|the)?\s*([^,.:;]{2,50}?)\s+(is|are)\s+(an?|the)\s/i.exec(text);
  return !!m && m[1].split(" ").filter(Boolean).length <= 4;
}

export function kindOf(text: string): KeyPointKind {
  if (isFormula(text)) return "formula";
  if (isDefinition(text)) return "definition";
  return "keyPoint";
}

export function bonus(text: string): number {
  let b = 0;
  if (isDefinition(text)) b += 0.25;
  if (/^(merke|wichtig|achtung|beachte|note|important|key point|fazit|kernaussage)\b/i.test(text)) b += 0.2;
  return Math.min(0.3, b);
}
