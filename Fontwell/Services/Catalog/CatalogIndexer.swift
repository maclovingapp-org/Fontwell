import Foundation

/// Which previously indexed files a scan is authoritative for. Files in scope that were not
/// rediscovered are removed from the index.
enum IndexScope: Sendable {
    case locations(Set<String>)
    case pathPrefix(String)
    case paths(Set<String>)
    case none

    func contains(path: String, location: FontLocation) -> Bool {
        switch self {
        case .locations(let keys): keys.contains(location.storageKey)
        case .pathPrefix(let prefix): path.hasPrefix(prefix)
        case .paths(let paths): paths.contains(path)
        case .none: false
        }
    }
}

/// A batch of index changes delivered to the catalog store.
struct IndexDelta: Sendable {
    var files: [FontFile] = []
    var faces: [UUID: [FontFace]] = [:]
    var removedFileIDs: [UUID] = []
    var issues: [(path: String, issue: FontFileIssue)] = []
    var unchanged = 0

    var isEmpty: Bool { files.isEmpty && removedFileIDs.isEmpty }

    mutating func merge(_ other: IndexDelta) {
        files += other.files
        faces.merge(other.faces) { $1 }
        removedFileIDs += other.removedFileIDs
        issues += other.issues
        unchanged += other.unchanged
    }
}

/// Incrementally indexes font files: unchanged files (same size and modification date) are
/// skipped, new/changed files are parsed and hashed with bounded concurrency, and results are
/// streamed to the caller in batches so the UI fills in progressively.
actor CatalogIndexer {
    /// Bump when metadata extraction changes; the disposable index is then rebuilt at launch.
    static let extractionVersion = 5

    let database: CatalogDatabase
    let concurrency: Int

    init(database: CatalogDatabase, concurrency: Int = max(2, min(8, ProcessInfo.processInfo.activeProcessorCount))) {
        self.database = database
        self.concurrency = concurrency
    }

    private struct Parsed: Sendable {
        var discovered: DiscoveredFile
        var inspection: FileInspection
        var sha256: String?
    }

    /// Parses and hashes one file. Pure and nonisolated so it runs in parallel.
    private nonisolated static func parse(_ file: DiscoveredFile) -> Parsed {
        let inspection = FontInspector.inspect(url: file.url)
        let hash = inspection.issue == nil || inspection.issue == .unsupportedFormat ? (try? FileHasher.sha256(of: file.url)) : nil
        return Parsed(discovered: file, inspection: inspection, sha256: hash)
    }

    @discardableResult
    func index(
        _ discovered: [DiscoveredFile],
        scope: IndexScope,
        force: Bool = false,
        progress: (@Sendable (Int, Int) -> Void)? = nil,
        onBatch: (@Sendable (IndexDelta) async -> Void)? = nil
    ) async throws -> IndexDelta {
        let signpost = Log.signposter.beginInterval("index", "\(discovered.count) files")
        defer { Log.signposter.endInterval("index", signpost) }

        let stored = try await database.storedFileStates()
        var total = IndexDelta()
        var work: [DiscoveredFile] = []
        let discoveredPaths = Set(discovered.map(\.url.path))

        for file in discovered {
            if !force, let existing = stored[file.url.path],
               existing.size == file.size,
               abs(existing.mtime - file.modified.timeIntervalSince1970) < 0.001,
               existing.location == file.location {
                total.unchanged += 1
                continue
            }
            work.append(file)
        }

        // Removals within scope.
        var removed: [UUID] = []
        for (path, state) in stored where scope.contains(path: path, location: state.location) && !discoveredPaths.contains(path) {
            removed.append(state.id)
        }
        if !removed.isEmpty {
            try await database.deleteFiles(removed)
            var delta = IndexDelta()
            delta.removedFileIDs = removed
            total.merge(delta)
            await onBatch?(delta)
        }

        let totalWork = work.count
        progress?(0, totalWork)
        guard totalWork > 0 else { return total }

        var batch = IndexDelta()
        var lastFlush = Date()
        var completed = 0

        try await withThrowingTaskGroup(of: Parsed.self) { group in
            var iterator = work.makeIterator()
            var running = 0
            while running < concurrency, let next = iterator.next() {
                group.addTask { try Task.checkCancellation(); return Self.parse(next) }
                running += 1
            }
            while let parsed = try await group.next() {
                try Task.checkCancellation()
                let delta = try await store(parsed, previous: stored[parsed.discovered.url.path])
                batch.merge(delta)
                completed += 1
                progress?(completed, totalWork)
                if let next = iterator.next() {
                    group.addTask { try Task.checkCancellation(); return Self.parse(next) }
                }
                if batch.files.count >= 150 || Date().timeIntervalSince(lastFlush) > 0.4 {
                    total.merge(batch)
                    await onBatch?(batch)
                    batch = IndexDelta()
                    lastFlush = Date()
                }
            }
        }
        if !batch.isEmpty || !batch.issues.isEmpty {
            total.merge(batch)
            await onBatch?(batch)
        }
        return total
    }

    /// Converts a parsed file into catalog records, preserving face IDs for files that changed
    /// in place, and writes them to the database.
    private func store(_ parsed: Parsed, previous: CatalogDatabase.StoredFileState?) async throws -> IndexDelta {
        let file = parsed.discovered
        let fileID = previous?.id ?? UUID()
        let existingFaceIDs = previous != nil ? try await database.faceIDs(forFile: fileID) : [:]
        let dateAdded = previous?.dateAdded ?? Date()
        let fontFile = FontFile(
            id: fileID,
            url: file.url,
            location: file.location,
            format: parsed.inspection.format,
            size: file.size,
            modified: file.modified,
            sha256: parsed.sha256,
            faceCount: parsed.inspection.faces.count,
            issue: parsed.inspection.issue
        )
        var faces: [FontFace] = []
        var details: [UUID: FontFaceDetails] = [:]
        for inspected in parsed.inspection.faces {
            let id = existingFaceIDs["\(inspected.postScriptName)#\(inspected.faceIndex)"] ?? UUID()
            let face = FontFace(
                id: id,
                fileID: fileID,
                faceIndex: inspected.faceIndex,
                fileURL: file.url,
                location: file.location,
                format: parsed.inspection.format,
                postScriptName: inspected.postScriptName,
                familyName: inspected.familyName,
                styleName: inspected.styleName,
                fullName: inspected.fullName,
                version: inspected.version,
                designer: inspected.designer,
                manufacturer: inspected.manufacturer,
                licenseSummary: inspected.licenseSummary,
                hasLicenseText: inspected.details.licenseText != nil || inspected.details.licenseURL != nil,
                category: inspected.category,
                weightClass: inspected.weightClass,
                widthClass: inspected.widthClass,
                slant: inspected.slant,
                isItalic: inspected.isItalic,
                isMonospaced: inspected.isMonospaced,
                isVariable: inspected.isVariable,
                isColor: inspected.isColor,
                axes: inspected.axes,
                glyphCount: inspected.glyphCount,
                xHeightRatio: inspected.xHeightRatio,
                scripts: inspected.scripts,
                languages: inspected.languages,
                featureTags: inspected.featureTags,
                isIconFont: inspected.isIconFont,
                fingerprint: parsed.sha256,
                fileSize: file.size,
                dateAdded: dateAdded,
                dateModified: file.modified
            )
            faces.append(face)
            details[id] = inspected.details
            // A changed file at the same path keeps tags/favorites/usage for the same PostScript name.
            if let oldHash = previous?.sha256, let newHash = parsed.sha256, oldHash != newHash {
                try await database.migrateMetadata(from: FaceKey(postScriptName: inspected.postScriptName, fingerprint: oldHash), to: face.metadataKey)
            }
        }
        try await database.upsert(file: fontFile, dateAdded: dateAdded, faces: faces, details: details)
        if previous != nil { FontRenderCache.shared.invalidate(file.url) }
        var delta = IndexDelta()
        delta.files = [fontFile]
        delta.faces[fileID] = faces
        if let issue = parsed.inspection.issue { delta.issues.append((file.url.path, issue)) }
        return delta
    }
}
