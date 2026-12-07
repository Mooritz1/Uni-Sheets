import type { Api, AppEvent } from "../../shared/api";

declare global {
  interface Window { unisheets: { call(name: string, ...args: unknown[]): Promise<unknown>; onEvent(cb: (e: AppEvent) => void): () => void; pathForFile(f: File): string } }
}
/** Typisierter Proxy auf die Hauptprozess-API. */
export const api = new Proxy({}, { get: (_t, name: string) => (...args: unknown[]) => window.unisheets.call(name, ...args) }) as Api;
export const onEvent = (cb: (e: AppEvent) => void) => window.unisheets.onEvent(cb);
export const pathForFile = (f: File) => window.unisheets.pathForFile(f);
