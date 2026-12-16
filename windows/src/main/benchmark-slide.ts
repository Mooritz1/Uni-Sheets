// Seitenbild der Probe-Unterlage für den Modell-Vergleich (Spiegel: `LocalAIBenchmark.slideJPEG` auf dem Mac).
// Die Wheatstone-Brücke steht nur im Bild, nicht im Text: so zählt, ob das Modell Bilder wirklich liest.

/** 1200 × 800 px, JPEG als Base64 (ohne data:-Präfix). */
export async function benchmarkSlideJPEG(): Promise<string> {
  const { createCanvas } = await import("@napi-rs/canvas");
  const c = createCanvas(1200, 800);
  const g = c.getContext("2d");
  g.fillStyle = "#ffffff"; g.fillRect(0, 0, 1200, 800);
  g.fillStyle = "#000000"; g.strokeStyle = "#000000"; g.textBaseline = "top";
  const font = (size: number, bold = false) => `${bold ? "bold " : ""}${size}px Arial, "Segoe UI", Helvetica, sans-serif`;
  const text = (s: string, x: number, y: number, size: number, bold = false) => { g.font = font(size, bold); g.fillStyle = "#000000"; g.fillText(s, x, y); };
  text("Wheatstone-Brücke", 60, 40, 54, true);
  g.lineWidth = 4;
  const top = [330, 190], left = [150, 400], right = [510, 400], bottom = [330, 610];
  g.beginPath();
  for (const [a, b] of [[top, left], [top, right], [left, bottom], [right, bottom], [left, right]]) { g.moveTo(a[0], a[1]); g.lineTo(b[0], b[1]); }
  g.stroke();
  for (const [label, x, y] of [["R1", 205, 265], ["R2", 410, 265], ["R3", 205, 495], ["R4", 410, 495]] as const) {
    g.fillStyle = "#ffffff"; g.fillRect(x, y, 70, 44); g.strokeRect(x, y, 70, 44);
    text(label, x + 14, y + 6, 26, true);
  }
  g.beginPath(); g.arc(330, 400, 35, 0, Math.PI * 2); g.fillStyle = "#ffffff"; g.fill(); g.stroke();
  text("V", 318, 384, 30, true);
  text("Abgleich: R1 / R2 = R3 / R4", 620, 250, 34);
  text("Dann ist die Brückenspannung", 620, 330, 30);
  text("U_B = 0 V.", 620, 372, 30);
  text("Anwendung: unbekannten", 620, 460, 30);
  text("Widerstand genau messen.", 620, 502, 30);
  const anyC = c as any;
  const buf: Buffer = typeof anyC.encode === "function" ? Buffer.from(await anyC.encode("jpeg", 85)) : anyC.toBuffer("image/jpeg", 85);
  return buf.toString("base64");
}
