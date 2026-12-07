let ctx: AudioContext | null = null;
const SOUNDS: Record<string, number[]> = {
  Glass: [1318, 1760], Tink: [2093], Hero: [523, 659, 784], Ping: [1568], Pop: [440], Purr: [196, 220], Submarine: [330, 247], Blow: [262, 196],
  Bottle: [392], Frog: [247, 330], Funk: [330, 392, 330], Morse: [880, 880, 880], Sosumi: [660, 494], Basso: [147],
};
export const SOUND_NAMES = Object.keys(SOUNDS);
/** Kurze Klänge per WebAudio (Ersatz für macOS-Systemsounds). */
export function playSignal(name: string) {
  try {
    ctx ??= new AudioContext();
    const notes = SOUNDS[name] ?? SOUNDS.Glass;
    notes.forEach((f, i) => {
      const o = ctx!.createOscillator(), g = ctx!.createGain();
      o.type = "sine"; o.frequency.value = f;
      const t0 = ctx!.currentTime + i * 0.18;
      g.gain.setValueAtTime(0.0001, t0); g.gain.exponentialRampToValueAtTime(0.25, t0 + 0.02); g.gain.exponentialRampToValueAtTime(0.0001, t0 + 0.9);
      o.connect(g).connect(ctx!.destination); o.start(t0); o.stop(t0 + 1);
    });
  } catch { /* kein Audio verfügbar */ }
}
