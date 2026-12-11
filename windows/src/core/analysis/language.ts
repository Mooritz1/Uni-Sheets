// Leichtgewichtige Sprachverarbeitung ohne native Modelle (Ersatz für NaturalLanguage auf macOS).
export interface WordToken { surface: string; term: string; isCandidate: boolean; isNoun: boolean }
export type Lang = "de" | "en";

const DE_STOP = `aber alle allem allen aller alles als also am an ander andere anderen anderer anderes auch auf aus bei bin bis bist da dadurch daher damit dann dass dass dazu dein deine dem den der des dessen deshalb die dies diese diesem diesen dieser dieses doch dort du durch ein eine einem einen einer eines einmal er es etwas euch euer für gegen gewesen hab habe haben hat hatte hier hin hinter ich ihm ihn ihr ihre im in indem ins ist jede jedem jeden jeder jedes jedoch jetzt kann kein keine können könnte machen man manche mehr mein meine mit muss müssen nach nachdem nicht nichts noch nun nur ob oder ohne sehr sein seine sich sie sind so solche soll sollen sollte sondern sonst über um und uns unser unter vom von vor während war waren warum was weil weiter welche wenn werden wie wieder will wir wird wirst wo wollen wollte würde würden zu zum zur zwar zwischen bzw ggf vgl usw etc sog siehe beispiel beispiele folgt folgende folgenden teil kapitel folie seite abbildung abb tabelle vorlesung übung aufgabe lösung semester prof dr`.split(/\s+/);
const EN_STOP = `a about above after again all also am an and any are as at be because been before being below between both but by can could did do does doing down during each few for from further had has have having he her here hers him his how i if in into is it its just me more most my no nor not now of off on once only or other our out over own same she should so some such than that the their theirs them then there these they this those through to too under until up very was we were what when where which while who whom why will with would you your slide page figure table example lecture exercise`.split(/\s+/);
// Vorlesungs-„Rauschen“ (Spiegel von `StopWords.lectureNoise` in Swift): taucht in jeder Folie auf, ist aber nie ein Fachbegriff.
const NOISE = `folie folien seite seiten abbildung abbildungen abb bild bilder tabelle tabellen tab quelle quellen literatur hinweis hinweise inhalt inhalte gliederung agenda überblick übersicht zusammenfassung fortsetzung forts uni universität hochschule sose wise ws ss vl slides lecture chapter outline fig figure table source sources summary overview contents ergebnis beispielsweise bzgl inkl evtl bsp zb dh ca`.split(/\s+/);
const STOP = new Set([...DE_STOP, ...EN_STOP, ...NOISE]);

export const isStopWord = (w: string) => STOP.has(w.toLowerCase());

export function dominantLanguage(text: string): Lang {
  const sample = text.slice(0, 20000).toLowerCase().split(/[^a-zäöüß]+/).filter(Boolean);
  let de = 0, en = 0;
  const deSet = new Set(["der", "die", "das", "und", "ist", "nicht", "ein", "eine", "mit", "von", "zu", "auf", "für", "wird", "werden", "sich", "auch", "dem", "den"]);
  const enSet = new Set(["the", "and", "is", "of", "to", "in", "that", "for", "with", "are", "this", "as", "on", "be", "by", "it"]);
  for (const w of sample) { if (deSet.has(w)) de++; if (enSet.has(w)) en++; }
  return en > de ? "en" : "de";
}

/** Satzgrenzen: Punkt/!/? + Leerzeichen; Abkürzungen („z. B.“, „d. h.“) werden nicht getrennt. */
export function sentences(text: string): string[] {
  const abbr = /(?:\bz\.\s?B|\bd\.\s?h|\bu\.\s?a|\bbzw|\bggf|\bvgl|\bca|\bNr|\bAbb|\bProf|\bDr|\betc|\busw|\bvs|\bFig)\.$/i;
  const out: string[] = [];
  let cur = "";
  for (const part of text.split(/(?<=[.!?])\s+/)) {
    cur = cur ? cur + " " + part : part;
    if (abbr.test(part)) continue;
    out.push(cur.trim());
    cur = "";
  }
  if (cur.trim()) out.push(cur.trim());
  return out.filter(Boolean);
}

/** Grobes Stemming (Plural-/Flexionsendungen), damit „Sensor/Sensoren“ zusammenfallen. */
export function stem(lower: string, lang: Lang): string {
  let t = lower;
  if (lang === "de") {
    for (const suf of ["ungen", "heiten", "keiten", "innen", "en", "er", "es", "e", "n", "s"]) {
      if (t.length - suf.length >= 4 && t.endsWith(suf)) { t = t.slice(0, -suf.length); break; }
    }
  } else {
    for (const suf of ["ies", "es", "s"]) {
      if (t.length - suf.length >= 4 && t.endsWith(suf)) { t = suf === "ies" ? t.slice(0, -3) + "y" : t.slice(0, -suf.length); break; }
    }
  }
  return t;
}

const WORD = /[\p{L}\p{N}][\p{L}\p{N}'’-]*/gu;

export function tokenize(units: string[], lang: Lang): WordToken[][] {
  return units.map((unit) => {
    const tokens: WordToken[] = [];
    let first = true;
    for (const m of unit.matchAll(WORD)) {
      const surface = m[0].replace(/^[-'’]+|[-'’]+$/g, "");
      const atStart = first; first = false;
      if (surface.length < 2 || !/\p{L}/u.test(surface)) continue;
      const lower = surface.toLowerCase();
      const isStop = STOP.has(lower);
      const capitalized = /^\p{Lu}/u.test(surface);
      const acronym = surface.length >= 2 && surface.length <= 6 && /^[\p{Lu}\d]+$/u.test(surface) && /\p{L}/u.test(surface);
      // Deutsch: Großschreibung = Nomen-Signal (Satzanfang ausgenommen, wenn kein Fachwort erkennbar).
      const isNoun = lang === "de" ? (capitalized && !(atStart && surface.length < 4)) || acronym : acronym || capitalized || surface.length >= 6;
      const isCandidate = !isStop && (isNoun || acronym) && surface.length >= 3 && !/^\d+$/.test(surface);
      tokens.push({ surface, term: stem(lower, lang), isCandidate, isNoun });
    }
    return tokens;
  });
}
