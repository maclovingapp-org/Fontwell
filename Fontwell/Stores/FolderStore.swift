import AppKit
import Foundation
import Observation

/// A node in a referenced folder's subfolder tree (only folders that contain fonts).
struct FolderNode: Identifiable, Hashable, Sendable {
    var id: String { path }
    var name: String
    /// Path relative to the referenced folder root.
    var path: String
    var fontCount: Int
    var children: [FolderNode]
}

/// Referenced folders: indexed in place, never copied, never modified. Access is restored from
/// security-scoped bookmarks at launch; changes are picked up incrementally from FSEvents.
@MainActor
@Observable
final class FolderStore {
    private(set) var folders: [ReferencedFolder] = [] { didSet { revision &+= 1 } }
    private(set) var revision = 0
    private(set) var trees: [UUID: [FolderNode]] = [:]

    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private var watchers: [UUID: FileSystemWatcher] = [:]
    @ObservationIgnored private var accessedURLs: [UUID: URL] = [:]
    @ObservationIgnored private var treeTask: Task<Void, Never>?

    func folder(_ id: UUID) -> ReferencedFolder? { folders.first { $0.id == id } }

    func load() async {
        guard let model else { return }
        folders = (await model.database.value([ReferencedFolder].self, forKey: "folders") ?? []).sorted { $0.sortIndex < $1.sortIndex }
        for index in folders.indices {
            restoreAccess(index)
        }
        persist()
        rebuildTrees()
    }

    private func restoreAccess(_ index: Int) {
        var folder = folders[index]
        if let bookmark = folder.bookmark, let resolution = BookmarkStore.resolve(bookmark) {
            if resolution.didStartAccess { accessedURLs[folder.id] = resolution.url }
            let resolvedPath = resolution.url.canonicalFileURL.path
            if resolvedPath != folder.path { folder.path = resolvedPath }
            if resolution.isStale { folder.bookmark = BookmarkStore.makeBookmark(for: resolution.url) }
        }
        folder.status = BookmarkStore.status(of: folder.url)
        folders[index] = folder
    }

    private func persist() {
        let snapshot = folders
        Task { try? await model?.database.setValue(snapshot, forKey: "folders") }
    }

    func startAll() async {
        for folder in folders {
            startWatching(folder)
            await rescan(folder.id)
        }
    }

    // MARK: Add / remove

    @discardableResult
    func addFolder(_ url: URL) async -> UUID? {
        let standardized = url.canonicalFileURL
        if let existing = folders.first(where: { $0.path == standardized.path }) { return existing.id }
        var folder = ReferencedFolder(id: UUID(), name: standardized.lastPathComponent, path: standardized.path, bookmark: BookmarkStore.makeBookmark(for: standardized), sortIndex: folders.count, status: .scanning, lastScan: nil)
        folder.status = BookmarkStore.status(of: standardized)
        folders.append(folder)
        persist()
        startWatching(folder)
        await rescan(folder.id)
        return folder.id
    }

    /// Stops referencing a folder. Its files are left exactly where they are.
    func removeFolder(_ id: UUID) async {
        watchers[id]?.stop()
        watchers[id] = nil
        if let faces = model?.catalog.faces.values.filter({ $0.location == .folder(id) }), !faces.isEmpty {
            await model?.activation.deactivate(Array(faces), force: false, presentResult: false)
        }
        accessedURLs[id]?.stopAccessingSecurityScopedResource()
        accessedURLs[id] = nil
        folders.removeAll { $0.id == id }
        trees[id] = nil
        persist()
        await model?.catalog.removeFiles(location: .folder(id))
    }

    func rename(_ id: UUID, to name: String) {
        guard let index = folders.firstIndex(where: { $0.id == id }), !name.isEmpty else { return }
        folders[index].name = name
        persist()
    }

    func move(from source: IndexSet, to destination: Int) {
        folders.move(fromOffsets: source, toOffset: destination)
        for index in folders.indices { folders[index].sortIndex = index }
        persist()
    }

    /// Re-requests access to a folder whose permission was lost (user picks it again).
    func reauthorize(_ id: UUID, url: URL) async {
        guard let index = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[index].bookmark = BookmarkStore.makeBookmark(for: url)
        folders[index].path = url.canonicalFileURL.path
        restoreAccess(index)
        persist()
        startWatching(folders[index])
        await rescan(id)
    }

    // MARK: Scanning

    func rescan(_ id: UUID, force: Bool = false) async {
        guard let model, let index = folders.firstIndex(where: { $0.id == id }) else { return }
        let folder = folders[index]
        let status = BookmarkStore.status(of: folder.url)
        folders[index].status = status == .ready ? .scanning : status
        guard status == .ready else {
            // Offline or permission lost: keep the index (so the user sees what's missing) but mark it.
            persist()
            await model.activation.refresh()
            return
        }
        let root = folder.url
        let discovered = await Task.detached { FontDiscovery.enumerate(root: root, location: .folder(id)) }.value
        await model.catalog.index(discovered, scope: .locations([FontLocation.folder(id).storageKey]), force: force, jobs: model.jobs, title: String(localized: "Scanning “\(folder.name)”"))
        if let refreshed = folders.firstIndex(where: { $0.id == id }) {
            folders[refreshed].status = .ready
            folders[refreshed].lastScan = Date()
        }
        persist()
        rebuildTrees()
        await model.activation.refresh()
    }

    /// Incremental update for a batch of file-system changes.
    private func handle(_ changes: [FileSystemWatcher.Change], folderID: UUID) async {
        guard let model, let folder = folder(folderID) else { return }
        if changes.contains(where: \.mustRescanSubtree) || changes.count > 200 {
            await rescan(folderID)
            return
        }
        var directories = Set<String>()
        var files: [DiscoveredFile] = []
        var removedPaths = Set<String>()
        for change in changes {
            let url = URL(fileURLWithPath: change.path).canonicalFileURL
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            if exists && isDirectory.boolValue {
                directories.insert(change.path)
            } else if FontDiscovery.isFontFile(url) {
                if exists, let file = FontDiscovery.discovered(url, location: .folder(folderID)) {
                    files.append(file)
                } else {
                    removedPaths.insert(url.path)
                }
            } else if !exists {
                // A removed or renamed directory: rescan below its parent.
                directories.insert(url.deletingLastPathComponent().path)
                removedPaths.insert(url.path)
            }
        }
        if BookmarkStore.status(of: folder.url) != .ready {
            await rescan(folderID)
            return
        }
        if !files.isEmpty || !removedPaths.isEmpty {
            let scopePaths = removedPaths.union(files.map(\.url.path))
            await model.catalog.index(files, scope: .paths(scopePaths), jobs: nil, title: folder.name)
        }
        for directory in directories where directory.hasPrefix(folder.path) {
            let root = URL(fileURLWithPath: directory)
            let discovered = await Task.detached { FontDiscovery.enumerate(root: root, location: .folder(folderID)) }.value
            await model.catalog.index(discovered, scope: .pathPrefix(directory.hasSuffix("/") ? directory : directory + "/"), jobs: nil, title: folder.name)
        }
        rebuildTrees()
        await model.activation.refresh()
    }

    private func startWatching(_ folder: ReferencedFolder) {
        watchers[folder.id]?.stop()
        let id = folder.id
        let watcher = FileSystemWatcher(paths: [folder.path]) { [weak self] changes in
            Task { @MainActor in await self?.handle(changes, folderID: id) }
        }
        watcher.start()
        watchers[folder.id] = watcher
    }

    // MARK: Subfolder trees

    func rebuildTrees() {
        treeTask?.cancel()
        guard let model else { return }
        let folders = self.folders
        let faces = model.catalog.faces.values.filter { if case .folder = $0.location { true } else { false } }
        let entries = faces.map { ($0.location, $0.fileURL.deletingLastPathComponent().path) }
        treeTask = Task { [weak self] in
            let trees = await Task.detached { Self.buildTrees(folders: folders, entries: entries) }.value
            guard !Task.isCancelled else { return }
            self?.trees = trees
        }
    }

    nonisolated static func buildTrees(folders: [ReferencedFolder], entries: [(FontLocation, String)]) -> [UUID: [FolderNode]] {
        var result: [UUID: [FolderNode]] = [:]
        for folder in folders {
            let root = folder.path.hasSuffix("/") ? folder.path : folder.path + "/"
            var counts: [String: Int] = [:]
            for (location, directory) in entries where location == .folder(folder.id) {
                let full = directory + "/"
                guard full.hasPrefix(root) else { continue }
                let relative = String(full.dropFirst(root.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                guard !relative.isEmpty else { continue }
                // Count the font in every ancestor directory too.
                var components: [Substring] = []
                for component in relative.split(separator: "/") {
                    components.append(component)
                    counts[components.joined(separator: "/"), default: 0] += 1
                }
            }
            func children(of prefix: String) -> [FolderNode] {
                let depth = prefix.isEmpty ? 1 : prefix.split(separator: "/").count + 1
                return counts.keys
                    .filter { $0.split(separator: "/").count == depth && (prefix.isEmpty || $0.hasPrefix(prefix + "/")) }
                    .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                    .map { path in FolderNode(name: String(path.split(separator: "/").last ?? ""), path: path, fontCount: counts[path] ?? 0, children: children(of: path)) }
            }
            result[folder.id] = children(of: "")
        }
        return result
    }

    func reveal(_ id: UUID) {
        guard let folder = folder(id) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([folder.url])
    }
}
