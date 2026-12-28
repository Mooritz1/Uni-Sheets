// Tab „Lokale KI“: Anbindung eines lokalen Modells (Ollama oder LM Studio) mit Anleitung in drei Schritten
// und Modellverwaltung ohne Kommandozeile. Spiegel: `UniSheets/Views/Settings/LocalAISettingsTab.swift`.
import { useCallback, useEffect, useRef, useState } from "react";
import { api } from "../../lib/bridge";
import { useApp } from "../../store";
import { confirmDialog } from "../../ui";
import { Icon } from "../../icons";
import {
  DEFAULT_OLLAMA_URL, DEFAULT_OPENAI_URL, LMSTUDIO_URL, MODEL_CATALOG, MODEL_FINDER_URL, OLLAMA_DOWNLOAD_URL, VISION_MODELS_URL,
  CONTEXT_CHOICES, IMAGE_CHOICES, PRESETS, autoModelChoice, isLoopbackURL, nightSuggestion, presetTuning, recommendedPreset, sameModel, tuningOf,
  type AIPreset, type AIProvider, type LocalAISettings,
} from "../../../core/localai/settings";
import { VERDICT_LABELS, assessModel, benchmarkQuality, dayScore, filesPerHour, recommendModels, tasksCurrent, verdictOf, type BenchmarkRecommendation, type BenchmarkResult, type Verdict } from "../../../core/localai/benchmark";
import { modelFor, type AIRole } from "../../../core/localai/settings";
import type { ModelInfo } from "../../../core/localai/client";
import { allowsRefinement, clock, parseClock, scheduleStatus, type AISchedule } from "../../../core/localai/schedule";
import type { AIStatusDTO } from "../../../shared/api";
import { MemoryReliefSection } from "./MemoryReliefSection";
import { LastNightRun } from "./LastNightRun";
import { confirmBatteryRun } from "../../lib/power";
import { LOW_BATTERY_PERCENT, pausedText } from "../../../core/localai/power";

const PROVIDERS: [AIProvider, string][] = [["off", "Aus"], ["ollama", "Ollama (empfohlen)"], ["openai", "LM Studio / OpenAI-kompatibel"]];
const gb = (b?: number) => (b == null ? "" : b >= 1e9 ? `${(b / 1e9).toFixed(1).replace(".", ",")} GB` : `${Math.round(b / 1e6)} MB`);

function Step({ n, title, done }: { n: number; title: string; done: boolean }) {
  return <div className="ai-step"><span className={`num ${done ? "done" : ""}`}>{done ? <Icon name="check" size={13} weight={2.4} /> : n}</span><b>{title}</b></div>;
}
const VERDICT_TONE: Record<Verdict, "ok" | "warn" | "bad" | undefined> = { suitable: "ok", limited: "warn", unusable: "bad", unknown: undefined };
const sec = (ms?: number) => (ms == null ? "" : `${(ms / 1000).toFixed(1).replace(".", ",")} s`);
const kTokens = (n: number) => `${Math.round(n / 1024)}k`;
function Badge({ children, tone }: { children: React.ReactNode; tone?: "ok" | "warn" | "accent" | "bad" }) {
  return <span className={`ai-badge ${tone ?? ""}`}>{children}</span>;
}

export function LocalAITab() {
  const app = useApp();
  const ai = app.settings.localAI;
  const act = app.ai;
  const setAI = useCallback((p: Partial<LocalAISettings>) => app.updateSettings({ localAI: { ...app.settings.localAI, ...p } }), [app]);
  const setSchedule = useCallback((p: Partial<AISchedule>) => setAI({ schedule: { ...app.settings.localAI.schedule, ...p } }), [app, setAI]);
  const [now, setNow] = useState(() => new Date());
  useEffect(() => { const t = setInterval(() => setNow(new Date()), 30_000); return () => clearInterval(t); }, []);
  const waiting = !allowsRefinement(ai.schedule, now) && !act.manualRun;
  const [status, setStatus] = useState<AIStatusDTO | null>(null);
  const [checking, setChecking] = useState(false);
  const [test, setTest] = useState<{ ok: boolean; ms: number; reply?: string; error?: string } | null>(null);
  const [testing, setTesting] = useState(false);
  const [custom, setCustom] = useState("");
  const [other, setOther] = useState("");
  const [manageError, setManageError] = useState<string | null>(null);
  const [busyModel, setBusyModel] = useState<string | null>(null);
  const [advanced, setAdvanced] = useState(false);
  const [copied, setCopied] = useState(false);
  const [infos, setInfos] = useState<Record<string, ModelInfo>>({});
  /** Seit dem Öffnen neu aufgetauchte Modelle (z. B. per Terminal mit `ollama pull` installiert). */
  const [newModels, setNewModels] = useState<string[]>([]);
  const known = useRef<Set<string> | null>(null);

  const server = ai.provider !== "off";
  const reachable = !!status?.reachable;
  const installed = (name: string) => !!status?.models.some((m) => sameModel(m.name, name));
  const program = ai.provider === "openai" ? "LM Studio" : "Ollama";
  const ram = status?.totalRAMGB ?? 0;
  const rec = MODEL_CATALOG.find((m) => m.id === status?.recommended) ?? MODEL_CATALOG[1];

  const refresh = useCallback(async (quiet = false) => {
    if (app.settings.localAI.provider === "off") { setStatus(null); return; }
    if (!quiet) setChecking(true);
    try {
      const st = await api.aiStatus();
      setStatus(st);
      if (st.reachable) {
        const names = new Set(st.models.map((m) => m.name));
        if (known.current) {
          const added = [...names].filter((n) => !known.current!.has(n));
          setNewModels((prev) => [...prev, ...added].filter((n, i, a) => names.has(n) && a.indexOf(n) === i));
        }
        known.current = names;
      }
    } finally { setChecking(false); }
  }, [app.settings.localAI.provider]);
  useEffect(() => { known.current = null; setNewModels([]); }, [ai.provider, ai.baseURL]);

  // Regelmäßig nachsehen: nach der Installation wird Schritt 1 von selbst grün, und Modelle, die per Terminal
  // (`ollama pull …`) dazukommen oder verschwinden, erscheinen ohne Neustart.
  useEffect(() => {
    if (!server) { setStatus(null); return; }
    let alive = true; let t: ReturnType<typeof setTimeout>;
    const loop = async (quiet: boolean) => {
      await refresh(quiet);
      if (alive) t = setTimeout(() => void loop(true), reachable ? 6_000 : 4_000);
    };
    void loop(false);
    return () => { alive = false; clearTimeout(t); };
  }, [ai.provider, ai.baseURL, ai.model, act.pull?.model ?? "", reachable]); // eslint-disable-line react-hooks/exhaustive-deps

  // Einschätzung je Modell: Fähigkeiten und ob Ollama es überhaupt lesen kann.
  const modelKey = (status?.models ?? []).map((m) => m.name).join("|");
  useEffect(() => {
    if (ai.provider !== "ollama" || !reachable) { setInfos({}); return; }
    let alive = true;
    void api.aiModelInfos().then((r) => { if (alive) setInfos(r); });
    return () => { alive = false; };
  }, [ai.provider, reachable, modelKey]);

  // Noch kein Modell gewählt, aber eines ist schon installiert: gleich das passende nehmen.
  useEffect(() => {
    if (!server || ai.model || !status?.reachable) return;
    const pick = autoModelChoice(status.models.map((m) => m.name), status.recommended);
    if (pick) setAI({ model: pick });
  }, [server, ai.model, status, setAI]);

  const chooseProvider = (provider: AIProvider) => {
    const next: Partial<LocalAISettings> = { provider };
    if (provider === "openai" && ai.baseURL === DEFAULT_OLLAMA_URL) next.baseURL = DEFAULT_OPENAI_URL;
    if (provider === "ollama" && ai.baseURL === DEFAULT_OPENAI_URL) next.baseURL = DEFAULT_OLLAMA_URL;
    if (provider !== "off" && provider !== ai.provider) next.model = "";
    setAI(next); setTest(null);
  };
  const choose = (name: string) => { if (name && name !== ai.model) { setAI({ model: name }); setTest(null); } };
  const runTest = async () => { setTesting(true); setTest(null); try { setTest(await api.aiTest()); } finally { setTesting(false); void refresh(true); } };
  const pull = (name: string) => { setManageError(null); void api.aiPull(name).then((r) => { if (!r.ok && r.error) setManageError(r.error); void refresh(true); }); };
  const del = async (name: string) => {
    if (!(await confirmDialog(`„${name}“ löschen?`, "Das Modell wird von diesem Rechner entfernt und gibt den Speicherplatz frei. Du kannst es jederzeit wieder herunterladen. Bereits erzeugte Zusammenfassungen und Karten bleiben erhalten.", "Löschen", true))) return;
    setBusyModel(name); setManageError(null);
    const r = await api.aiDeleteModel(name);
    if (!r.ok) setManageError(r.error ?? "Löschen fehlgeschlagen");
    setBusyModel(null); void refresh(true);
  };
  const unload = async (name: string) => { await api.aiUnloadModel(name); void refresh(true); };
  const redo = async () => {
    if (await confirmDialog("Alle Dateien neu mit der KI auswerten?", "Die bisherigen KI-Ergebnisse werden verworfen und im Hintergrund neu erzeugt, z. B. nach einem Modellwechsel. Die eingebaute Analyse und dein Lernstand bleiben unverändert.", "Neu auswerten")) await refine(true);
  };

  const ready = server && !!ai.model && reachable && (ai.provider === "openai" || installed(ai.model));
  const dot = !server ? "off" : !status ? "off" : !reachable ? "warn" : ready ? "ok" : "half";
  const statusText = !server ? "Aus – eingebaute Analyse"
    : !status ? "Prüfe …"
      : !reachable ? `${program} nicht erreichbar`
        : !ai.model ? `${program}${status.version ? " " + status.version : ""} verbunden · Modell wählen`
          : !installed(ai.model) && ai.provider === "ollama" ? `${program} verbunden · Modell fehlt` : `Bereit · ${ai.model}`;
  const pulling = act.pull;
  const others = (status?.models ?? []).filter((m) => !MODEL_CATALOG.some((c) => sameModel(c.id, m.name)));
  const allModels = [...(status?.models ?? [])].sort((a, b) => a.name.localeCompare(b.name));
  const infoOf = (name: string) => Object.entries(infos).find(([k]) => sameModel(k, name))?.[1];
  const notesOf = (m: { name: string }) => assessModel(m as any, infoOf(m.name), ram || 16);
  const verdictFor = (m: { name: string }) => verdictOf(notesOf(m), ai.provider === "ollama" ? infoOf(m.name) : { readable: true, capabilities: [] });
  const bench = act.benchmark ?? { running: false, done: 0, total: 0, results: [] as BenchmarkResult[] };
  const benchOf = (name: string) => bench.results.find((r) => sameModel(r.model, name));
  const candidates = (status?.models ?? []).filter((m) => verdictFor(m) !== "unusable").map((m) => m.name);
  const recs: BenchmarkRecommendation = recommendModels(bench.results.filter((r) => !status || installed(r.model)));
  const untested = candidates.filter((n) => !tasksCurrent(benchOf(n)?.tasks));
  const qualityOf = (r?: BenchmarkResult) => (r?.score ? benchmarkQuality(r.score, r.tasks) : null);
  const ROLE_LABEL: Record<AIRole, string> = { background: "Tagsüber", night: "Nachts", chat: "Chat" };
  const rolesFor = (name: string, which: "rec" | "use") => (["background", "night", "chat"] as AIRole[]).filter((role) => {
    const m = which === "use" ? modelFor(ai, role) : role === "background" ? recs.day : role === "night" ? recs.night : recs.chat;
    return !!m && sameModel(m, name);
  }).map((r) => ROLE_LABEL[r]);
  const useFor = (role: AIRole, name: string) => {
    if (role === "background") return choose(name);
    const same = sameModel(name, ai.model);
    setAI(role === "night" ? { nightModel: same ? "" : name } : { chatModel: same ? "" : name });
  };
  const matchesRecs = (!recs.day || sameModel(recs.day, modelFor(ai, "background"))) && (!recs.night || sameModel(recs.night, modelFor(ai, "night"))) && (!recs.chat || sameModel(recs.chat, modelFor(ai, "chat")));
  const applyRecs = () => {
    const day = recs.day ?? ai.model;
    setAI({ model: day, nightModel: recs.night && !sameModel(recs.night, day) ? recs.night : "", chatModel: recs.chat && !sameModel(recs.chat, day) ? recs.chat : "" });
  };
  const benchmark = async (models: string[]) => {
    const go = await confirmBatteryRun(act.power);
    if (!go) return;
    setNewModels([]); void api.aiBenchmark(models, go.onBattery);
  };
  const refine = async (redoAll: boolean) => { const go = await confirmBatteryRun(act.power); if (go) void api.aiRefine(null, redoAll, go.onBattery); };
  /** Gesperrt und auch nicht übergehbar (Akku leer oder Akkustand unbekannt). */
  const locked = act.power.block !== null && !act.power.canOverride;
  const tuning = tuningOf(ai);
  const recPreset = recommendedPreset(ram || 16);
  const choosePreset = (p: AIPreset) => {
    if (p === "custom") { const t = tuningOf(ai); setAI({ preset: p, contextTokens: t.contextTokens, imageMaxSide: t.imageMaxSide, imagesPerCall: t.imagesPerCall, thinking: t.thinking }); }
    else setAI({ preset: p });
  };
  const canThink = ai.provider !== "ollama" || !status?.capabilities.length || status.capabilities.includes("thinking");
  const loadedBytes = (name: string) => Object.entries(status?.loaded ?? {}).find(([k]) => sameModel(k, name))?.[1];
  const check = (label: string, key: keyof LocalAISettings, hint: string, disabled = false) => (
    <div className="line"><span>{label}<div className="small muted">{hint}</div></span>
      <input type="checkbox" disabled={disabled} checked={Boolean(ai[key])} onChange={(e) => setAI({ [key]: e.target.checked } as Partial<LocalAISettings>)} /></div>
  );

  return (
    <>
      <div className="group glass-card">
        <div className="ai-intro"><Icon name="sparkles" size={24} weight={1.2} />
          <div><h3>Ausführliche Analyse mit einem lokalen KI-Modell</h3>
            <div className="muted">Optional. Uni-Sheets funktioniert ohne KI vollständig. Mit einem Modell auf deinem Rechner werden Zusammenfassungen, Stichpunkte, Begriffe, Klausur-Schwerpunkte und Karteikarten deutlich besser, auch bei Scans, Fotos, Diagrammen und Formeln. Die schnelle Analyse bleibt zuerst dran, die KI arbeitet danach im Hintergrund.</div></div>
        </div>
      </div>

      <div className="group glass-card">
        <h3>Quelle</h3>
        <div className="line"><span>KI verwenden</span>
          <select value={ai.provider} onChange={(e) => chooseProvider(e.target.value as AIProvider)}>{PROVIDERS.map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select></div>
        <div className="line"><span>Status</span><span className="ai-status">{checking ? <span className="spinner" /> : <span className={`dot ${dot}`} />}{statusText}</span></div>
        {!server && <div><div className="muted small">Die KI ist aus. Uni-Sheets analysiert deine Unterlagen mit dem eingebauten Algorithmus, komplett offline.</div>
          <button className="btn primary" style={{ marginTop: 10 }} onClick={() => chooseProvider("ollama")}>Lokale KI einrichten (Ollama)</button></div>}
      </div>

      {server && <>
        <div className="group glass-card">
          <Step n={1} title={`${program} installieren und öffnen`} done={reachable} />
          {ai.provider === "ollama" ? <>
            <div className="muted small">Ollama ist ein kostenloses Programm, das KI-Modelle auf deinem Rechner ausführt. Nach der Installation läuft es still im Infobereich der Taskleiste (Lama-Symbol). Dort siehst du jederzeit, ob es läuft, und kannst es beenden.</div>
            <div className="row-l">
              {!reachable && <button className="btn primary" onClick={() => void api.openExternal(OLLAMA_DOWNLOAD_URL)}>Ollama herunterladen</button>}
              <button className="btn" onClick={() => void refresh()}>Erneut prüfen</button>
            </div>
            {!reachable && <div className="small muted ai-cmd">Oder in der Eingabeaufforderung: <code>winget install Ollama.Ollama</code>
              <button className="btn small" onClick={() => { void navigator.clipboard.writeText("winget install Ollama.Ollama"); setCopied(true); }}>{copied ? "Kopiert" : "Kopieren"}</button></div>}
          </> : <>
            <div className="muted small">LM Studio ist ein kostenloses Programm mit eigener Oberfläche. Lade dort ein Modell (z. B. „Qwen 3.5 4B“), öffne links den Bereich „Developer“ und starte den lokalen Server. Er läuft dann auf Port 1234.</div>
            <div className="row-l"><button className="btn" onClick={() => void api.openExternal(LMSTUDIO_URL)}>LM Studio herunterladen</button><button className="btn" onClick={() => void refresh()}>Erneut prüfen</button></div>
          </>}
          {status && !reachable && status.error && <div className="small warn-text">⚠ {status.error}</div>}
        </div>

        <div className="group glass-card">
          <Step n={2} title="Modell wählen" done={!!ai.model && installed(ai.model)} />
          <div className="muted small">{ram ? `Dein Rechner hat ${ram} GB Arbeitsspeicher. ` : ""}Empfohlen: {rec.label} ({String(rec.sizeGB).replace(".", ",")} GB). Kleine Modelle sind schnell und brauchen wenig Speicher; alle hier genannten verstehen PDFs und Bilder.</div>
          {ai.provider === "ollama" ? <>
            {MODEL_CATALOG.map((m) => (
              <button key={m.id} className={`ai-model ${sameModel(ai.model, m.id) ? "sel" : ""}`} onClick={() => choose(m.id)}>
                <span className="radio" />
                <span><span className="ai-model-title">{m.label}
                  {m.id === rec.id && <Badge tone="accent">Empfohlen</Badge>}{installed(m.id) && <Badge tone="ok">Installiert</Badge>}{ram > 0 && m.minRAMGB > ram && <Badge tone="warn">ab {m.minRAMGB} GB RAM</Badge>}</span>
                  <span className="small muted">{m.blurb} {String(m.sizeGB).replace(".", ",")} GB Download.</span></span>
              </button>
            ))}
            {others.length > 0 && <div className="small muted" style={{ fontWeight: 600, marginTop: 6 }}>Weitere installierte Modelle</div>}
            {[...others].sort((a, b) => a.name.localeCompare(b.name)).map((m) => {
              const v = verdictFor(m), q = qualityOf(benchOf(m.name)), note = notesOf(m).find((n) => n.level !== "good")?.text;
              return (
                <button key={m.name} className={`ai-model ${sameModel(ai.model, m.name) ? "sel" : ""}`} disabled={v === "unusable"} onClick={() => choose(m.name)}>
                  <span className="radio" />
                  <span><span className="ai-model-title">{m.name}
                    {newModels.includes(m.name) && <Badge tone="accent">Neu</Badge>}<Badge tone={VERDICT_TONE[v]}>{VERDICT_LABELS[v]}</Badge>{q != null && <Badge>Qualität {q}</Badge>}</span>
                    <span className="small muted">{[m.parameterSize, gb(m.sizeBytes), note].filter(Boolean).join(" · ")}</span></span>
                </button>
              );
            })}
          </> : (status?.models.length ? <div className="line"><span>Modell</span>
            <select value={ai.model} onChange={(e) => choose(e.target.value)}>{!ai.model && <option value="">Bitte wählen</option>}{status.models.map((m) => <option key={m.name} value={m.name}>{m.name}</option>)}</select></div>
            : <div className="small muted">{reachable ? "In LM Studio ist noch kein Modell geladen." : "Sobald der Server läuft, erscheinen hier deine Modelle."}</div>)}
          <div className="row-l"><input className="grow" placeholder="Anderes Modell, z. B. qwen3.5:9b" value={custom} onChange={(e) => setCustom(e.target.value)} onKeyDown={(e) => { if (e.key === "Enter" && custom.trim()) { choose(custom.trim()); setCustom(""); } }} />
            <button className="btn" disabled={!custom.trim()} onClick={() => { choose(custom.trim()); setCustom(""); }}>Übernehmen</button></div>
          <div className="row-l small" title="canirun.ai erkennt im Browser deinen Prozessor, Grafikkarte und Arbeitsspeicher und zeigt, welche Modelle flüssig laufen. Für PDFs und Bilder ein Modell mit „Vision“ wählen.">
            <a href="#" onClick={(e) => { e.preventDefault(); void api.openExternal(MODEL_FINDER_URL); }}>↗ Passendes Modell für deinen Rechner finden</a>
            <a href="#" onClick={(e) => { e.preventDefault(); void api.openExternal(VISION_MODELS_URL); }}>↗ Modelle mit Bildverständnis</a>
          </div>
        </div>

        <div className="group glass-card">
          <Step n={3} title={ai.provider === "ollama" ? "Herunterladen und testen" : "Testen"} done={!!test?.ok} />
          {!ai.model ? <div className="muted small">Wähle zuerst ein Modell.</div>
            : pulling && sameModel(pulling.model, ai.model) ? <div>
              <div className="line"><span>{pulling.model}: {pulling.status}</span><button className="btn small" onClick={() => void api.aiCancelPull()}>Abbrechen</button></div>
              <div className="ai-bar"><div style={{ width: `${Math.round((pulling.fraction ?? 0) * 100)}%` }} /></div>
              <div className="small muted">{pulling.fraction != null ? `${Math.round(pulling.fraction * 100)} % · ` : ""}Der Download läuft weiter, auch wenn du die Einstellungen schließt.</div>
            </div>
              : ai.provider === "ollama" && reachable && !installed(ai.model) ? <div className="line"><span>„{ai.model}“ ist noch nicht auf deinem Rechner.</span>
                <button className="btn primary" disabled={!!pulling} onClick={() => pull(ai.model)}>Herunterladen{MODEL_CATALOG.find((m) => sameModel(m.id, ai.model)) ? ` (${String(MODEL_CATALOG.find((m) => sameModel(m.id, ai.model))!.sizeGB).replace(".", ",")} GB)` : ""}</button></div>
                : <div className="line"><span className="muted small">{!reachable ? `Starte zuerst ${program}.` : testing && act.refining ? "Die KI wertet gerade im Hintergrund aus, der Test wartet kurz, bis sie frei ist." : "Ein kurzer Probelauf lädt das Modell und misst die Antwortzeit."}</span>
                  <button className="btn primary" disabled={!reachable || testing} onClick={() => void runTest()}>{testing ? "Teste …" : "Test starten"}</button></div>}
          {test && <div className={test.ok ? "ok-text" : "warn-text"}>{test.ok
            ? `✓ Das Modell antwortet · Antwort in ${(test.ms / 1000).toFixed(1).replace(".", ",")} s${status?.capabilities.length ? (status.capabilities.includes("vision") ? " · versteht Bilder" : " · kein Bildverständnis (Scans nur per Texterkennung)") : ""}`
            : `⚠ ${test.error ?? "Keine Antwort"}`}
            {test.ok && <div className="small muted">Fertig eingerichtet. Uni-Sheets wertet deine Unterlagen jetzt im Hintergrund aus; den Fortschritt siehst du unten.</div>}</div>}
        </div>

        {reachable && candidates.length > 0 && <div className="group glass-card">
          <h3>Modelle je Aufgabe</h3>
          {newModels.length > 0 && <div className="line"><span>✦ Neu installiert: {newModels.join(", ")}</span>
            <span className="row-l"><button className="btn small" disabled={bench.running} onClick={() => benchmark(newModels)}>Jetzt testen</button>
              <button className="btn small" onClick={() => setNewModels([])} aria-label="Hinweis ausblenden">✕</button></span></div>}
          <RolePicker label="Tagsüber" hint="Auswertung neuer Dateien im Hintergrund. Ein schnelles Modell hält den Rechner ruhig." value={ai.model} sameAs={null} models={candidates} recommended={recs.day} onChange={(v) => choose(v)} />
          <RolePicker label="Nachtlauf" hint="Geplanter Durchlauf. Zeit spielt keine Rolle, hier darf das gründlichste Modell arbeiten." value={ai.nightModel} sameAs="Wie tagsüber" models={candidates} recommended={recs.night} onChange={(v) => setAI({ nightModel: v })} />
          {ai.provider === "ollama" && (() => {
            const pick = nightSuggestion(status?.models.map((m) => m.name) ?? [], ram);
            return pick && <div className="line"><span>Größeres Modell für die Nacht: {pick.label} ({String(pick.sizeGB).replace(".", ",")} GB)
              <div className="small muted">{pick.blurb} Danach unter „Bestes Modell finden“ vergleichen.</div></span>
              <button className="btn small" disabled={!!pulling} onClick={() => pull(pick.id)}>Herunterladen</button></div>;
          })()}
          {!!ai.nightModel && !sameModel(ai.nightModel, ai.model) && !ai.schedule.enabled && <div className="small muted">Der geplante Durchlauf ist noch aus. Du schaltest ihn unten unter „Geplanter Durchlauf“ ein.</div>}
          <RolePicker label="Chat und Erklärungen" hint="Fragen im Modul und „Erklären“. Hier zählt eine flüssige Antwort." value={ai.chatModel} sameAs="Wie tagsüber" models={candidates} recommended={recs.chat} onChange={(v) => setAI({ chatModel: v })} />
          {!bench.results.length && <div className="small muted">Empfehlungen erscheinen, sobald du unten unter „Bestes Modell finden“ die Modelle verglichen hast.</div>}
          <div className="small muted">Es ist immer nur ein Modell gleichzeitig im Arbeitsspeicher. Wechselt die Aufgabe, lädt {program} das andere Modell nach (einige Sekunden).</div>
        </div>}

        <div className="group glass-card">
          <h3>Was die KI übernimmt</h3>
          {check("Ausführliche Analyse", "notes", "Zusammenfassungen, Überblick, Stichpunkte, Begriffe und Klausur-Schwerpunkte je Datei.")}
          {check("Seiten als Bild auswerten", "vision", "Für Scans, Fotos, Tafelbilder, Diagramme und Formeln. Etwas langsamer.", !!status?.capabilities.length && !status.capabilities.includes("vision"))}
          {check("Karteikarten mit KI", "cards", "Im Karteikarten-Dialog „Karten erzeugen“ steht dann „Lokale KI“ zur Wahl.")}
          {check("Erklärungen auf Abruf", "explanations", "In der Stichpunkt-Karte ein Thema in eigenen Worten erklären lassen.")}
          <div className="line"><span>KI-Fassung anzeigen<div className="small muted">Aus: überall die Originalfassung der eingebauten Analyse. In den Lernnotizen lässt sich das auch direkt umschalten.</div></span>
            <input type="checkbox" checked={app.settings.showAIContent !== false} onChange={(e) => app.updateSettings({ showAIContent: e.target.checked })} /></div>
          <div className="line"><span>Modell im Speicher halten<div className="small muted">Danach ist der Arbeitsspeicher wieder frei. Nach der Hintergrund-Auswertung gibt Uni-Sheets ihn sofort frei.</div></span>
            <select value={ai.keepAliveMinutes} onChange={(e) => setAI({ keepAliveMinutes: Number(e.target.value) })}>
              {[[0, "Sofort freigeben"], [2, "2 Minuten"], [5, "5 Minuten"], [15, "15 Minuten"]].map(([v, l]) => <option key={v} value={v}>{l}</option>)}
              {![0, 2, 5, 15].includes(ai.keepAliveMinutes) && <option value={ai.keepAliveMinutes}>{ai.keepAliveMinutes} Minuten</option>}
            </select></div>
        </div>

        <div className="group glass-card">
          <h3>Feinabstimmung</h3>
          <div className="line"><span>Tempo und Gründlichkeit</span>
            <span className="seg">{PRESETS.map((p) => <button key={p.id} className={ai.preset === p.id ? "on" : ""} onClick={() => choosePreset(p.id)}>{p.label}</button>)}</span></div>
          <div className="small muted">{PRESETS.find((p) => p.id === ai.preset)?.detail}{ai.preset === recPreset ? " Passt zu deinem Rechner." : ""}</div>
          {ai.preset === "custom" && <>
            <div className="line"><span>Kontextlänge<div className="small muted">Wie viel Text das Modell auf einmal liest. Mehr = gründlicher, braucht mehr Arbeitsspeicher.</div></span>
              <select value={ai.contextTokens} onChange={(e) => setAI({ contextTokens: Number(e.target.value) })}>
                {[...new Set([...CONTEXT_CHOICES, ai.contextTokens])].sort((a, b) => a - b).map((v) => <option key={v} value={v}>{kTokens(v)} Tokens</option>)}</select></div>
            <div className="line"><span>Auflösung der Seitenbilder<div className="small muted">Höher = kleine Schrift und Formeln besser lesbar, aber langsamer.</div></span>
              <select value={ai.imageMaxSide} onChange={(e) => setAI({ imageMaxSide: Number(e.target.value) })}>
                {[...new Set([...IMAGE_CHOICES, ai.imageMaxSide])].sort((a, b) => a - b).map((v) => <option key={v} value={v}>{v.toLocaleString("de-DE")} px</option>)}</select></div>
            <div className="line"><span>Seitenbilder je Anfrage</span>
              <input type="number" min={1} max={6} value={ai.imagesPerCall} style={{ width: 64 }} onChange={(e) => setAI({ imagesPerCall: Math.min(6, Math.max(1, Number(e.target.value) || 1)) })} /></div>
            <div className="line"><span>Vor der Antwort nachdenken<div className="small muted">{canThink ? "Gründlicher bei Formeln und Zusammenhängen, aber deutlich langsamer." : "Das gewählte Modell kann das nicht."}</div></span>
              <input type="checkbox" disabled={!canThink} checked={ai.thinking} onChange={(e) => setAI({ thinking: e.target.checked })} /></div>
          </>}
          <div className="line"><span>Wirksam</span><span className="small muted">{kTokens(tuning.contextTokens)} Kontext · Bilder {tuning.imageMaxSide.toLocaleString("de-DE")} px · bis {tuning.imagesPerCall} Bilder · {tuning.thinking && canThink ? "mit Nachdenken" : "ohne Nachdenken"}</span></div>
          {ai.preset !== recPreset && <div className="row-l"><button className="btn small" onClick={() => setAI({ preset: recPreset })}>Empfehlung für deinen Rechner</button></div>}
          <div className="small muted">Gilt für neue Auswertungen. Schon ausgewertete Dateien bleiben, bis du „Neu auswerten …“ wählst.</div>
        </div>

        <div className="group glass-card">
          <h3>Auswertung</h3>
          <div className="line"><span>{act.refining ? `${act.refining.done} von ${act.refining.total} Dateien im aktuellen Modul ausgewertet` : !ready ? "Startet, sobald die Schritte oben erledigt sind." : act.power.block ? pausedText(act.power.block, act.power.percent) : waiting ? `Wartet auf den geplanten Durchlauf (${scheduleStatus(ai.schedule, now)})` : "Keine Auswertung offen"}
            {act.scheduledUntil !== null && !act.power.block && <div className="small muted">Geplanter Durchlauf bis {new Date(act.scheduledUntil).toLocaleTimeString("de-DE", { hour: "2-digit", minute: "2-digit" })}</div>}
            {act.refining?.currentFile && <div className="small muted">Gerade: {act.refining.currentFile}</div>}
            {act.power.override && <div className="small warn-text">Läuft auf Akku{act.power.percent !== null ? ` (${act.power.percent} %)` : ""}, nur dieser Lauf. Automatischer Stopp bei {LOW_BATTERY_PERCENT} %.</div>}</span>
            <span className="row-l">{act.refining ? <button className="btn" onClick={() => void api.aiStop()}>Anhalten</button>
              : <button className="btn" disabled={!ready || locked} onClick={() => void refine(false)}>{act.power.canOverride ? "Trotzdem auf Akku auswerten …" : waiting ? "Jetzt trotzdem auswerten" : "Jetzt auswerten"}</button>}
              <button className="btn" disabled={!ready || locked} onClick={() => void redo()}>Neu auswerten …</button></span></div>
          {act.refining && act.refining.total > 0 && <div className="ai-bar"><div style={{ width: `${Math.round((act.refining.done / act.refining.total) * 100)}%` }} /></div>}
          {act.lastError && <div className="small warn-text">⚠ {act.lastError}</div>}
          <div className="small muted">Die KI wertet nur aus, solange Uni-Sheets offen ist und der Rechner am Netzteil hängt. Ziehst du das Netzteil ab oder schließt das Fenster, pausiert sie sofort und macht später an derselben Stelle weiter.</div>
        </div>

        <div className="group glass-card">
          <h3>Geplanter Durchlauf</h3>
          <div className="line"><span>Durchlauf planen<div className="small muted">Z. B. nachts: Die KI wertet im gewählten Zeitraum neue, geänderte und unvollständige Dateien aus, während du den Rechner nicht brauchst.</div></span>
            <input type="checkbox" checked={ai.schedule.enabled} onChange={(e) => setSchedule({ enabled: e.target.checked })} /></div>
          {ai.schedule.enabled && <>
            <div className="line"><span>Zeitraum</span>
              <span className="row-l">von <input type="time" aria-label="Beginn" value={clock(ai.schedule.startMinutes)} onChange={(e) => { const m = parseClock(e.target.value); if (m !== null) setSchedule({ startMinutes: m }); }} />
                bis <input type="time" aria-label="Ende" value={clock(ai.schedule.endMinutes)} onChange={(e) => { const m = parseClock(e.target.value); if (m !== null) setSchedule({ endMinutes: m }); }} /></span></div>
            <div className="line"><span>Nur in diesem Zeitraum auswerten<div className="small muted">Tagsüber bleibt der Rechner frei. Neue Dateien bekommen sofort die eingebaute Analyse, die KI-Fassung folgt im nächsten Durchlauf.</div></span>
              <input type="checkbox" checked={ai.schedule.onlyInWindow} onChange={(e) => setSchedule({ onlyInWindow: e.target.checked })} /></div>
            <div className="line"><span>Im Durchlauf gründlich auswerten<div className="small muted">Mehr Text und Seitenbilder je Anfrage, höhere Auflösung, das Modell denkt nach. Genauer, aber etwa dreimal langsamer.</div></span>
              <input type="checkbox" checked={ai.schedule.thorough} onChange={(e) => setSchedule({ thorough: e.target.checked })} /></div>
            <div className="line"><span>Rechner dafür wach halten, auch zugeklappt<div className="small muted">Ab 6 Stunden vor Beginn, nur am Netzteil, bei offener App und solange etwas auszuwerten ist. Sperren und Zuklappen sind erlaubt. Ist alles fertig, darf der Rechner schlafen.</div></span>
              <input type="checkbox" checked={ai.schedule.keepAwake} onChange={(e) => setSchedule({ keepAwake: e.target.checked })} /></div>
            <div className="line"><span>Tiefenanalyse mit dem Nachtmodell<div className="small muted">Wertet Dateien, die nachts drankommen, ausführlich aus: längere Zusammenfassungen, mehr Stichpunkte und Begriffe, ohne Organisatorisches und Wiederholungen. Schließt „gründlich“ ein.</div></span>
              <input type="checkbox" checked={ai.schedule.deepAnalysis} onChange={(e) => setSchedule({ deepAnalysis: e.target.checked })} /></div>
            <div className="line"><span>Tagsüber Ausgewertetes nachts noch einmal gründlicher auswerten<div className="small muted">Kostet deutlich mehr Strom, weil jede Datei zweimal drankommt. Aus: Fertige Dateien bleiben, wie sie sind.</div></span>
              <input type="checkbox" checked={ai.schedule.improveDayFiles} onChange={(e) => setSchedule({ improveDayFiles: e.target.checked })} /></div>
            <div className="line"><span>Ausführliche Lernkarten vorbereiten<div className="small muted">Je Datei Karten mit erklärenden Antworten. „Karten erzeugen › Lokale KI“ übernimmt sie dann ohne Wartezeit; in deine Stapel kommen sie erst dort.</div></span>
              <input type="checkbox" checked={ai.schedule.prepareCards} onChange={(e) => setSchedule({ prepareCards: e.target.checked })} /></div>
            <div className="line"><span>Modul-Wissen verbessern<div className="small muted">Schreibt je Modul die Kurzbeschreibung in „Kontext/…/Modul.md“ (nur Entwürfe, nie deinen Text) und ergänzt belegte Notizen. Nur für Module, in denen sich etwas geändert hat. Der Modul-Chat liest diese Datei mit. Verwaltungsordner bleiben unberührt.</div></span>
              <input type="checkbox" checked={ai.schedule.improveKnowledge} onChange={(e) => setSchedule({ improveKnowledge: e.target.checked })} /></div>
            <div className="line"><span>Beim nächsten Durchlauf alles neu auswerten<div className="small muted">Einmalig: verwirft alle KI-Ergebnisse und wertet vollständig neu aus, z. B. nach einem Modellwechsel. Danach wieder nur Offenes.</div></span>
              <input type="checkbox" checked={ai.schedule.redoAllNext} onChange={(e) => setSchedule({ redoAllNext: e.target.checked })} /></div>
            <div className="line"><span>Nächster Durchlauf</span><span className="muted">{scheduleStatus(ai.schedule, now)}</span></div>
            <div className="small muted">Dafür muss das Fenster von Uni-Sheets offen sein (minimiert reicht) und der Rechner eingeschaltet am Netzteil hängen, er darf gesperrt und zugeklappt sein. Uni-Sheets startet nie von selbst und weckt den Rechner nicht. Fehlt eins davon, wartet der Durchlauf und startet von selbst, sobald beides passt und der Zeitraum noch läuft.</div>
          </>}
        </div>

        {ai.schedule.enabled && ai.provider === "ollama" && <MemoryReliefSection relief={ai.schedule.freeMemory} nightModel={modelFor(ai, "night")}
          onChange={(p) => setSchedule({ freeMemory: { ...ai.schedule.freeMemory, ...p } })} />}

        {server && ai.schedule.enabled && <LastNightRun />}

        {reachable && candidates.length > 0 && <div className="group glass-card">
          <h3>Bestes Modell finden</h3>
          <div className="small muted">Uni-Sheets gibt jedem Modell dieselben Aufgaben: eine Probe-Unterlage mit Seitenbild und einer organisatorischen Ablenkung auswerten, Fragen wie im Modul-Chat mit Quellen beantworten, bei fehlendem Stoff ehrlich bleiben und ausführliche Lernkarten wie im Nachtlauf schreiben. Daraus ergibt sich, welches Modell tagsüber, nachts und im Chat am besten passt.</div>
          {bench.running ? <>
            <div className="line"><span>Teste {Math.min(bench.done + 1, bench.total)} von {bench.total}{bench.step ? `: ${bench.step}` : ""}</span><button className="btn small" onClick={() => void api.aiCancelBenchmark()}>Abbrechen</button></div>
            <div className="ai-bar"><div style={{ width: `${Math.round((bench.done / Math.max(1, bench.total)) * 100)}%` }} /></div>
          </> : <div className="line"><span className="small muted">{candidates.length} Modell(e) · etwa {candidates.length * 2} Minuten</span>
            <span className="row-l">{!!bench.results.length && untested.length > 0 && <button className="btn" disabled={!!pulling || locked} onClick={() => void benchmark(untested)}>Nur neue testen ({untested.length})</button>}
              <button className="btn" disabled={!!pulling || locked} onClick={() => void benchmark(candidates)}>{bench.results.length ? "Erneut vergleichen" : "Modelle vergleichen"}</button></span></div>}
          {[...bench.results].sort((a, b) => dayScore(b) - dayScore(a)).map((r) => {
            const q = qualityOf(r), rec = rolesFor(r.model, "rec"), use = rolesFor(r.model, "use");
            return <div className="line ai-installed" key={r.model}>
              <span><span className="ai-model-title">{r.model}{rec.map((x) => <Badge key={x} tone="ok">Empfohlen: {x}</Badge>)}{use.length > 0 && <Badge tone="accent">In Verwendung: {use.join(", ")}</Badge>}</span>
                {r.score && q != null ? <>
                  <span className="row-l"><span className="ai-bar" style={{ width: 180, display: "inline-block" }}><div style={{ width: `${q}%` }} /></span><b className="small">Qualität {q}</b><span className="small muted">Tempo {r.score.speed}/20</span></span>
                  <span className="small muted">{[`Aufbau ${r.score.structure}/25`, `Inhalt ${r.score.facts}/25`, `Formeln ${r.score.accuracy}/10`, `Bild ${r.vision ? `${r.score.image}/20` : "–"}`,
                    ...(r.tasks ? [`Antworten ${r.tasks.answer + r.tasks.citation}/15`, `Ehrlichkeit ${r.tasks.honesty}/10`, `Karten ${r.tasks.cards}/10`,
                      ...(r.tasks.relevance !== undefined ? [`Nichts Überflüssiges ${r.tasks.relevance}/10`] : []), ...(r.tasks.depth !== undefined ? [`Ausführlich ${r.tasks.depth}/10`] : []),
                      ...(tasksCurrent(r.tasks) ? [] : ["älterer Test"])] : ["Fragen und Karten nicht getestet"])].join(" · ")}</span>
                  <span className="small muted">{[`Auswertung ${sec(r.ms)}`, r.answerMs != null ? `Chat-Antwort ${sec(r.answerMs)}` : "", r.tokensPerSecond ? `${Math.round(r.tokensPerSecond)} Token/s` : "", r.loadMs != null ? `Laden ${sec(r.loadMs)}` : "",
                    filesPerHour(r) ? `nachts etwa ${filesPerHour(r)} kurze Dateien je Stunde` : ""].filter(Boolean).join(" · ")}</span>
                </> : <span className="small warn-text">⚠ {r.error ?? "Kein Ergebnis"}</span>}</span>
              {r.score && <select className="small" value="" aria-label={`${r.model} verwenden für`} onChange={(e) => { if (e.target.value) useFor(e.target.value as AIRole, r.model); }}>
                <option value="">Verwenden …</option><option value="background">Tagsüber (Hintergrund)</option><option value="night">Für den Nachtlauf</option><option value="chat">Für Chat und Erklärungen</option></select>}
            </div>;
          })}
          {!bench.running && bench.results.length > 0 && !matchesRecs && <div className="line"><span className="small">💡 Empfehlung für deinen Rechner: tagsüber {recs.day ?? "–"}, nachts {recs.night ?? "–"}, Chat {recs.chat ?? "–"}.</span>
            <button className="btn small" onClick={applyRecs}>Alle übernehmen</button></div>}
          <div className="small muted">Qualität (0–100) aus Aufbau, Inhalt, exakten Formeln, Bildverständnis, Antworten mit Quellen, Ehrlichkeit, Lernkarten, ausführlichen Erklärungen und ob Organisatorisches weggelassen wird. Tempo zählt nur für die Empfehlung „tagsüber“ und „Chat“. Die Ergebnisse bleiben gespeichert. Die Hintergrund-Auswertung pausiert während des Vergleichs, andere Modelle werden danach sofort aus dem Arbeitsspeicher genommen.</div>
        </div>}

        {ai.provider === "ollama" && reachable && <div className="group glass-card">
          <h3>Modelle verwalten</h3>
          {allModels.length === 0 && <div className="muted small">Noch keine Modelle auf diesem Rechner.</div>}
          {allModels.map((m) => {
            const mem = loadedBytes(m.name);
            const verdict = verdictFor(m);
            const result = benchOf(m.name);
            return <div className="line ai-installed" key={m.name}>
              <span className="ai-model-name"><Icon name="cube" size={16} /><span>
                <span className="ai-model-title">{m.name}{sameModel(m.name, ai.model) && <Badge tone="accent">In Verwendung</Badge>}{mem != null && <Badge tone="ok">Im Arbeitsspeicher · {gb(mem)}</Badge>}</span>
                <span className="small muted">{[m.parameterSize && `${m.parameterSize} Parameter`, m.quantization, gb(m.sizeBytes)].filter(Boolean).join(" · ")}</span>
                <span className="ai-model-title"><Badge tone={VERDICT_TONE[verdict]}>{VERDICT_LABELS[verdict]}</Badge>{result?.score && <Badge>Qualität {qualityOf(result)}</Badge>}</span>
                {notesOf(m).map((n, i) => <span key={i} className={`small ${n.level === "good" ? "muted" : n.level === "warn" ? "warn-text" : "bad-text"}`}>{n.level === "good" ? "✓" : n.level === "warn" ? "⚠" : "⊗"} {n.text}</span>)}</span></span>
              <span className="row-l">{busyModel === m.name ? <span className="spinner" /> : <>
                {mem != null && <button className="btn small" title="Nimmt das Modell sofort aus dem Arbeitsspeicher." onClick={() => void unload(m.name)}>Freigeben</button>}
                {!sameModel(m.name, ai.model) && verdict !== "unusable" && <button className="btn small" onClick={() => choose(m.name)}>Verwenden</button>}
                <button className="btn small danger" title="Modell löschen" onClick={() => void del(m.name)}><Icon name="trash" size={14} /></button></>}</span>
            </div>;
          })}
          <div className="row-l"><input className="grow" placeholder="Weiteres Modell laden, z. B. gemma4:e4b" value={other} onChange={(e) => setOther(e.target.value)} onKeyDown={(e) => { if (e.key === "Enter" && other.trim() && !pulling) { pull(other.trim()); setOther(""); } }} />
            <button className="btn" disabled={!other.trim() || !!pulling} onClick={() => { pull(other.trim()); setOther(""); }}>Herunterladen</button></div>
          {pulling && !sameModel(pulling.model, ai.model) && <div className="line small"><span>{pulling.model}: {pulling.status}{pulling.fraction != null ? ` · ${Math.round(pulling.fraction * 100)} %` : ""}</span><button className="btn small" onClick={() => void api.aiCancelPull()}>Abbrechen</button></div>}
          {manageError && <div className="small warn-text">⚠ {manageError}</div>}
          <div className="small muted">{allModels.length} Modell(e), zusammen {gb(allModels.reduce((a, m) => a + (m.sizeBytes ?? 0), 0)) || "0 MB"} auf der Festplatte. Ob Ollama läuft, siehst du am Lama-Symbol im Infobereich der Taskleiste; dort lässt es sich auch beenden. <a href="#" onClick={(e) => { e.preventDefault(); void api.openExternal(VISION_MODELS_URL); }}>Modelle bei Ollama ansehen ↗</a></div>
        </div>}

        {ai.provider === "ollama" && reachable && <div className="group glass-card">
          <h3>Ollama-Einstellungen</h3>
          <div className="small muted">✓ Kontextlänge, Speicherzeit und Nachdenken schickt Uni-Sheets bei jeder Anfrage selbst mit. Den Regler „Context length“ in Ollama musst du dafür nicht ändern; er gilt nur für andere Programme.</div>
          <div className="small muted">🔒 „Expose Ollama to the network“ ausgeschaltet lassen: Dann erreicht nur dieser Rechner dein Modell.</div>
          <div className="small muted">↻ Ollama aktualisiert sich selbst (Hinweis am Lama-Symbol). Neue Versionen machen Modelle oft schneller.</div>
          {status?.version && <div className="small muted">Installierte Version: {status.version}</div>}
        </div>}

        <div className="group glass-card">
          <button className="disclosure" onClick={() => setAdvanced(!advanced)}>{advanced ? "▾" : "▸"} Erweitert</button>
          {advanced && <>
            <div className="line"><span>Server-Adresse</span><span className="row-l"><input value={ai.baseURL} onChange={(e) => setAI({ baseURL: e.target.value })} style={{ width: 240 }} />
              <button className="btn small" onClick={() => setAI({ baseURL: ai.provider === "openai" ? DEFAULT_OPENAI_URL : DEFAULT_OLLAMA_URL })}>Standard</button></span></div>
            {!isLoopbackURL(ai.baseURL) && <div className="small warn-text">⚠ Diese Adresse liegt nicht auf diesem Rechner. Inhalte deiner Unterlagen würden über das Netzwerk geschickt.</div>}
          </>}
        </div>
      </>}

      <div className="group glass-card"><div className="small muted">🔒 Uni-Sheets spricht nur mit dem KI-Programm auf diesem Rechner. Deine Unterlagen verlassen den Rechner nicht; nur das Modell selbst wird einmalig aus dem Internet geladen.</div></div>
    </>
  );
}

/** Auswahl des Modells für eine Aufgabe, mit Empfehlung aus dem Vergleich. Spiegel: `RolePicker` in LocalAISettingsTab.swift. */
function RolePicker({ label, hint, value, sameAs, models, recommended, onChange }: {
  label: string; hint: string; value: string; sameAs: string | null; models: string[]; recommended?: string; onChange: (v: string) => void;
}) {
  const current = value ? models.find((m) => sameModel(m, value)) ?? value : "";
  const choices = !value || models.some((m) => sameModel(m, value)) ? models : [...models, value];
  return (
    <div className="line"><span>{label}<div className="small muted">{hint}</div></span>
      <span className="row-l">
        <select value={current} onChange={(e) => onChange(e.target.value)} aria-label={label}>
          {sameAs !== null && <option value="">{sameAs}</option>}
          {sameAs === null && !value && <option value="">Bitte wählen</option>}
          {choices.map((m) => <option key={m} value={m}>{m === recommended ? `${m} (empfohlen)` : m}</option>)}
        </select>
        {recommended && !sameModel(recommended, value || "") && <button className="btn small" title={`${recommended} übernehmen`} onClick={() => onChange(recommended)}>Empfehlung</button>}
      </span>
    </div>
  );
}
