import type { WordToken } from "./language";

export type TermVector = Map<string, number>;

export function inverseDocumentFrequency(docs: Set<string>[]): Map<string, number> {
  const df = new Map<string, number>();
  for (const d of docs) for (const t of d) df.set(t, (df.get(t) ?? 0) + 1);
  const n = docs.length;
  const out = new Map<string, number>();
  for (const [t, c] of df) out.set(t, Math.log((1 + n) / (1 + c)) + 1);
  return out;
}

export function tfidf(terms: string[], idf: Map<string, number>): TermVector {
  const tf = new Map<string, number>();
  for (const t of terms) tf.set(t, (tf.get(t) ?? 0) + 1);
  const v: TermVector = new Map();
  for (const [t, c] of tf) v.set(t, (1 + Math.log(c)) * (idf.get(t) ?? 1));
  return v;
}

export function cosine(a: TermVector, b: TermVector): number {
  if (!a.size || !b.size) return 0;
  const [small, large] = a.size < b.size ? [a, b] : [b, a];
  let dot = 0;
  for (const [t, w] of small) { const o = large.get(t); if (o !== undefined) dot += w * o; }
  if (dot <= 0) return 0;
  const norm = (m: TermVector) => Math.sqrt([...m.values()].reduce((s, x) => s + x * x, 0));
  return dot / (norm(a) * norm(b));
}

export function pageRank(weights: number[][], damping = 0.85, iterations = 40, tolerance = 1e-6): number[] {
  const n = weights.length;
  if (n === 0) return [];
  if (n === 1) return [1];
  const outSums = weights.map((r) => r.reduce((s, x) => s + x, 0));
  let scores = new Array(n).fill(1 / n);
  for (let it = 0; it < iterations; it++) {
    const next = new Array(n).fill((1 - damping) / n);
    let dangling = 0;
    for (let i = 0; i < n; i++) if (outSums[i] === 0) dangling += scores[i];
    const share0 = (damping * dangling) / n;
    for (let i = 0; i < n; i++) {
      next[i] += share0;
      if (outSums[i] === 0) continue;
      const share = (damping * scores[i]) / outSums[i];
      const row = weights[i];
      for (let j = 0; j < n; j++) if (row[j] > 0) next[j] += share * row[j];
    }
    let delta = 0;
    for (let i = 0; i < n; i++) delta += Math.abs(scores[i] - next[i]);
    scores = next;
    if (delta < tolerance) break;
  }
  const max = Math.max(...scores);
  return max > 0 ? scores.map((s) => s / max) : scores;
}

export function keywordTextRank(units: WordToken[][], window = 4): { term: string; score: number }[] {
  const index = new Map<string, number>();
  const terms: string[] = [];
  const freq: number[] = [];
  for (const unit of units) for (const t of unit) {
    if (!t.isCandidate) continue;
    const i = index.get(t.term);
    if (i !== undefined) freq[i]++; else { index.set(t.term, terms.length); terms.push(t.term); freq.push(1); }
  }
  if (!terms.length) return [];
  const limit = 1500;
  let allowed = terms.map((_, i) => i);
  if (terms.length > limit) allowed = allowed.sort((a, b) => freq[b] - freq[a]).slice(0, limit);
  allowed.sort((a, b) => a - b);
  const compact = new Map<number, number>();
  allowed.forEach((i, k) => compact.set(i, k));
  const weights = allowed.map(() => new Array(allowed.length).fill(0));
  for (const unit of units) {
    const ids: number[] = [];
    for (const t of unit) if (t.isCandidate) { const c = compact.get(index.get(t.term)!); if (c !== undefined) ids.push(c); }
    for (let p = 0; p < ids.length; p++) for (let q = p + 1; q < Math.min(ids.length, p + window); q++) {
      const a = ids[p], b = ids[q];
      if (a === b) continue;
      weights[a][b] += 1; weights[b][a] += 1;
    }
  }
  const scores = pageRank(weights);
  return allowed.map((i, k) => ({ term: terms[i], score: scores[k] * (1 + Math.log(freq[i]) * 0.15) }))
    .sort((a, b) => b.score - a.score || (a.term < b.term ? -1 : 1));
}

export function sentenceTextRank(vectors: TermVector[]): number[] {
  const n = vectors.length;
  if (n <= 1) return new Array(n).fill(1);
  const w = Array.from({ length: n }, () => new Array(n).fill(0));
  for (let i = 0; i < n; i++) for (let j = i + 1; j < n; j++) {
    const s = cosine(vectors[i], vectors[j]);
    if (s > 0.05) { w[i][j] = s; w[j][i] = s; }
  }
  return pageRank(w);
}
