/** UUID über die Web-Crypto-API (Node ≥ 19 und Browser) – hält src/core für den Renderer nutzbar. */
export const randomUUID = (): string => globalThis.crypto.randomUUID();
