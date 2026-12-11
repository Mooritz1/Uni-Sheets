// Dünne Linien-Symbole als Gegenstück zu den SF-Symbols der macOS-App (BubbleNode.symbol).
import type { BubbleNode } from "../core/types";

export type IconName = "book" | "timer" | "library" | "cap" | "gear" | "folder" | "calendar" | "bookClosed" | "doc" | "docText" | "docRich" | "slides" | "image" | "docs" | "link" | "alert" | "play" | "pause" | "chevronLeft";

const P: Record<IconName, string[]> = {
  book: ["M2 4h6a4 4 0 0 1 4 4v12a3 3 0 0 0-3-3H2z", "M22 4h-6a4 4 0 0 0-4 4v12a3 3 0 0 1 3-3h7z"],
  timer: ["M12 21a8 8 0 1 0 0-16 8 8 0 0 0 0 16z", "M12 9v4l2.5 2", "M9.5 2h5"],
  library: ["M4 4v16", "M8 8v12", "M12 5v15", "M16 6l4 14"],
  cap: ["M22 10 12 5 2 10l10 5z", "M6 12v5c3 3 9 3 12 0v-5", "M22 10v6"],
  gear: ["M12.22 2h-.44a2 2 0 0 0-2 2v.18a2 2 0 0 1-1 1.73l-.43.25a2 2 0 0 1-2 0l-.15-.08a2 2 0 0 0-2.73.73l-.22.38a2 2 0 0 0 .73 2.73l.15.1a2 2 0 0 1 1 1.72v.51a2 2 0 0 1-1 1.74l-.15.09a2 2 0 0 0-.73 2.73l.22.38a2 2 0 0 0 2.73.73l.15-.08a2 2 0 0 1 2 0l.43.25a2 2 0 0 1 1 1.73V20a2 2 0 0 0 2 2h.44a2 2 0 0 0 2-2v-.18a2 2 0 0 1 1-1.73l.43-.25a2 2 0 0 1 2 0l.15.08a2 2 0 0 0 2.73-.73l.22-.39a2 2 0 0 0-.73-2.73l-.15-.08a2 2 0 0 1-1-1.74v-.5a2 2 0 0 1 1-1.74l.15-.09a2 2 0 0 0 .73-2.73l-.22-.38a2 2 0 0 0-2.73-.73l-.15.08a2 2 0 0 1-2 0l-.43-.25a2 2 0 0 1-1-1.73V4a2 2 0 0 0-2-2z", "M12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6z"],
  folder: ["M20 20a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-7.9a2 2 0 0 1-1.69-.9L9.6 3.9A2 2 0 0 0 7.93 3H4a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2z"],
  calendar: ["M5 4h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2z", "M16 2v4", "M8 2v4", "M3 10h18"],
  bookClosed: ["M4 19.5v-15A2.5 2.5 0 0 1 6.5 2H19a1 1 0 0 1 1 1v18a1 1 0 0 1-1 1H6.5a1 1 0 0 1 0-5H20"],
  doc: ["M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7z", "M14 2v4a2 2 0 0 0 2 2h4"],
  docText: ["M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7z", "M14 2v4a2 2 0 0 0 2 2h4", "M10 9H8", "M16 13H8", "M16 17H8"],
  docRich: ["M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7z", "M14 2v4a2 2 0 0 0 2 2h4", "M8 13h8", "M8 17h5"],
  slides: ["M4 3h16a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2z", "M8 21h8", "M12 17v4"],
  image: ["M5 3h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2z", "M9 11a2 2 0 1 0 0-4 2 2 0 0 0 0 4z", "m21 15-3.1-3.1a2 2 0 0 0-2.8 0L6 21"],
  docs: ["M10 8h10a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H10a2 2 0 0 1-2-2V10a2 2 0 0 1 2-2z", "M4 16a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2"],
  link: ["M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71", "M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71"],
  alert: ["M12 22a10 10 0 1 0 0-20 10 10 0 0 0 0 20z", "M12 8v4", "M12 16h.01"],
  play: ["M7 4.5v15a1 1 0 0 0 1.5.86l12-7.5a1 1 0 0 0 0-1.72l-12-7.5A1 1 0 0 0 7 4.5z"],
  pause: ["M8 4v16", "M16 4v16"],
  chevronLeft: ["m15 18-6-6 6-6"],
};

export function Icon({ name, size = 16, weight = 1.5, className }: { name: IconName; size?: number; weight?: number; className?: string }) {
  return (
    <svg className={`icon ${className ?? ""}`} width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={weight} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      {P[name].map((d, i) => <path key={i} d={d} />)}
    </svg>
  );
}

/** Symbol je Bubble-Art (Port von `BubbleNode.symbol`, Dateien nach Endung). */
export function nodeIcon(n: Pick<BubbleNode, "kind" | "title" | "link">): IconName {
  switch (n.kind) {
    case "root": return "book";
    case "timer": return "timer";
    case "documents": return n.link ? "cap" : "library";
    case "settings": return "gear";
    case "folder": return "folder";
    case "semester": return "calendar";
    case "module": return "bookClosed";
    case "file": {
      const ext = n.title.toLowerCase().split(".").pop() ?? "";
      if (ext === "pdf") return "docRich";
      if (ext === "pptx" || ext === "ppt") return "slides";
      if (ext === "docx" || ext === "doc") return "docText";
      if (["png", "jpg", "jpeg", "heic", "tif", "tiff", "gif", "bmp", "webp"].includes(ext)) return "image";
      return "doc";
    }
  }
}

/** Kleines Typ-Tag unter dem Titel (wie auf macOS), `undefined` = keins. */
export function nodeTag(n: Pick<BubbleNode, "kind" | "link">): string | undefined {
  switch (n.kind) {
    case "module": return "Modul";
    case "semester": return "Semester";
    case "file": return "Datei";
    case "folder": return n.link ? "Ordner" : "Bubble";
    default: return undefined;
  }
}
