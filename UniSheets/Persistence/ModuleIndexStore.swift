import Foundation

/// Lädt und speichert Modul-Indizes (`Indexes/<moduleNodeID>.json`).
struct ModuleIndexStore: Sendable {
    let paths: AppSupportPaths
    let files: JSONFileStore

    func load(moduleNodeID: UUID) async -> ModuleIndex? {
        await files.load(ModuleIndex.self, from: paths.indexFile(for: moduleNodeID))
    }

    func save(_ index: ModuleIndex) async throws {
        try await files.save(index, to: paths.indexFile(for: index.moduleNodeID))
    }

    func delete(moduleNodeID: UUID) async throws {
        try await files.delete(paths.indexFile(for: moduleNodeID))
    }

    /// Entfernt Indizes von Modulen, die nicht mehr im Graphen existieren.
    func pruneOrphans(keeping moduleIDs: Set<UUID>) async {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(at: paths.indexesDirectory, includingPropertiesForKeys: nil) else { return }
        for file in contents where file.pathExtension == "json" {
            let name = file.deletingPathExtension().lastPathComponent
            if let id = UUID(uuidString: name), !moduleIDs.contains(id) {
                try? await files.delete(file)
            }
        }
    }
}
