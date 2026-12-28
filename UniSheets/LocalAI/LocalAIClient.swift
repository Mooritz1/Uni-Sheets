import Foundation

/// Fehler der lokalen KI. Spiegel: `LocalAIError` in `windows/src/core/localai/client.ts`.
struct LocalAIError: LocalizedError, Sendable {
    enum Kind: Sendable { case unreachable, model, server, timeout, cancelled }
    var message: String
    var kind: Kind
    /// Das Modell passt nicht in den freien Arbeitsspeicher (dann ist `kind == .model`).
    var outOfMemory = false
    var errorDescription: String? { message }

    /// Fehlerantwort des Servers einordnen. Kann das Modell gar nicht laden, trifft das jede Datei: `.model` hält den Lauf an,
    /// `.server` überspringt nur die eine Datei. Spiegel: `serverError` in `windows/src/core/localai/client.ts`.
    static func server(status: Int?, text: String) -> LocalAIError {
        let lower = text.lowercased()
        let tooBig = lower.contains("more system memory") || lower.contains("insufficient memory")
            || (lower.contains("requires") && lower.contains("available") && (lower.contains("gib") || lower.contains("mib")))
        if tooBig {
            let sizes = text.matches(of: /([\d.]+) ?([GM]iB)/).prefix(2).map { "\($0.1.replacing(".", with: ",")) \($0.2)" }
            let detail = sizes.count == 2 ? " (nötig \(sizes[0]), frei \(sizes[1]))" : ""
            return LocalAIError(message: "Das Modell passt nicht in den freien Arbeitsspeicher\(detail). Andere Programme schließen oder ein kleineres Modell wählen.",
                                kind: .model, outOfMemory: true)
        }
        if ["failed to load", "load failed", "unable to load model"].contains(where: lower.contains) {
            return LocalAIError(message: "Das Modell lässt sich nicht laden: \(text)", kind: .model)
        }
        return LocalAIError(message: status.map { "Server meldet \($0): \(text)" } ?? text, kind: status == 404 ? .model : .server)
    }
}

struct InstalledModel: Hashable, Sendable, Identifiable {
    var name: String
    var sizeBytes: Int64?
    var parameterSize: String?
    var quantization: String?
    var family: String?
    var id: String { name }
}

/// Angaben aus `/api/show` (Ollama). `readable == false`: Ollama kann das Modell nicht lesen (defekt oder zu neu).
struct ModelInfo: Sendable, Equatable {
    var readable: Bool
    var capabilities: [String] = []
    var contextLength: Int?
    var error: String?
    var vision: Bool { capabilities.contains("vision") }
    var thinking: Bool { capabilities.contains("thinking") }
}

/// Antwort samt Messwerten (für Vergleich und Probelauf).
struct AIChatResult: Sendable {
    var text: String
    /// Ausgegebene Token (falls der Server sie meldet).
    var outputTokens: Int?
    /// Token je Sekunde beim Schreiben der Antwort (ohne Laden und Einlesen).
    var tokensPerSecond: Double?
    /// Gesamtdauer inklusive Laden des Modells.
    var seconds: Double
}

struct AIServerStatus: Sendable, Equatable {
    var reachable: Bool
    var version: String?
    var models: [InstalledModel]
    var error: String?
}

/// Eine Anfrage an das Modell.
struct AIChatRequest: Sendable {
    var system: String
    var prompt: String
    /// JPEG-Daten der Seitenbilder.
    var images: [Data] = []
    /// JSON-Schema der Antwort als JSON-Text (strukturierte Ausgabe).
    var schema: String? = nil
    var maxTokens: Int? = nil
    var temperature: Double = 0.2
    /// nil = aus den Einstellungen (`LocalAISettings.tuning`).
    var contextTokens: Int? = nil
}

/// HTTP-Client für Ollama (`/api/…`) und OpenAI-kompatible Server (`/v1/chat/completions`).
/// Spiegel: `LocalAIClient` in `windows/src/core/localai/client.ts`. Anfragen gehen nur an `settings.baseURL`.
struct LocalAIClient: Sendable {
    var settings: LocalAISettings
    var session: URLSession = .shared
    var timeout: TimeInterval = 300
    /// Gesetzt: Schon beantwortete Anfragen kommen von hier statt noch einmal vom Modell.
    var journal: ReplyJournal?

    static func ollamaBase(_ url: String) -> String {
        var b = url.trimmingCharacters(in: .whitespaces)
        while b.hasSuffix("/") { b.removeLast() }
        for suffix in ["/v1", "/api"] where b.hasSuffix(suffix) { b.removeLast(suffix.count) }
        return b
    }

    static func openAIBase(_ url: String) -> String {
        var b = url.trimmingCharacters(in: .whitespaces)
        while b.hasSuffix("/") { b.removeLast() }
        if b.range(of: #"/v\d+$"#, options: .regularExpression) != nil { return b }
        return b + "/v1"
    }

    // MARK: Grundlagen

    private func request(_ urlString: String, body: [String: Any]? = nil, method: String? = nil, timeout: TimeInterval? = nil) async throws -> Data {
        guard let url = URL(string: urlString) else { throw LocalAIError(message: "Ungültige Server-Adresse", kind: .unreachable) }
        var req = URLRequest(url: url, timeoutInterval: timeout ?? self.timeout)
        req.httpMethod = method ?? (body == nil ? "GET" : "POST")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw LocalAIError(message: "Abgebrochen", kind: .cancelled)
            case .timedOut: throw LocalAIError(message: "Zeitüberschreitung des lokalen KI-Servers", kind: .timeout)
            default: throw LocalAIError(message: "Lokaler KI-Server nicht erreichbar (\(error.localizedDescription))", kind: .unreachable)
            }
        } catch is CancellationError {
            throw LocalAIError(message: "Abgebrochen", kind: .cancelled)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard status < 400 else {
            var message = String(decoding: data.prefix(300), as: UTF8.self)
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let e = json["error"] as? String { message = e }
                if let e = (json["error"] as? [String: Any])?["message"] as? String { message = e }
            }
            throw LocalAIError.server(status: status, text: message)
        }
        return data
    }

    private func json(_ data: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    // MARK: Status, Fähigkeiten, Download

    func status() async -> AIServerStatus {
        do {
            if settings.provider == .openAI {
                let j = json(try await request("\(Self.openAIBase(settings.baseURL))/models", timeout: 5))
                let models = (j["data"] as? [[String: Any]] ?? []).compactMap { ($0["id"] as? String).map { InstalledModel(name: $0) } }
                return AIServerStatus(reachable: true, models: models)
            }
            let base = Self.ollamaBase(settings.baseURL)
            let v = json(try await request("\(base)/api/version", timeout: 5))
            let t = json(try await request("\(base)/api/tags", timeout: 5))
            let models = (t["models"] as? [[String: Any]] ?? []).compactMap { m -> InstalledModel? in
                guard let name = (m["name"] ?? m["model"]) as? String else { return nil }
                let details = m["details"] as? [String: Any]
                func detail(_ k: String) -> String? { (details?[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
                return InstalledModel(name: name, sizeBytes: (m["size"] as? NSNumber)?.int64Value, parameterSize: detail("parameter_size"),
                                      quantization: detail("quantization_level"), family: detail("family"))
            }
            return AIServerStatus(reachable: true, version: v["version"] as? String, models: models)
        } catch {
            return AIServerStatus(reachable: false, models: [], error: error.localizedDescription)
        }
    }

    /// Fähigkeiten eines Ollama-Modells („completion“, „vision“, „thinking“). Sonst leer (unbekannt).
    func capabilities(_ model: String? = nil) async -> [String] {
        let name = model ?? settings.model
        guard settings.provider == .ollama, !name.isEmpty else { return [] }
        let key = "\(Self.ollamaBase(settings.baseURL))|\(name)"
        if let hit = await CapabilityCache.shared.get(key) { return hit }
        guard let data = try? await request("\(Self.ollamaBase(settings.baseURL))/api/show", body: ["model": name], timeout: 10) else { return [] }
        let caps = (json(data)["capabilities"] as? [String]) ?? []
        await CapabilityCache.shared.set(key, caps)
        return caps
    }

    /// Fähigkeiten und Lesbarkeit eines installierten Modells (nur Ollama; sonst nil).
    func modelInfo(_ name: String) async -> ModelInfo? {
        guard settings.provider == .ollama, !name.isEmpty else { return nil }
        do {
            let j = json(try await request("\(Self.ollamaBase(settings.baseURL))/api/show", body: ["model": name], timeout: 15))
            let caps = (j["capabilities"] as? [String]) ?? []
            let info = j["model_info"] as? [String: Any] ?? [:]
            let ctx = info.first { $0.key.hasSuffix(".context_length") }.flatMap { ($0.value as? NSNumber)?.intValue }
            return ModelInfo(readable: !caps.isEmpty, capabilities: caps, contextLength: ctx, error: caps.isEmpty ? "Ollama meldet keine Fähigkeiten" : nil)
        } catch let e as LocalAIError where e.kind == .unreachable || e.kind == .timeout {
            return nil
        } catch {
            return ModelInfo(readable: false, error: (error as? LocalAIError)?.message ?? error.localizedDescription)
        }
    }

    /// Kann das gewählte Modell Bilder lesen? OpenAI-kompatibel: unbekannt → ja versuchen.
    func supportsVision() async -> Bool {
        guard settings.vision else { return false }
        if settings.provider != .ollama { return true }
        let caps = await capabilities()
        return caps.isEmpty || caps.contains("vision")
    }

    /// Lädt ein Modell herunter (nur Ollama). `progress`: (Status, Anteil 0…1).
    func pull(_ model: String, progress: @Sendable @escaping (String, Double?) -> Void) async throws {
        guard settings.provider == .ollama else {
            throw LocalAIError(message: "Herunterladen geht nur mit Ollama. In LM Studio lädst du Modelle in der App selbst.", kind: .server)
        }
        guard let url = URL(string: "\(Self.ollamaBase(settings.baseURL))/api/pull") else { throw LocalAIError(message: "Ungültige Server-Adresse", kind: .unreachable) }
        var req = URLRequest(url: url, timeoutInterval: 3600)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["model": model, "stream": true])
        let bytes: URLSession.AsyncBytes, response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: req)
        } catch {
            if (error as? URLError)?.code == .cancelled || error is CancellationError { throw LocalAIError(message: "Download abgebrochen", kind: .cancelled) }
            throw LocalAIError(message: "Lokaler KI-Server nicht erreichbar (\(error.localizedDescription))", kind: .unreachable)
        }
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw LocalAIError(message: "Download nicht möglich (\(http.statusCode))", kind: http.statusCode == 404 ? .model : .server)
        }
        do {
            for try await line in bytes.lines {
                guard let data = line.data(using: .utf8), let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                if let e = j["error"] as? String { throw LocalAIError(message: e, kind: .model) }
                let total = (j["total"] as? NSNumber)?.doubleValue ?? 0
                let done = (j["completed"] as? NSNumber)?.doubleValue ?? 0
                progress(j["status"] as? String ?? "", total > 0 ? min(1, done / total) : nil)
            }
        } catch let e as LocalAIError {
            throw e
        } catch {
            throw LocalAIError(message: "Download abgebrochen", kind: .cancelled)
        }
        await CapabilityCache.shared.remove("\(Self.ollamaBase(settings.baseURL))|\(model)")
    }

    // MARK: Anfragen

    func chat(_ r: AIChatRequest) async throws -> String {
        guard let journal else { return try await chatDetailed(r).text }
        try Task.checkCancellation()
        let key = ReplyJournal.key(r, settings: settings)
        if let known = journal.reply(for: key) { return known }
        let text = try await chatDetailed(r).text
        journal.store(text, for: key)
        return text
    }

    /// Wie `chat`, mit Dauer und Tempo.
    func chatDetailed(_ r: AIChatRequest) async throws -> AIChatResult {
        guard !settings.model.isEmpty else { throw LocalAIError(message: "Kein Modell gewählt", kind: .model) }
        let start = Date()
        let schema = r.schema.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) }
        let tuning = settings.tuning
        if settings.provider == .openAI {
            let (text, tokens) = try await chatOpenAI(r, schema: schema)
            let secs = Date().timeIntervalSince(start)
            return AIChatResult(text: text, outputTokens: tokens, tokensPerSecond: tokens.map { Double($0) / max(secs, 0.001) }, seconds: secs)
        }
        let caps = await capabilities()
        let think = tuning.thinking && caps.contains("thinking")
        var user: [String: Any] = ["role": "user", "content": r.prompt]
        if !r.images.isEmpty { user["images"] = r.images.map { $0.base64EncodedString() } }
        var options: [String: Any] = ["temperature": r.temperature, "num_ctx": r.contextTokens ?? tuning.contextTokens]
        if let max = r.maxTokens { options["num_predict"] = think ? max * 3 : max }
        var body: [String: Any] = [
            "model": settings.model, "stream": false,
            "keep_alive": "\(max(0, settings.keepAliveMinutes))m",
            "messages": [["role": "system", "content": r.system], user],
            "options": options,
        ]
        if let schema { body["format"] = schema }
        // Denkende Modelle: standardmäßig ohne „Nachdenken“ (viel schneller), bei „Gründlich“ mit.
        if caps.contains("thinking") { body["think"] = think }
        let j = json(try await request("\(Self.ollamaBase(settings.baseURL))/api/chat", body: body))
        guard let content = (j["message"] as? [String: Any])?["content"] as? String else {
            throw LocalAIError(message: "Leere Antwort des Modells", kind: .server)
        }
        let count = (j["eval_count"] as? NSNumber)?.intValue
        let nanos = (j["eval_duration"] as? NSNumber)?.doubleValue
        let tps = count.flatMap { c in nanos.flatMap { $0 > 0 ? Double(c) / ($0 / 1e9) : nil } }
        return AIChatResult(text: content, outputTokens: count, tokensPerSecond: tps, seconds: Date().timeIntervalSince(start))
    }

    /// Antwort Stück für Stück (Ollama-Stream), für den Modul-Chat. OpenAI-kompatible Server: ganze Antwort auf einmal.
    /// `onDelta` bekommt jeweils den neuen Text.
    func chatStream(_ r: AIChatRequest, onDelta: @Sendable (String) -> Void) async throws -> AIChatResult {
        guard !settings.model.isEmpty else { throw LocalAIError(message: "Kein Modell gewählt", kind: .model) }
        let start = Date()
        if settings.provider == .openAI {
            let (text, tokens) = try await chatOpenAI(r, schema: nil)
            onDelta(text)
            let secs = Date().timeIntervalSince(start)
            return AIChatResult(text: text, outputTokens: tokens, tokensPerSecond: tokens.map { Double($0) / max(secs, 0.001) }, seconds: secs)
        }
        let caps = await capabilities()
        let tuning = settings.tuning
        let think = tuning.thinking && caps.contains("thinking")
        var options: [String: Any] = ["temperature": r.temperature, "num_ctx": r.contextTokens ?? tuning.contextTokens]
        if let max = r.maxTokens { options["num_predict"] = think ? max * 3 : max }
        var body: [String: Any] = [
            "model": settings.model, "stream": true,
            "keep_alive": "\(max(0, settings.keepAliveMinutes))m",
            "messages": [["role": "system", "content": r.system], ["role": "user", "content": r.prompt]],
            "options": options,
        ]
        if caps.contains("thinking") { body["think"] = think }
        guard let url = URL(string: "\(Self.ollamaBase(settings.baseURL))/api/chat") else {
            throw LocalAIError(message: "Ungültige Server-Adresse", kind: .unreachable)
        }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        var text = ""
        var count: Int?, nanos: Double?
        do {
            let (bytes, response) = try await session.bytes(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 200
            if status >= 400 {
                var raw = ""
                for try await line in bytes.lines { raw += line; if raw.count > 300 { break } }
                let message = (json(Data(raw.utf8))["error"] as? String) ?? raw
                throw LocalAIError.server(status: status, text: message)
            }
            for try await line in bytes.lines {
                try Task.checkCancellation()
                let j = json(Data(line.utf8))
                if let e = j["error"] as? String { throw LocalAIError.server(status: nil, text: e) }
                if let piece = (j["message"] as? [String: Any])?["content"] as? String, !piece.isEmpty {
                    text += piece
                    onDelta(piece)
                }
                if j["done"] as? Bool == true {
                    count = (j["eval_count"] as? NSNumber)?.intValue
                    nanos = (j["eval_duration"] as? NSNumber)?.doubleValue
                }
            }
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw LocalAIError(message: "Abgebrochen", kind: .cancelled)
            case .timedOut: throw LocalAIError(message: "Zeitüberschreitung des lokalen KI-Servers", kind: .timeout)
            default: throw LocalAIError(message: "Lokaler KI-Server nicht erreichbar (\(error.localizedDescription))", kind: .unreachable)
            }
        } catch is CancellationError {
            throw LocalAIError(message: "Abgebrochen", kind: .cancelled)
        }
        let tps = count.flatMap { c in nanos.flatMap { $0 > 0 ? Double(c) / ($0 / 1e9) : nil } }
        return AIChatResult(text: text, outputTokens: count, tokensPerSecond: tps, seconds: Date().timeIntervalSince(start))
    }

    private func chatOpenAI(_ r: AIChatRequest, schema: Any?) async throws -> (String, Int?) {
        let user: Any
        if r.images.isEmpty {
            user = r.prompt
        } else {
            user = [["type": "text", "text": r.prompt]] + r.images.map {
                ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\($0.base64EncodedString())"]] as [String: Any]
            }
        }
        var body: [String: Any] = [
            "model": settings.model, "temperature": r.temperature, "stream": false,
            "messages": [["role": "system", "content": r.system], ["role": "user", "content": user]],
        ]
        if let max = r.maxTokens { body["max_tokens"] = max }
        let url = "\(Self.openAIBase(settings.baseURL))/chat/completions"
        var data: Data
        do {
            var withSchema = body
            if let schema { withSchema["response_format"] = ["type": "json_schema", "json_schema": ["name": "antwort", "strict": false, "schema": schema]] }
            data = try await request(url, body: withSchema)
        } catch let e as LocalAIError where e.kind == .server && schema != nil {
            // Manche Server kennen `response_format` nicht – dann ohne Schema (die Prompts beschreiben das Format).
            data = try await request(url, body: body)
        }
        let j = json(data)
        guard let content = ((j["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? String else {
            throw LocalAIError(message: "Leere Antwort des Modells", kind: .server)
        }
        return (content, ((j["usage"] as? [String: Any])?["completion_tokens"] as? NSNumber)?.intValue)
    }

    /// Gibt den Arbeitsspeicher sofort frei (Ollama: Modell entladen).
    func unload(_ model: String? = nil, timeout: TimeInterval = 10) async {
        let name = model ?? settings.model
        guard settings.provider == .ollama, !name.isEmpty else { return }
        _ = try? await request("\(Self.ollamaBase(settings.baseURL))/api/generate", body: ["model": name, "keep_alive": 0], timeout: timeout)
    }

    // MARK: Modellverwaltung (Ollama)

    /// Löscht ein heruntergeladenes Modell von der Festplatte.
    func delete(_ model: String) async throws {
        guard settings.provider == .ollama else {
            throw LocalAIError(message: "Modelle löschst du in LM Studio unter „My Models“.", kind: .server)
        }
        _ = try await request("\(Self.ollamaBase(settings.baseURL))/api/delete", body: ["model": model], method: "DELETE", timeout: 30)
        await CapabilityCache.shared.remove("\(Self.ollamaBase(settings.baseURL))|\(model)")
    }

    /// Modelle, die gerade im Arbeitsspeicher geladen sind (Name → belegte Bytes).
    func loaded() async -> [String: Int64] {
        guard settings.provider == .ollama,
              let data = try? await request("\(Self.ollamaBase(settings.baseURL))/api/ps", timeout: 5) else { return [:] }
        var out: [String: Int64] = [:]
        for m in (json(data)["models"] as? [[String: Any]]) ?? [] {
            guard let name = (m["name"] ?? m["model"]) as? String else { continue }
            out[name] = (m["size"] as? NSNumber)?.int64Value ?? 0
        }
        return out
    }
}

/// Zwischenspeicher für `/api/show` (Fähigkeiten ändern sich nur nach einem neuen Download).
actor CapabilityCache {
    static let shared = CapabilityCache()
    private var store: [String: [String]] = [:]
    func get(_ key: String) -> [String]? { store[key] }
    func set(_ key: String, _ value: [String]) { store[key] = value }
    func remove(_ key: String) { store[key] = nil }
}
