import { useEffect, useState } from "react";
import type { ModuleIndex } from "../../core/types";
import { api } from "../lib/bridge";
import { useApp } from "../store";
import { ExamPill } from "./ExamHeader";
import { ModuleDocs, type DocsNav } from "./ModuleDocs";
import { BookmarksView } from "./BookmarksView";
import { useAnnotations } from "../lib/useAnnotations";
import { PlannerView } from "./PlannerView";
import { StudyView } from "./StudyView";
import { ModuleChat } from "./ModuleChat";
import { Icon } from "../icons";
import { isConfigured } from "../../core/localai";

type Tab = "docs" | "study" | "bookmarks" | "plan";

export function ModuleView({ id }: { id: string }) {
  const app = useApp();
  const node = app.node(id)!;
  const [index, setIndex] = useState<ModuleIndex | null>(null);
  const [tab, setTab] = useState<Tab>("docs");
  const annotations = useAnnotations(id);
  const [nav, setNav] = useState<DocsNav | undefined>();
  const [chatOpen, setChatOpen] = useState(false);
  const [focus, setFocus] = useState<{ path: string | null; page: number }>({ path: null, page: 0 });
  const chatAvailable = isConfigured(app.settings.localAI) && !!index?.documents.length;
  useEffect(() => { setChatOpen(false); }, [id]);
  const ver = app.indexVersion[id];
  useEffect(() => { let c = false; api.getIndex(id).then((i) => !c && setIndex(i)); return () => { c = true; }; }, [id, ver]);
  useEffect(() => {
    const h = (e: KeyboardEvent) => { if (e.ctrlKey && e.key === "1") setTab("docs"); if (e.ctrlKey && e.key === "2") setTab("study"); if (e.ctrlKey && e.key === "3") setTab("bookmarks"); if (e.ctrlKey && e.key === "4") setTab("plan"); if (e.ctrlKey && e.key.toLowerCase() === "j") { e.preventDefault(); setChatOpen((v) => !v); } };
    window.addEventListener("keydown", h); return () => window.removeEventListener("keydown", h);
  }, []);
  return (
    <div className="module">
      <div className="module-head">
        <div style={{ display: "flex", alignItems: "center", gap: 14, flexWrap: "wrap" }}>
          <h1>{node.title}</h1>
          <ExamPill moduleID={id} exam={index?.examDate ?? null} />
          <div className="tabs pill">
            <button className={tab === "docs" ? "active" : ""} onClick={() => setTab("docs")}>Unterlagen</button>
            <button className={tab === "study" ? "active" : ""} onClick={() => setTab("study")}>Lernzettel</button>
            <button className={tab === "bookmarks" ? "active" : ""} onClick={() => setTab("bookmarks")} title="Strg+3">Lesezeichen</button>
            <button className={tab === "plan" ? "active" : ""} onClick={() => setTab("plan")}>Planung</button>
          </div>
          {chatAvailable && (
            <button className={`chat-toggle${chatOpen ? " on" : ""}`} onClick={() => setChatOpen((v) => !v)} title="KI zu diesem Modul fragen (Strg+J)" aria-label="KI fragen" aria-pressed={chatOpen}>
              <Icon name={chatOpen ? "chatFilled" : "chat"} size={16} />
            </button>
          )}
        </div>
      </div>
      <div style={{ flex: 1, minHeight: 0, display: "flex", flexDirection: "column", margin: tab === "docs" ? 0 : "0 14px 14px" }}>
        {tab === "docs" && <ModuleDocs moduleID={id} index={index} annotations={annotations} nav={nav} onFocus={(path, page) => setFocus({ path, page })} />}
        {tab === "bookmarks" && <BookmarksView moduleID={id} index={index} annotations={annotations} onOpen={(path, page, handID) => { setNav({ path, page, handID, token: Date.now() }); setTab("docs"); }} />}
        {tab === "study" && <StudyView moduleID={id} />}
        {tab === "plan" && <PlannerView moduleID={id} />}
      </div>
      {chatOpen && chatAvailable && (
        <ModuleChat moduleID={id} index={index} focusPath={tab === "docs" ? focus.path : null} focusPage={tab === "docs" ? focus.page : null}
          onOpenSource={(path, page) => { setNav({ path, page, token: Date.now() }); setTab("docs"); }} onClose={() => setChatOpen(false)} />
      )}
    </div>
  );
}
