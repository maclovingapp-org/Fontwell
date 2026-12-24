import AppKit
import Foundation
import Observation

/// A library location remembered across launches.
struct StoredLibraryReference: Codable, Sendable, Hashable {
    var id: UUID
    var path: String
    var bookmark: Data?
    var sortIndex: Int
}

/// Main-actor state for portable libraries: which are open, their sets, status, conflicts and
/// trash; watches them for changes made on other Macs and keeps the catalog index in sync.
@MainActor
@Observable
final class LibraryStore {
    private(set) var libraries: [FontLibrary] = []
    private(set) var contents: [UUID: LibraryContents] = [:] { didSet { revision &+= 1 } }
    private(set) var revision = 0
    private(set) var syncing: Set<UUID> = []

    @ObservationIgnored let service = LibraryService()
    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private var references: [StoredLibraryReference] = []
    @ObservationIgnored private var watchers: [UUID: FileSystemWatcher] = [:]
    @ObservationIgnored private var ownWriteUntil: [UUID: Date] = [:]

    var allSets: [UUID: FontSet] {
        var result: [UUID: FontSet] = [:]
        for library in contents.values { for set in library.sets { result[set.id] = set } }
        return result
    }

    var libraryNames: [UUID: String] {
        Dictionary(uniqueKeysWithValues: libraries.map { ($0.id, $0.name) })
    }

    var writableLibraries: [FontLibrary] { libraries.filter { $0.status != .readOnly && $0.status != .offline && $0.status != .missing } }

    func library(_ id: UUID) -> FontLibrary? { libraries.first { $0.id == id } }
    func set(_ id: UUID) -> FontSet? { allSets[id] }

    func sets(in libraryID: UUID, parent: UUID?) -> [FontSet] {
        (contents[libraryID]?.sets ?? []).filter { $0.parentID == parent }.sorted { ($0.sortIndex, $0.name) < ($1.sortIndex, $1.name) }
    }

    // MARK: Persistence of open libraries

    func loadAndOpenAll() async {
        guard let model else { return }
        references = await model.database.value([StoredLibraryReference].self, forKey: "libraries") ?? []
        for reference in references.sorted(by: { $0.sortIndex < $1.sortIndex }) {
            var url = URL(fileURLWithPath: reference.path)
            if let bookmark = reference.bookmark, let resolved = BookmarkStore.resolve(bookmark) { url = resolved.url }
            await open(url: url, knownID: reference.id, persist: false, reportErrors: false)
        }
    }

    private func persistReferences() {
        let refs = references
        Task { try? await model?.database.setValue(refs, forKey: "libraries") }
    }

    // MARK: Open / create / close

    @discardableResult
    func createLibrary(name: String, at directory: URL? = nil) async -> UUID? {
        guard let model else { return nil }
        let parent = directory ?? model.paths.defaultLibrariesRoot
        let url = parent.appendingPathComponent(name).appendingPathExtension(LibraryFormat.packageExtension)
        do {
            let contents = try await service.create(at: url, name: name)
            register(contents, persist: true)
            model.jobs.showToast(String(localized: "Created library “\(name)”"), symbol: "books.vertical")
            return contents.manifest.id
        } catch {
            model.jobs.presentedResult = BatchResult(title: String(localized: "New Library"), failed: [.init(name: name, reason: error.localizedDescription)])
            return nil
        }
    }

    /// Returns the first writable library, creating "My Fonts" if none exists.
    func ensureDefaultLibrary() async -> UUID? {
        if let first = writableLibraries.first { return first.id }
        return await createLibrary(name: String(localized: "My Fonts"))
    }

    @discardableResult
    func open(url: URL, knownID: UUID? = nil, persist: Bool = true, reportErrors: Bool = true) async -> UUID? {
        guard let model else { return nil }
        do {
            let contents = try await service.open(at: url)
            register(contents, persist: persist)
            return contents.manifest.id
        } catch {
            if let knownID {
                // Keep a placeholder so the user sees the library is offline/missing instead of it vanishing.
                let status: LibraryStatus = FileManager.default.fileExists(atPath: url.path) ? .damaged : (BookmarkStore.status(of: url) == .offline ? .offline : .missing)
                upsertPlaceholder(id: knownID, url: url, status: status)
            }
            if reportErrors {
                model.jobs.presentedResult = BatchResult(title: String(localized: "Open Library"), failed: [.init(name: url.lastPathComponent, reason: error.localizedDescription)])
            }
            return nil
        }
    }

    private func upsertPlaceholder(id: UUID, url: URL, status: LibraryStatus) {
        let name = url.deletingPathExtension().lastPathComponent
        let placeholder = FontLibrary(id: id, name: name, url: url, status: status, isShared: false, syncProvider: nil, fontCount: 0, conflictCount: 0, sets: [])
        libraries.removeAll { $0.id == id }
        libraries.append(placeholder)
    }

    private func register(_ contents: LibraryContents, persist: Bool) {
        let id = contents.manifest.id
        self.contents[id] = contents
        updateSummary(id)
        if !references.contains(where: { $0.id == id }) {
            references.append(StoredLibraryReference(id: id, path: contents.url.path, bookmark: BookmarkStore.makeBookmark(for: contents.url), sortIndex: references.count))
        } else if let index = references.firstIndex(where: { $0.id == id }), references[index].path != contents.url.path {
            references[index].path = contents.url.path
            references[index].bookmark = BookmarkStore.makeBookmark(for: contents.url)
        }
        if persist { persistReferences() } else { persistReferences() }
        startWatching(id: id, url: contents.url)
        Task { await reindex(id) }
    }

    private func updateSummary(_ id: UUID) {
        guard let contents = contents[id] else { return }
        var status = contents.status
        if syncing.contains(id), status == .ready { status = .syncing }
        let summary = FontLibrary(
            id: id,
            name: contents.manifest.name,
            url: contents.url,
            status: status,
            isShared: contents.syncProvider != nil,
            syncProvider: contents.syncProvider,
            fontCount: contents.fonts.count,
            conflictCount: contents.conflicts.count,
            sets: contents.sets,
            lastSynced: Date()
        )
        if let index = libraries.firstIndex(where: { $0.id == id }) {
            libraries[index] = summary
        } else {
            libraries.append(summary)
        }
        let order = Dictionary(uniqueKeysWithValues: references.map { ($0.id, $0.sortIndex) })
        libraries.sort { (order[$0.id] ?? .max, $0.name) < (order[$1.id] ?? .max, $1.name) }
    }

    func close(_ id: UUID) async {
        watchers[id]?.stop()
        watchers[id] = nil
        await service.close(id)
        contents[id] = nil
        libraries.removeAll { $0.id == id }
        references.removeAll { $0.id == id }
        persistReferences()
        await model?.catalog.removeFiles(location: .library(id))
        await model?.activation.refresh()
    }

    func rename(_ id: UUID, to name: String) async {
        do {
            let updated = try await service.rename(id, to: name)
            contents[id] = updated
            updateSummary(id)
        } catch {
            model?.jobs.report(ActionableIssue(severity: .error, title: String(localized: "Couldn't rename the library"), detail: error.localizedDescription))
        }
    }

    func move(_ id: UUID, to directory: URL) async {
        guard let library = contents[id] else { return }
        let destination = directory.appendingPathComponent(library.url.lastPathComponent)
        do {
            watchers[id]?.stop()
            // Fontwell-owned activations point at files inside the package; release them first.
            if let faces = model?.catalog.faces.values.filter({ $0.location == .library(id) }) {
                await model?.activation.deactivate(Array(faces), force: false, presentResult: false)
            }
            try FileManager.default.moveItem(at: library.url, to: destination)
            await service.close(id)
            contents[id] = nil
            references.removeAll { $0.id == id }
            await model?.catalog.removeFiles(location: .library(id))
            await open(url: destination)
        } catch {
            model?.jobs.presentedResult = BatchResult(title: String(localized: "Move Library"), failed: [.init(name: library.manifest.name, reason: error.localizedDescription)])
            startWatching(id: id, url: library.url)
        }
    }

    // MARK: Watching & sync

    private func startWatching(id: UUID, url: URL) {
        watchers[id]?.stop()
        let watcher = FileSystemWatcher(paths: [url.path], latency: 0.5, debounce: 1.0) { [weak self] _ in
            Task { @MainActor in await self?.handleExternalChange(id) }
        }
        watcher.start()
        watchers[id] = watcher
    }

    private func markOwnWrite(_ id: UUID) {
        ownWriteUntil[id] = Date().addingTimeInterval(2.5)
    }

    func handleExternalChange(_ id: UUID) async {
        if let until = ownWriteUntil[id], until > Date() { return }
        syncing.insert(id)
        updateSummary(id)
        defer {
            syncing.remove(id)
            updateSummary(id)
        }
        do {
            let reloaded = try await service.reload(id)
            contents[id] = reloaded
            await reindex(id)
        } catch {
            if let url = contents[id]?.url {
                upsertPlaceholder(id: id, url: url, status: BookmarkStore.status(of: url.deletingLastPathComponent()) == .offline ? .offline : .missing)
            }
        }
    }

    /// Re-indexes the fonts inside a library and applies the library's tags to local metadata.
    func reindex(_ id: UUID) async {
        guard let model, let library = contents[id] else { return }
        let fontsRoot = library.url.appendingPathComponent(LibraryFormat.fontsDirectory)
        let discovered = await Task.detached { FontDiscovery.enumerate(root: fontsRoot, location: .library(id)) }.value
        await model.catalog.index(discovered, scope: .locations([FontLocation.library(id).storageKey]), jobs: model.jobs, title: String(localized: "Indexing “\(library.manifest.name)”"))
        for record in library.fonts {
            for face in record.faces {
                model.organization.applyLibraryTags(record.tags, to: FaceKey(postScriptName: face.postScriptName, fingerprint: record.sha256), keepingLocal: library.isReadOnly)
            }
        }
        updateSummary(id)
        await model.activation.refresh()
    }

    /// Mirrors local tag edits into library records so other Macs see them.
    func syncTags(for key: FaceKey, paths: [String]) {
        for (id, library) in contents where !library.isReadOnly {
            guard library.fonts.contains(where: { $0.sha256 == key.fingerprint && $0.faces.contains { $0.postScriptName == key.postScriptName } }) else { continue }
            markOwnWrite(id)
            Task {
                if let updated = try? await service.setTags(paths, forRecordsContaining: key.postScriptName, fingerprint: key.fingerprint, in: id) {
                    contents[id] = updated
                }
            }
        }
    }

    // MARK: Sets

    @discardableResult
    func createSet(name: String, in libraryID: UUID, parent: UUID? = nil, members: [FaceReference] = []) async -> FontSet? {
        let set = FontSet(libraryID: libraryID, name: name, parentID: parent, sortIndex: sets(in: libraryID, parent: parent).count, members: members)
        return await save(set) ? set : nil
    }

    @discardableResult
    func save(_ set: FontSet) async -> Bool {
        markOwnWrite(set.libraryID)
        do {
            let updated = try await service.saveSet(set)
            contents[set.libraryID] = updated
            updateSummary(set.libraryID)
            return true
        } catch {
            model?.jobs.report(ActionableIssue(severity: .error, title: String(localized: "Couldn't save the set"), detail: error.localizedDescription, whatFontwellDid: String(localized: "The library wasn't changed."), nextAction: String(localized: "Check that the library is writable and fully synced.")))
            return false
        }
    }

    func renameSet(_ id: UUID, to name: String) async {
        guard var set = allSets[id], !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        set.name = name
        await save(set)
    }

    func moveSet(_ id: UUID, toParent parent: UUID?) async {
        guard var set = allSets[id], id != parent else { return }
        var cursor = parent
        while let current = cursor {
            if current == id { return }
            cursor = allSets[current]?.parentID
        }
        set.parentID = parent
        set.sortIndex = sets(in: set.libraryID, parent: parent).count
        await save(set)
    }

    func deleteSet(_ id: UUID) async {
        guard let set = allSets[id] else { return }
        markOwnWrite(set.libraryID)
        do {
            contents[set.libraryID] = try await service.deleteSet(id, in: set.libraryID)
            updateSummary(set.libraryID)
        } catch {
            model?.jobs.report(ActionableIssue(severity: .error, title: String(localized: "Couldn't delete the set"), detail: error.localizedDescription))
        }
    }

    func add(_ faces: [FontFace], toSet id: UUID) async {
        guard var set = allSets[id] else { return }
        var existing = Set(set.members.map(\.key))
        for face in faces where existing.insert(face.metadataKey).inserted {
            set.members.append(FaceReference(face: face))
        }
        if await save(set) {
            model?.jobs.showToast(String(localized: "Added \(faces.count) to “\(set.name)”"), symbol: "rectangle.stack.badge.plus")
        }
    }

    /// Removes faces from a set. The fonts themselves are untouched.
    func remove(_ faces: [FontFace], fromSet id: UUID) async {
        guard var set = allSets[id] else { return }
        let keys = Set(faces.map(\.metadataKey))
        let names = Set(faces.map(\.postScriptName))
        set.members.removeAll { keys.contains($0.key) || ($0.fingerprint == nil && names.contains($0.postScriptName)) }
        await save(set)
    }

    // MARK: Import

    func importPrepared(_ planned: [PlannedImport], options: ImportOptions) async -> LibraryImportResult? {
        guard let model, let libraryID = options.destinationLibrary else { return nil }
        let accepted = planned.filter { $0.disposition.isAccepted }.count
        var task: Task<LibraryImportResult, Error>?
        let jobID = model.jobs.begin(.importing, title: String(localized: "Importing \(accepted) fonts"), total: accepted + 1) { task?.cancel() }
        markOwnWrite(libraryID)
        let service = self.service
        let jobs = model.jobs
        var existingTags: [String: [String]] = [:]
        for item in planned where item.disposition.isAccepted {
            guard let hash = item.candidate.sha256 else { continue }
            let tags = item.candidate.faces.flatMap { model.organization.tagPaths(for: FaceKey(postScriptName: $0.postScriptName, fingerprint: hash)) }
            if !tags.isEmpty { existingTags[hash] = tags }
        }
        task = Task { [existingTags] in
            try await service.importFiles(planned, into: libraryID, options: options, existingTags: existingTags) { completed, total in
                Task { @MainActor in jobs.update(jobID, completed: completed, total: total) }
            }
        }
        defer { model.jobs.end(jobID) }
        do {
            guard let result = try await task?.value else { return nil }
            markOwnWrite(libraryID)
            if let updated = await service.contents(libraryID) { contents[libraryID] = updated }
            updateSummary(libraryID)
            await reindex(libraryID)
            return result
        } catch {
            model.jobs.presentedResult = BatchResult(title: String(localized: "Import"), failed: [.init(name: String(localized: "Import"), reason: error.localizedDescription + " " + String(localized: "Nothing was added to the library."))])
            return nil
        }
    }

    // MARK: Trash & delete

    func moveToTrash(_ faces: [FontFace], in libraryID: UUID) async {
        guard let library = contents[libraryID] else { return }
        let paths = Set(faces.map { $0.fileURL.standardizedFileURL.path })
        let recordIDs = library.fonts.filter { paths.contains(library.url.appendingPathComponent($0.relativePath).standardizedFileURL.path) }.map(\.id)
        guard !recordIDs.isEmpty else { return }
        // Release any activation before the file moves.
        await model?.activation.deactivate(faces, force: true, presentResult: false)
        markOwnWrite(libraryID)
        do {
            contents[libraryID] = try await service.moveToTrash(recordIDs: recordIDs, in: libraryID)
            updateSummary(libraryID)
            await reindex(libraryID)
            model?.jobs.showToast(String(localized: "Moved \(recordIDs.count) font files to the library trash"), symbol: "trash")
        } catch {
            model?.jobs.presentedResult = BatchResult(title: String(localized: "Delete from Library"), failed: [.init(name: library.manifest.name, reason: error.localizedDescription)])
        }
    }

    func restore(_ item: LibraryTrashItem, in libraryID: UUID) async {
        markOwnWrite(libraryID)
        do {
            contents[libraryID] = try await service.restoreFromTrash(item, in: libraryID)
            updateSummary(libraryID)
            await reindex(libraryID)
        } catch {
            model?.jobs.report(ActionableIssue(severity: .error, title: String(localized: "Couldn't restore “\(item.record.originalFileName)”"), detail: error.localizedDescription))
        }
    }

    func emptyTrash(_ libraryID: UUID) async {
        markOwnWrite(libraryID)
        do {
            contents[libraryID] = try await service.emptyTrash(in: libraryID)
            updateSummary(libraryID)
        } catch {
            model?.jobs.report(ActionableIssue(severity: .error, title: String(localized: "Couldn't empty the library trash"), detail: error.localizedDescription))
        }
    }

    // MARK: Conflicts

    func resolve(_ conflict: LibraryConflict, choice: ConflictChoice, in libraryID: UUID) async {
        markOwnWrite(libraryID)
        do {
            contents[libraryID] = try await service.resolve(conflict, choice: choice, in: libraryID)
            updateSummary(libraryID)
            await reindex(libraryID)
        } catch {
            model?.jobs.report(ActionableIssue(severity: .error, title: String(localized: "Couldn't resolve the conflict"), detail: error.localizedDescription, whatFontwellDid: String(localized: "Both versions were kept."), nextAction: String(localized: "Wait for syncing to finish, then try again.")))
        }
    }

    func reveal(_ id: UUID) {
        guard let url = contents[id]?.url ?? library(id)?.url else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
