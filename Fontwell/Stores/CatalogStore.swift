import Foundation
import Observation

/// Main-actor owner of the indexed catalog. Holds the authoritative face/file dictionaries,
/// applies index deltas, and publishes immutable `CatalogSnapshot`s (rebuilt off the main actor)
/// for querying.
@MainActor
@Observable
final class CatalogStore {
    private(set) var faces: [UUID: FontFace] = [:]
    private(set) var files: [UUID: FontFile] = [:]
    private(set) var snapshot: CatalogSnapshot = .empty
    private(set) var hasLoadedCache = false
    private(set) var isIndexing = false

    @ObservationIgnored let database: CatalogDatabase
    @ObservationIgnored let indexer: CatalogIndexer
    @ObservationIgnored private var version = 0
    @ObservationIgnored private var rebuildTask: Task<Void, Never>?
    @ObservationIgnored private var facesByFile: [UUID: [UUID]] = [:]
    @ObservationIgnored private var activeIndexJobs = 0

    init(database: CatalogDatabase) {
        self.database = database
        self.indexer = CatalogIndexer(database: database)
    }

    var faceCount: Int { faces.count }
    var issueFiles: [FontFile] { files.values.filter { $0.issue != nil } }

    func face(_ id: UUID) -> FontFace? { faces[id] }
    func file(_ id: UUID) -> FontFile? { files[id] }

    /// Loads the cached index so the window shows fonts immediately at launch.
    func loadCache() async {
        do {
            let (files, faces) = try await database.loadCatalog()
            self.files = Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0) })
            self.faces = Dictionary(uniqueKeysWithValues: faces.map { ($0.id, $0) })
            facesByFile = Dictionary(grouping: faces.map(\.id)) { self.faces[$0]!.fileID }
            Log.catalog.info("Loaded cached catalog: \(faces.count) faces in \(files.count) files")
        } catch {
            Log.catalog.error("Could not load cached catalog: \(error.localizedDescription, privacy: .public)")
        }
        hasLoadedCache = true
        rebuildSnapshot(immediately: true)
    }

    func apply(_ delta: IndexDelta) {
        guard !delta.isEmpty else { return }
        for id in delta.removedFileIDs {
            files[id] = nil
            for faceID in facesByFile[id] ?? [] { faces[faceID] = nil }
            facesByFile[id] = nil
        }
        for file in delta.files {
            for faceID in facesByFile[file.id] ?? [] { faces[faceID] = nil }
            files[file.id] = file
            let newFaces = delta.faces[file.id] ?? []
            for face in newFaces { faces[face.id] = face }
            facesByFile[file.id] = newFaces.map(\.id)
        }
        rebuildSnapshot()
    }

    /// Rebuilds the query snapshot in the background, coalescing bursts of changes.
    func rebuildSnapshot(immediately: Bool = false) {
        rebuildTask?.cancel()
        version += 1
        let version = self.version
        let faces = Array(self.faces.values)
        let issues = Array(files.values.filter { $0.issue != nil })
        rebuildTask = Task { [weak self] in
            if !immediately { try? await Task.sleep(for: .milliseconds(180)) }
            guard !Task.isCancelled else { return }
            let snapshot = await Task.detached(priority: .userInitiated) {
                CatalogSnapshot(version: version, faces: faces, issueFiles: issues)
            }.value
            guard !Task.isCancelled else { return }
            self?.snapshot = snapshot
        }
    }

    /// Indexes a set of discovered files; results stream into the catalog.
    @discardableResult
    func index(_ discovered: [DiscoveredFile], scope: IndexScope, force: Bool = false, jobs: JobCenter?, title: String) async -> IndexDelta? {
        activeIndexJobs += 1
        isIndexing = true
        defer {
            activeIndexJobs -= 1
            isIndexing = activeIndexJobs > 0
        }
        let jobID = jobs?.begin(.indexing, title: title, total: discovered.count)
        defer { if let jobID { jobs?.end(jobID) } }
        do {
            let delta = try await indexer.index(discovered, scope: scope, force: force, progress: { completed, total in
                Task { @MainActor in if let jobID { jobs?.update(jobID, completed: completed, total: total) } }
            }, onBatch: { batch in
                await MainActor.run { self.apply(batch) }
            })
            return delta
        } catch is CancellationError {
            return nil
        } catch {
            jobs?.report(ActionableIssue(severity: .error, title: String(localized: "Indexing stopped"), detail: error.localizedDescription, whatFontwellDid: String(localized: "Fonts indexed so far are kept."), nextAction: String(localized: "Choose Rebuild Index in Settings › Advanced to try again.")))
            return nil
        }
    }

    func removeFiles(location: FontLocation) async {
        let ids = files.values.filter { $0.location == location }.map(\.id)
        try? await database.deleteFiles(location: location)
        var delta = IndexDelta()
        delta.removedFileIDs = ids
        apply(delta)
    }

    func details(for faceID: UUID) async -> FontFaceDetails? {
        try? await database.details(for: faceID)
    }

    func wipe() async {
        try? await database.wipeIndex()
        files = [:]
        faces = [:]
        facesByFile = [:]
        rebuildSnapshot(immediately: true)
    }

    // MARK: Convenience lookups

    func faces(in family: FontFamily) -> [FontFace] { family.faceIDs.compactMap { faces[$0] } }

    func faces(withIDs ids: some Sequence<UUID>) -> [FontFace] { ids.compactMap { faces[$0] } }

    func faces(forFile fileID: UUID) -> [FontFace] { (facesByFile[fileID] ?? []).compactMap { faces[$0] } }

    private struct FamilyInLocation: Hashable {
        var family: String
        var location: FontLocation
    }

    /// All faces that share a family and location with one of `selected` (used by "Activate entire
    /// family"). One pass over the catalog, however many faces are selected.
    func familyMembers(of selected: [FontFace]) -> [FontFace] {
        let wanted = Set(selected.map { FamilyInLocation(family: $0.familyKey, location: $0.location) })
        return faces.values.filter { wanted.contains(FamilyInLocation(family: $0.familyKey, location: $0.location)) }
    }
}
