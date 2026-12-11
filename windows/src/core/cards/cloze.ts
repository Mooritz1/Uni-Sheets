/** Lückentext im Anki-Format: `{{c1::Antwort::Hinweis}}`. */
export interface Seg { text: string; kind: "plain" | "hidden" | "revealed" }
const RE = /\{\{c(\d+)::(.*?)(?:::(.*?))?\}\}/gs;

export function clozeNumbers(text: string): number[] {
  const out = new Set<number>();
  for (const m of text.matchAll(RE)) out.add(Number(m[1]));
  return [...out].sort((a, b) => a - b);
}

/** Karte `ord` (0-basiert, Index in `clozeNumbers`) als Segmente; `reveal` zeigt die Antwort. */
export function renderCloze(text: string, ord: number, reveal: boolean): Seg[] {
  const active = clozeNumbers(text)[ord];
  const segs: Seg[] = [];
  let last = 0;
  const push = (t: string, kind: Seg["kind"]) => { if (t) segs.push({ text: t, kind }); };
  for (const m of text.matchAll(RE)) {
    push(text.slice(last, m.index), "plain");
    const n = Number(m[1]);
    if (n === active) push(reveal ? m[2] : m[3] ? `[${m[3]}]` : "[…]", reveal ? "revealed" : "hidden");
    else push(m[2], "plain");
    last = (m.index ?? 0) + m[0].length;
  }
  push(text.slice(last), "plain");
  return segs;
}
export const stripCloze = (text: string) => text.replace(RE, (_m, _n, a) => a);
export const segsToText = (s: Seg[]) => s.map((x) => x.text).join("");
