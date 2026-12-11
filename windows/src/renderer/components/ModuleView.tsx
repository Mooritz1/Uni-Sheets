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

type Tab = "docs" | "study" | "bookmarks" | "plan";

export function ModuleView({ id }: { id: string }) {
  const app = useApp();
  const node = app.node(id)!;
  const [index, setIndex] = useState<ModuleIndex | null>(null);
  const [tab, setTab] = useState<Tab>("docs");
  const annotations = useAnnotations(id);
  const [nav, setNav] = useState<DocsNav | undefined>();
  const ver = app.indexVersion[id];
  useEffect(() => { let c = false; api.getIndex(id).then((i) => !c && setIndex(i)); return () => { c = true; }; }, [id, ver]);
  useEffect(() => {
    const h = (e: KeyboardEvent) => { if (e.ctrlKey && e.key === "1") setTab("docs"); if (e.ctrlKey && e.key === "2") setTab("study"); if (e.ctrlKey && e.key === "3") setTab("bookmarks"); if (e.ctrlKey && e.key === "4") setTab("plan"); };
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
        </div>
      </div>
      <div style={{ flex: 1, minHeight: 0, display: "flex", flexDirection: "column", margin: tab === "docs" ? 0 : "0 14px 14px" }}>
        {tab === "docs" && <ModuleDocs moduleID={id} index={index} annotations={annotations} nav={nav} />}
        {tab === "bookmarks" && <BookmarksView moduleID={id} index={index} annotations={annotations} onOpen={(path, page, handID) => { setNav({ path, page, handID, token: Date.now() }); setTab("docs"); }} />}
        {tab === "study" && <StudyView moduleID={id} />}
        {tab === "plan" && <PlannerView moduleID={id} />}
      </div>
    </div>
  );
}
