// Feder-Physik für den Bubble-Canvas (Port von BubblePhysics.swift, vereinfacht): Anker-Federn,
// Eltern-relative Anker (Kinder folgen), Drag, weiche Kreis-Kollisionen, Dämpfung.
export interface Body { id: string; x: number; y: number; vx: number; vy: number; r: number; ax: number; ay: number; parent?: string; ox?: number; oy?: number; held?: boolean; seed: number }

export interface PhysicsParams { stiffness: number; damping: number; collision: number; follow: number }
export const DEFAULTS: PhysicsParams = { stiffness: 38, damping: 7.5, collision: 120, follow: 55 };

/** Ein Schritt (dt in Sekunden). Liefert true, solange noch Bewegung stattfindet. */
export function step(bodies: Body[], dt: number, p: PhysicsParams = DEFAULTS): boolean {
  const byID = new Map(bodies.map((b) => [b.id, b]));
  let energy = 0;
  for (const b of bodies) {
    if (b.held) { b.vx = b.vy = 0; continue; }
    let ax = b.ax, ay = b.ay;
    const par = b.parent ? byID.get(b.parent) : undefined;
    let k = p.stiffness;
    if (par) { ax = par.x + (b.ox ?? 0); ay = par.y + (b.oy ?? 0); k = p.follow; }
    b.vx += ((ax - b.x) * k - b.vx * p.damping) * dt;
    b.vy += ((ay - b.y) * k - b.vy * p.damping) * dt;
  }
  for (let i = 0; i < bodies.length; i++) for (let j = i + 1; j < bodies.length; j++) {
    const a = bodies[i], c = bodies[j];
    const dx = c.x - a.x, dy = c.y - a.y, d = Math.hypot(dx, dy) || 0.001, min = a.r + c.r + 8;
    if (d >= min) continue;
    const push = (min - d) * p.collision * dt, nx = dx / d, ny = dy / d;
    if (!a.held) { a.vx -= nx * push; a.vy -= ny * push; }
    if (!c.held) { c.vx += nx * push; c.vy += ny * push; }
  }
  for (const b of bodies) { if (b.held) continue; b.x += b.vx * dt; b.y += b.vy * dt; energy += Math.abs(b.vx) + Math.abs(b.vy); }
  return energy > 0.05 || bodies.some((b) => b.held);
}

/** Schweben als reine Funktion der Zeit (wird auf die Position addiert, nicht in die Physik gespeist). */
export function idleOffset(seed: number, t: number, amp = 5): { x: number; y: number } {
  return { x: Math.sin(t * 0.55 + seed * 6.1) * amp + Math.sin(t * 0.27 + seed * 2.3) * amp * 0.5, y: Math.cos(t * 0.47 + seed * 4.7) * amp + Math.cos(t * 0.31 + seed * 1.9) * amp * 0.5 };
}

/** Kontrollpunkt für die leicht schwingende Verbindungslinie. */
export function curve(a: { x: number; y: number }, b: { x: number; y: number }, t: number, seed: number, sway = 7): string {
  const mx = (a.x + b.x) / 2, my = (a.y + b.y) / 2, dx = b.x - a.x, dy = b.y - a.y, len = Math.hypot(dx, dy) || 1;
  const o = Math.sin(t * 0.9 + seed * 5.3) * sway + sway * 0.6;
  return `M ${a.x.toFixed(1)} ${a.y.toFixed(1)} Q ${(mx - (dy / len) * o).toFixed(1)} ${(my + (dx / len) * o).toFixed(1)} ${b.x.toFixed(1)} ${b.y.toFixed(1)}`;
}
