import CoreServices
import Foundation

/// Watches directory trees with FSEvents and delivers coalesced, de-duplicated change batches.
/// FSEvents sees changes made by any process (Finder, sync clients, scripts), which
/// `NSFilePresenter` alone does not. Event storms are debounced before the handler runs.
final class FileSystemWatcher: @unchecked Sendable {
    struct Change: Sendable, Hashable {
        var path: String
        var mustRescanSubtree: Bool
    }

    /// What the stream holds instead of the watcher itself: an event already on its way when the
    /// watcher is released then finds nothing, rather than freed memory.
    private final class Link {
        weak var watcher: FileSystemWatcher?
        init(_ watcher: FileSystemWatcher) { self.watcher = watcher }
    }

    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "app.fontwell.fswatcher")
    private let paths: [String]
    private let latency: TimeInterval
    private let debounce: TimeInterval
    private let handler: @Sendable ([Change]) -> Void
    private var pending: [String: Change] = [:]
    private var flushWorkItem: DispatchWorkItem?

    init(paths: [String], latency: TimeInterval = 0.3, debounce: TimeInterval = 0.8, handler: @escaping @Sendable ([Change]) -> Void) {
        self.paths = paths
        self.latency = latency
        self.debounce = debounce
        self.handler = handler
    }

    deinit { stop() }

    func start() {
        guard stream == nil, !paths.isEmpty else { return }
        let link = Link(self)
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(link).toOpaque(), retain: { info in
            info.map { UnsafeRawPointer(Unmanaged<AnyObject>.fromOpaque($0).retain().toOpaque()) }
        }, release: { info in
            if let info { Unmanaged<AnyObject>.fromOpaque(info).release() }
        }, copyDescription: nil)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagNoDefer)
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, eventFlags, _ in
            guard let info, let watcher = Unmanaged<Link>.fromOpaque(info).takeUnretainedValue().watcher else { return }
            guard let array = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] else { return }
            var changes: [Change] = []
            for index in 0..<count {
                let flag = eventFlags[index]
                let rescan = flag & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0 || flag & UInt32(kFSEventStreamEventFlagRootChanged) != 0 || flag & UInt32(kFSEventStreamEventFlagUnmount) != 0 || flag & UInt32(kFSEventStreamEventFlagMount) != 0
                changes.append(Change(path: array[index], mustRescanSubtree: rescan))
            }
            watcher.enqueue(changes)
        }
        guard let created = withExtendedLifetime(link, {
            FSEventStreamCreate(kCFAllocatorDefault, callback, &context, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags)
        }) else { return }
        stream = created
        FSEventStreamSetDispatchQueue(created, queue)
        FSEventStreamStart(created)
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private func enqueue(_ changes: [Change]) {
        // Runs on `queue`.
        for change in changes {
            if var existing = pending[change.path] {
                existing.mustRescanSubtree = existing.mustRescanSubtree || change.mustRescanSubtree
                pending[change.path] = existing
            } else {
                pending[change.path] = change
            }
        }
        flushWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.flush() }
        flushWorkItem = item
        queue.asyncAfter(deadline: .now() + debounce, execute: item)
    }

    private func flush() {
        let batch = Array(pending.values)
        pending.removeAll()
        guard !batch.isEmpty else { return }
        handler(batch)
    }
}

/// Security-scoped bookmark helpers. Fontwell is not sandboxed, but it still uses
/// security-scoped bookmarks for user-selected folders so access survives relaunches and
/// behaves correctly on removable and network volumes.
enum BookmarkStore {
    static func makeBookmark(for url: URL) -> Data? {
        if let data = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: [.volumeNameKey], relativeTo: nil) {
            return data
        }
        return try? url.bookmarkData(options: [], includingResourceValuesForKeys: [.volumeNameKey], relativeTo: nil)
    }

    struct Resolution {
        var url: URL
        var isStale: Bool
        var didStartAccess: Bool
    }

    static func resolve(_ data: Data) -> Resolution? {
        var stale = false
        if let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale) {
            let started = url.startAccessingSecurityScopedResource()
            return Resolution(url: url, isStale: stale, didStartAccess: started)
        }
        if let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale) {
            return Resolution(url: url, isStale: stale, didStartAccess: false)
        }
        return nil
    }

    /// Determines the status of a folder: missing, offline volume, permission lost, or ready.
    static func status(of url: URL) -> FolderStatus {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        if fm.fileExists(atPath: url.path, isDirectory: &isDirectory) {
            guard isDirectory.boolValue else { return .missing }
            return fm.isReadableFile(atPath: url.path) && (try? fm.contentsOfDirectory(atPath: url.path)) != nil ? .ready : .permissionDenied
        }
        let components = url.pathComponents
        if components.count > 2, components[1] == "Volumes" {
            let volume = "/Volumes/" + components[2]
            if !fm.fileExists(atPath: volume) { return .offline }
        }
        return .missing
    }
}
