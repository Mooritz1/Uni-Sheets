import CoreServices
import Foundation
import OSLog

/// Eine Dateisystem-Änderung aus FSEvents.
struct FileChangeEvent: Sendable, Hashable {
    enum Kind: Sendable, Hashable { case created, removed, renamed, modified, other }

    var url: URL
    var kind: Kind
    var isDirectory: Bool
}

/// Beobachtet Ordner rekursiv über FSEvents und liefert gebündelte Änderungen als `AsyncStream`.
///
///     let watcher = FileWatcher(urls: [root])
///     for await batch in watcher.events { … }
///
/// Die Latenz bündelt schnelle Folgen (z. B. Kopieren vieler PDFs) zu einem Batch.
final class FileWatcher: @unchecked Sendable {
    let events: AsyncStream<[FileChangeEvent]>

    private let urls: [URL]
    private let latency: CFTimeInterval
    private let queue = DispatchQueue(label: "de.unisheets.filewatcher", qos: .utility)
    private static let queueKey = DispatchSpecificKey<Bool>()
    private let continuation: AsyncStream<[FileChangeEvent]>.Continuation
    private let logger = Logger(subsystem: "de.unisheets.app", category: "FileWatcher")
    // Zugriff ausschließlich auf `queue` (daher @unchecked Sendable).
    private var stream: FSEventStreamRef?

    init(urls: [URL], latency: CFTimeInterval = 1.5) {
        self.urls = urls
        self.latency = latency
        let (stream, continuation) = AsyncStream.makeStream(of: [FileChangeEvent].self,
                                                           bufferingPolicy: .bufferingNewest(64))
        self.events = stream
        self.continuation = continuation
        queue.setSpecific(key: Self.queueKey, value: true)
    }

    deinit {
        let stream = self.stream
        let teardown = {
            if let stream {
                FSEventStreamStop(stream)
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
            }
        }
        // deinit kann auf der Watcher-Queue selbst laufen (letzte Referenz im Callback) → kein sync.
        if DispatchQueue.getSpecific(key: Self.queueKey) == true { teardown() } else { queue.sync(execute: teardown) }
        continuation.finish()
    }

    func start() {
        queue.async { [self] in
            guard stream == nil, !urls.isEmpty else { return }
            var context = FSEventStreamContext(
                version: 0,
                info: Unmanaged.passUnretained(self).toOpaque(),
                retain: nil, release: nil, copyDescription: nil)
            let paths = urls.map { $0.path(percentEncoded: false) } as CFArray
            let flags = FSEventStreamCreateFlags(
                kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagNoDefer
                | kFSEventStreamCreateFlagIgnoreSelf)
            guard let created = FSEventStreamCreate(
                kCFAllocatorDefault, FileWatcher.callback, &context, paths,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags)
            else {
                logger.error("FSEventStream konnte nicht erstellt werden.")
                return
            }
            FSEventStreamSetDispatchQueue(created, queue)
            if FSEventStreamStart(created) {
                stream = created
            } else {
                logger.error("FSEventStream konnte nicht gestartet werden.")
                FSEventStreamInvalidate(created)
                FSEventStreamRelease(created)
            }
        }
    }

    func stop() {
        queue.async { [self] in
            guard let stream else { return }
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
    }

    nonisolated(unsafe) private static let callback: FSEventStreamCallback = { _, info, count, rawPaths, rawFlags, _ in
        guard let info else { return }
        let watcher = Unmanaged<FileWatcher>.fromOpaque(info).takeUnretainedValue()
        guard let paths = Unmanaged<CFArray>.fromOpaque(rawPaths).takeUnretainedValue() as? [String] else { return }
        var batch: [FileChangeEvent] = []
        batch.reserveCapacity(count)
        for index in 0..<min(count, paths.count) {
            let flags = Int(rawFlags[index])
            let path = paths[index]
            let name = (path as NSString).lastPathComponent
            if name.hasPrefix(".") || name.hasPrefix("~$") { continue }
            let isDirectory = flags & kFSEventStreamEventFlagItemIsDir != 0
            let kind: FileChangeEvent.Kind
            if flags & kFSEventStreamEventFlagItemRemoved != 0 {
                kind = .removed
            } else if flags & kFSEventStreamEventFlagItemRenamed != 0 {
                kind = .renamed
            } else if flags & kFSEventStreamEventFlagItemCreated != 0 {
                kind = .created
            } else if flags & kFSEventStreamEventFlagItemModified != 0 {
                kind = .modified
            } else {
                kind = .other
            }
            batch.append(FileChangeEvent(url: URL(filePath: path, directoryHint: isDirectory ? .isDirectory : .notDirectory),
                                         kind: kind, isDirectory: isDirectory))
        }
        if !batch.isEmpty { watcher.continuation.yield(batch) }
    }
}
