import type { ExtractedPage, TextPosition } from "./extracted";
import { isFormula as kpIsFormula } from "./keypoints";
import { isCaptionLine, isNoiseTerm } from "./noise";
import { boilerplateKey, stripBullet } from "./structurer";

export interface FoundFormula { expression: string; label?: string; symbols: string[]; position: TextPosition }
const REL = new Set([..."=≈≤≥≠∝⇔≡≙"]);
const MATH = new Set([..."+-−*/^·×÷√∑∏∫∂∆Δπ±∞∈()[]_²³⁻¹⁰⁴⁵⁶⁷⁸⁹₀₁₂₃₄₅₆₇₈₉αβγδεηθλμνρστφχψωΩ"]);
const hasRel = (s: string) => [...s].some((c) => REL.has(c));
const letters = (s: string) => [...s].filter((c) => /\p{L}/u.test(c)).length;

function split(text: string): { expression: string; label?: string } | null {
  if (!hasRel(text)) return null;
  const colon = text.indexOf(":");
  if (colon >= 0) {
    const head = text.slice(0, colon).trim(), tail = text.slice(colon + 1).trim();
    const hw = head.split(" ").filter(Boolean);
    if (!hasRel(head) && hasRel(tail) && letters(head) >= 4 && hw.length >= 1 && hw.length <= 6) return { expression: tail, label: head };
  }
  return { expression: text };
}

function isFormulaLine(text: string): boolean {
  if (text.length < 3 || text.length > 180) return false;
  if (/(https?:\/\/|www\.|@|\bseite\b|\bpage\b)/i.test(text)) return false;
  const chars = [...text];
  const ri = chars.findIndex((c) => REL.has(c));
  if (ri < 0) return false;
  const left = chars.slice(0, ri).join("").trim(), right = chars.slice(ri + 1).join("").trim();
  if (!left || !right || left.length > 40) return false;
  if (!/[\p{L}\p{N}]/u.test(left) || !/[\p{L}\p{N}]/u.test(right)) return false;
  if (/\d{1,2}\.\d{1,2}\.\d{2,4}/.test(text)) return false;
  const longWords = text.split(/[^\p{L}]+/u).filter((w) => w.length >= 4).length;
  const mathCount = chars.filter((c) => MATH.has(c) || REL.has(c)).length;
  if (text.endsWith(".") && longWords > 6) return false;
  const leftIsSymbol = left.length <= 12 && left.split(" ").filter(Boolean).length <= 3;
  if (kpIsFormula(text)) return leftIsSymbol || mathCount >= 3;
  return leftIsSymbol && (longWords <= 3 || mathCount >= 2);
}

function labelCandidate(line: string): string | null {
  const t = line.trim();
  if (!t || hasRel(t)) return null;
  const w = t.split(" ").filter(Boolean).length;
  if (w < 1 || w > 7 || letters(t) < 4) return null;
  if (/[.?,]$/.test(t)) return null;
  const cleaned = stripBullet(t).replace(/[\s:]+$/, "");
  return /^[\p{Lu}\p{N}]/u.test(cleaned) ? cleaned : null;
}

export function symbolDescriptions(line: string): string[] {
  let text = line.trim().replace(/^(mit|wobei|where|with|und|dabei ist|dabei sind)\s+/i, "");
  const pieces = text.split(/[,;]/).map((p) => p.trim()).filter(Boolean);
  const out: string[] = [];
  for (const piece of pieces) {
    const m = /^([\p{L}][\p{L}\d_'’ˆ^]{0,5}(?:\s?\([^)]{1,6}\))?)\s*(?::|=|…|\.{2,}|–|—|\s-\s|\bist\b|\bsind\b|\bdie\b|\bder\b|\bdas\b)\s*(\p{L}[^=≈]{2,70})$/u.exec(piece);
    if (!m) return [];
    if (m[1].length > 8 || letters(m[2]) < 3) return [];
    out.push(`${m[1]}: ${m[2].trim()}`);
  }
  return out;
}

const normKey = (s: string) => s.toLowerCase().replace(/\s+/g, "").replace(/·/g, "*").replace(/×/g, "*").replace(/−/g, "-");
const clean = (s: string) => s.replace(/\s+/g, " ").replace(/^[\s,;]+|[\s,;]+$/g, "");

export function extractFormulas(pages: ExtractedPage[], boiler: Set<string> = new Set(), limit = 80): FoundFormula[] {
  const result: FoundFormula[] = [];
  const seen = new Set<string>();
  for (const page of pages) {
    const lines = page.lines.map((l) => l.text.trim());
    for (let i = 0; i < lines.length; i++) {
      const text = lines[i];
      if (!text || boiler.has(boilerplateKey(text))) continue;
      const found = split(text);
      if (!found || !isFormulaLine(found.expression)) continue;
      let expression = found.expression, label = found.label;
      if (!label && i > 0) label = labelCandidate(lines[i - 1]) ?? undefined;
      let symbols: string[] = [];
      const inline = /[,;]?\s+(?:mit|wobei|where|with)\s+(.+)$/i.exec(expression);
      if (inline) {
        const parsed = symbolDescriptions(inline[1]);
        if (parsed.length) { symbols = symbols.concat(parsed); expression = expression.slice(0, inline.index).trim(); }
      }
      let j = i + 1;
      while (j < lines.length && symbols.length < 8) {
        const parsed = symbolDescriptions(lines[j]);
        if (!parsed.length) break;
        symbols = symbols.concat(parsed); j++;
      }
      const key = normKey(expression);
      if (key.length < 3 || seen.has(key)) continue;
      seen.add(key);
      result.push({ expression: clean(expression), label, symbols, position: { page: page.index, line: i } });
      if (result.length >= limit) return result;
    }
  }
  return result;
}

export function definitionEntry(text: string): { term: string; explanation: string } | null {
  if (isCaptionLine(text)) return null;
  const pre = /^(?:definition|def\.)\s*(?:\d+(?:\.\d+)*)?\s*[-–.:]\s*(.{8,})$/i.exec(text);
  if (pre) { const inner = definitionEntry(pre[1]); if (inner) return { term: inner.term, explanation: text }; }
  const patterns: RegExp[] = [
    /^(?:definition|def\.)\s*(?:\d+(?:\.\d+)*)?\s*\(([^)]{2,50})\)\s*[-–.:]?\s*(.+)$/i,
    /^(?:definition|def\.)\s*(?:\d+(?:\.\d+)*)?\s*[-–.:]\s*([^:]{2,40}?)\s*[-–:]\s+(.+)$/i,
    /^unter\s+(?:einem|einer|einen|dem|der|den|die|das)?\s*(.{2,50}?)\s+(?:versteht|verstehen)\s+(?:man|wir)\s+(.+)$/i,
    /^als\s+(.{2,50}?)\s+(?:bezeichnet|versteht|definiert)\s+man\s+(.+)$/i,
    /^(.{2,60}?)\s+(?:wird|werden)\s+als\s+(.{2,50}?)\s+(?:bezeichnet|definiert)/i,
    /^(?:ein|eine|der|die|das)?\s*([^,.:;]{2,50}?)\s+(?:ist|sind)\s+(?:definiert als\s+)?((?:ein|eine|einer|der|die|das|diejenige|derjenige|dasjenige|definiert)\b.+)$/i,
    /^(?:an?|the)?\s*([^,.:;]{2,50}?)\s+(?:is|are)\s+(?:defined as|called|known as)?\s*(.+)$/i,
    /^(\p{Lu}[^:–]{1,40}?)\s*(?::|\s–\s|\s-\s)\s*(\S.{14,})$/u,
  ];
  for (let i = 0; i < patterns.length; i++) {
    const m = patterns[i].exec(text);
    if (!m) continue;
    let term = i === 4 ? m[2] : m[1];
    term = term.replace(/^(ein|eine|einen|einem|einer|der|die|das|den|dem|the|an?)\s+/i, "").replace(/^[\s„“"'»«:,.]+|[\s„“"'»«:,.]+$/g, "");
    const w = term.split(" ").filter(Boolean).length;
    if (w < 1 || w > 6 || letters(term) < 2 || isNoiseTerm(term)) continue;
    if (/^\p{Ll}/u.test(term)) term = term.charAt(0).toUpperCase() + term.slice(1);
    return { term, explanation: text };
  }
  return null;
}
