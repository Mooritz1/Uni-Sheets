import AppKit
import Darwin

/// macOS-Zugriff für das Speicher-Freimachen: laufende Apps samt Speicher, verfügbarer Speicher, Leerlaufzeit,
/// höfliches Beenden (wie ⌘Q) und Neustart.
@MainActor
final class MacMemorySystem: MemoryReliefSystem {
    var physicalBytes: Int64 { Int64(ProcessInfo.processInfo.physicalMemory) }

    func availableBytes() -> Int64 {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let page = Int64(getpagesize())
        // frei + inaktiv + spekulativ + löschbar: lässt sich ohne Auslagern sofort wiederverwenden.
        let pages = Int64(stats.free_count) + Int64(stats.inactive_count) + Int64(stats.speculative_count) + Int64(stats.purgeable_count)
        return pages * page
    }

    func idleSeconds() -> Double {
        let any = CGEventType(rawValue: ~0) ?? .null
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
    }

    func runningApps() -> [RunningApp] {
        let footprints = Footprints()
        return NSWorkspace.shared.runningApplications.compactMap { app -> RunningApp? in
            guard app.activationPolicy == .regular, !app.isTerminated,
                  let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
            let name = app.localizedName ?? app.bundleURL?.deletingPathExtension().lastPathComponent ?? id
            return RunningApp(id: id, name: name, memoryBytes: footprints.total(of: app.processIdentifier), launchPath: app.bundleURL?.path)
        }
    }

    private func application(_ id: String) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: id).first { !$0.isTerminated }
    }

    func isRunning(_ id: String) -> Bool { application(id) != nil }

    func requestQuit(_ id: String) -> Bool {
        // `terminate()` ist die höfliche Bitte (Apple-Event „quit“). Kein `forceTerminate()`, nie.
        var accepted = false
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: id) where !app.isTerminated { accepted = app.terminate() || accepted }
        return accepted
    }

    func launch(path: String) async -> Bool {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        do {
            _ = try await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: config)
            return true
        } catch {
            return false
        }
    }

    /// Speicher eines Prozesses samt seiner Unterprozesse (z. B. Hilfsprozesse von Browsern), wie ihn die Aktivitätsanzeige als „Speicher“ nennt.
    /// Hilfsprozesse, die über launchd gestartet werden (z. B. Safaris Web-Inhalte), lassen sich nicht zuordnen; die Zahl ist deshalb eine Untergrenze.
    private struct Footprints {
        private var children: [pid_t: [pid_t]] = [:]

        init() {
            let capacity = Int(proc_listallpids(nil, 0))
            guard capacity > 0 else { return }
            var pids = [pid_t](repeating: 0, count: capacity + 64)
            let bytes = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
            guard bytes > 0 else { return }
            for pid in pids.prefix(Int(bytes) / MemoryLayout<pid_t>.stride) where pid > 0 {
                var info = proc_bsdinfo()
                let size = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.stride))
                if size == Int32(MemoryLayout<proc_bsdinfo>.stride) { children[pid_t(info.pbi_ppid), default: []].append(pid) }
            }
        }

        func total(of root: pid_t) -> Int64 {
            var sum: Int64 = 0
            var stack = [root]
            var seen = Set<pid_t>()
            while let pid = stack.popLast() {
                guard seen.insert(pid).inserted else { continue }
                sum += footprint(pid)
                stack += children[pid] ?? []
            }
            return sum
        }

        private func footprint(_ pid: pid_t) -> Int64 {
            var usage = rusage_info_v4()
            let result = withUnsafeMutablePointer(to: &usage) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            return result == 0 ? Int64(clamping: usage.ri_phys_footprint) : 0
        }
    }
}

/// Ollama-Anbindung für `MemoryReliefRunner` über `LocalAIClient`.
@MainActor
final class OllamaMemoryModels: MemoryReliefModels {
    private let settings: () -> LocalAISettings
    init(settings: @escaping () -> LocalAISettings) { self.settings = settings }

    private func client() -> LocalAIClient { LocalAIClient(settings: settings()) }

    func sizeBytes(of model: String) async -> Int64? {
        let status = await client().status()
        return status.models.first { MemoryReliefRunner.sameModel($0.name, model) }?.sizeBytes
    }

    func loaded() async -> [String: Int64] { await client().loaded() }

    func unload(_ model: String) async { await client().unload(model) }
}
