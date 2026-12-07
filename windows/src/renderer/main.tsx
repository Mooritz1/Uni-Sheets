import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { App, ErrorBoundary } from "./App";
import { api } from "./lib/bridge";
import { AppProvider } from "./store";
import "./styles.css";

window.addEventListener("error", (e) => void api.reportProblem("Unerwarteter Fehler", e.message, e.error?.stack));
window.addEventListener("unhandledrejection", (e) => void api.reportProblem("Unbehandelter Fehler", String((e.reason as Error)?.message ?? e.reason), (e.reason as Error)?.stack));
window.addEventListener("dragover", (e) => e.preventDefault());
window.addEventListener("drop", (e) => e.preventDefault());

createRoot(document.getElementById("root")!).render(
  <StrictMode><ErrorBoundary><AppProvider><App /></AppProvider></ErrorBoundary></StrictMode>,
);
