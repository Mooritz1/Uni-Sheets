import type { BubbleNode } from "../../core/types";
import { confirmDialog } from "../ui";
import { api } from "./bridge";

/** „Uni-Ordner trennen“ mit Rückfrage. Gleiche Texte wie macOS (SettingsView/StartCanvasView). */
export async function confirmDetach(node: BubbleNode) {
  const ok = await confirmDialog(
    "Uni-Ordner trennen?",
    `Die Verknüpfung mit „${node.title}“ wird gelöst und die automatisch erzeugten Bubbles verschwinden vom Canvas. ` +
      "Analysen, Lernkarten-Stand und Planung bleiben gespeichert: Verknüpfst du denselben Ordner später wieder, ist alles wieder da. " +
      "Deine Dateien im Ordner bleiben unverändert.",
    "Trennen",
  );
  if (ok) await api.detachFolder(node.id);
}

/** „App komplett zurücksetzen“ mit Rückfrage; die App startet danach neu. */
export async function confirmResetApp() {
  const ok = await confirmDialog(
    "Uni-Sheets komplett zurücksetzen?",
    "Alle Bubbles, Verknüpfungen, Analysen, Lernkarten-Stand, Termine, Notizen und Einstellungen werden gelöscht. " +
      "Das lässt sich nicht rückgängig machen. Deine Dateien in den Uni-Ordnern bleiben unverändert. Die App startet danach neu.",
    "Alles löschen",
    true,
  );
  if (ok) await api.resetApp();
}
