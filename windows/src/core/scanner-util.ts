export { fileTypeFor } from "./classifier";
export const naturalOrder = (a: string, b: string) => a.localeCompare(b, "de", { numeric: true, sensitivity: "base" });
