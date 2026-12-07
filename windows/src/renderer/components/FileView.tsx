import { useEffect, useState } from "react";
import { api } from "../lib/bridge";
import { useApp } from "../store";
import { PdfViewer } from "./PdfViewer";

export function FileView({ id }: { id: string }) {
  const app = useApp();
  const node = app.node(id)!;
  const [url, setUrl] = useState<string | null>(null);
  useEffect(() => { let c = false; api.fileURL(id, "").then((u) => !c && setUrl(u)); return () => { c = true; }; }, [id]);
  const name = node.link?.rootPath ?? node.title;
  const isPdf = /\.pdf$/i.test(name), isImg = /\.(png|jpe?g|gif|webp|bmp)$/i.test(name);
  if (!node.link) return <div className="empty"><div>Diese Bubble ist nicht mit einer Datei verknüpft.<button className="btn primary" onClick={() => void api.linkFile(id)}>Datei verknüpfen …</button></div></div>;
  return (
    <div className="module-body" style={{ height: "100%", margin: "0 14px 14px" }}>
      <div className="viewer glass-card" style={{ flex: 1 }}>
        <div className="viewer-head"><span className="grow">{node.title}</span><button className="btn small" onClick={() => void api.revealNode(id)}>Im Explorer zeigen</button></div>
        <div style={{ flex: 1, minHeight: 0 }}>
          {url && isPdf && <PdfViewer url={url} />}
          {url && isImg && <div className="pdf-scroll" style={{ height: "100%" }}><img src={url} style={{ maxWidth: "100%", display: "block", margin: "0 auto" }} /></div>}
          {!isPdf && !isImg && <div className="empty"><div>Vorschau für diesen Dateityp nicht verfügbar.</div></div>}
        </div>
      </div>
    </div>
  );
}
