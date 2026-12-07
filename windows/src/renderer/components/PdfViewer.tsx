import { useEffect, useRef, useState } from "react";
import * as pdfjs from "pdfjs-dist";
import workerUrl from "pdfjs-dist/build/pdf.worker.min.mjs?url";

pdfjs.GlobalWorkerOptions.workerSrc = workerUrl;

export interface PageJump { page: number; token: number }

export function PdfViewer({ url, jump, onPage }: { url: string; jump?: PageJump; onPage?: (page: number) => void }) {
  const host = useRef<HTMLDivElement>(null);
  const [doc, setDoc] = useState<pdfjs.PDFDocumentProxy | null>(null);
  const [error, setError] = useState<string | null>(null);
  const canvases = useRef<HTMLCanvasElement[]>([]);
  const rendered = useRef(new Set<number>());
  const onPageRef = useRef(onPage); onPageRef.current = onPage;

  useEffect(() => {
    let cancelled = false, loaded: pdfjs.PDFDocumentProxy | null = null;
    setDoc(null); setError(null); rendered.current.clear();
    pdfjs.getDocument({ url }).promise.then((d) => { if (cancelled) { void d.destroy(); return; } loaded = d; setDoc(d); }).catch((e) => setError(String(e?.message ?? e)));
    return () => { cancelled = true; void loaded?.destroy(); };
  }, [url]);

  useEffect(() => {
    if (!doc || !host.current) return;
    const el = host.current;
    el.innerHTML = ""; canvases.current = [];
    let cancelled = false;
    const io = new IntersectionObserver((entries) => {
      for (const e of entries) {
        if (!e.isIntersecting) continue;
        const idx = Number((e.target as HTMLElement).dataset.page);
        if (rendered.current.has(idx)) continue;
        rendered.current.add(idx);
        void doc.getPage(idx + 1).then((page) => {
          const c = e.target as HTMLCanvasElement;
          const vp = page.getViewport({ scale: (c.width / page.getViewport({ scale: 1 }).width) });
          return page.render({ canvasContext: c.getContext("2d")!, viewport: vp }).promise;
        }).catch(() => rendered.current.delete(idx));
      }
    }, { root: el.parentElement, rootMargin: "600px 0px" });
    const width = Math.max(300, el.clientWidth - 30);
    (async () => {
      for (let n = 1; n <= doc.numPages; n++) {
        const page = await doc.getPage(n);
        if (cancelled) return;
        const vp0 = page.getViewport({ scale: 1 });
        const scale = Math.min(2, width / vp0.width);
        const vp = page.getViewport({ scale });
        const c = document.createElement("canvas");
        c.className = "pdf-page"; c.dataset.page = String(n - 1);
        c.width = Math.floor(vp.width * devicePixelRatio); c.height = Math.floor(vp.height * devicePixelRatio);
        c.style.width = `${Math.floor(vp.width)}px`; c.style.aspectRatio = `${vp.width} / ${vp.height}`;
        el.appendChild(c); canvases.current.push(c);
        io.observe(c);
      }
    })();
    // aktuelle Seite beim Scrollen
    const scroller = el.parentElement!;
    const onScroll = () => {
      const mid = scroller.scrollTop + scroller.clientHeight * 0.3;
      let cur = 0;
      for (const c of canvases.current) { if (c.offsetTop <= mid) cur = Number(c.dataset.page); else break; }
      onPageRef.current?.(cur);
    };
    scroller.addEventListener("scroll", onScroll, { passive: true });
    return () => { cancelled = true; io.disconnect(); scroller.removeEventListener("scroll", onScroll); };
  }, [doc]);

  useEffect(() => {
    if (!jump || !host.current) return;
    const tryJump = (n: number) => {
      const c = canvases.current[jump.page];
      if (c) { const scroller = host.current!.parentElement!; scroller.scrollTo({ top: c.offsetTop - 14, behavior: "smooth" }); }
      else if (n < 20) setTimeout(() => tryJump(n + 1), 100);
    };
    tryJump(0);
  }, [jump?.token, doc]); // eslint-disable-line

  if (error) return <div className="empty"><div>PDF konnte nicht geladen werden.<div className="small muted">{error}</div></div></div>;
  return <div className="pdf-scroll" style={{ height: "100%" }}><div ref={host} />{!doc && <div className="muted" style={{ textAlign: "center", padding: 30 }}>Lade …</div>}</div>;
}
