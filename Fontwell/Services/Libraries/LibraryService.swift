import Foundation

enum LibraryError: LocalizedError {
    case notALibrary
    case unsupportedSchema(Int)
    case readOnly
    case alreadyExists
    case cancelled
    case integrityCheckFailed(String)
    case unknownLibrary
    case outsideLibrary(String)

    var errorDescription: String? {
        switch self {
        case .notALibrary: String(localized: "This folder is not a Fontwell library.")
        case .unsupportedSchema(let version): String(localized: "This library was created by a newer version of Fontwell (format \(version)). It is open read-only.")
        case .readOnly: String(localized: "This library is read-only. Check its sharing permissions or sync status.")
        case .alreadyExists: String(localized: "A library already exists at this location.")
        case .cancelled: String(localized: "The import was cancelled. Nothing was added to the library.")
        case .integrityCheckFailed(let name): String(localized: "“\(name)” changed while it was being copied. It was not added.")
        case .unknownLibrary: String(localized: "The library is no longer open.")
        case .outsideLibrary(let name): String(localized: "The record for “\(name)” points outside the library. Fontwell didn't touch the file.")
        }
    }
}

/// The outcome of an import transaction.
struct LibraryImportResult: Sendable {
    var added: [LibraryFontRecord] = []
    var replaced: [LibraryFontRecord] = []
    var createdSets: [FontSet] = []
    var planned: [PlannedImport] = []
    var cancelled = false
}

/// Reads and writes portable library packages. All writes are coordinated with
/// `NSFileCoordinator` (so sync providers see consistent changes) and atomic.
actor LibraryService {
    private var libraries: [UUID: LibraryContents] = [:]
    private let fileManager = FileManager.default

    // MARK: Coordination helpers

    private func coordinateWrite(_ url: URL, _ body: (URL) throws -> Void) throws {
        var coordinationError: NSError?
        var bodyError: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { target in
            do { try body(target) } catch { bodyError = error }
        }
        if let error = coordinationError ?? bodyError { throw error }
    }

    private func coordinateRead(_ url: URL, _ body: (URL) throws -> Void) throws {
        var coordinationError: NSError?
        var bodyError: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [.withoutChanges], error: &coordinationError) { target in
            do { try body(target) } catch { bodyError = error }
        }
        if let error = coordinationError ?? bodyError { throw error }
    }

    private func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
        let data = try AtomicFile.encoder.encode(value)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try coordinateWrite(url) { target in try data.write(to: target, options: .atomic) }
    }

    // MARK: Create / open

    func create(at url: URL, name: String) throws -> LibraryContents {
        var packageURL = url
        if packageURL.pathExtension != LibraryFormat.packageExtension {
            packageURL = packageURL.appendingPathExtension(LibraryFormat.packageExtension)
        }
        guard !fileManager.fileExists(atPath: packageURL.path) else { throw LibraryError.alreadyExists }
        for directory in [LibraryFormat.fontsDirectory, LibraryFormat.fontRecordsDirectory, LibraryFormat.setRecordsDirectory, LibraryFormat.trashDirectory] {
            try fileManager.createDirectory(at: packageURL.appendingPathComponent(directory, isDirectory: true), withIntermediateDirectories: true)
        }
        let manifest = LibraryManifest(id: UUID(), name: name, createdAt: Date(), createdBy: LibraryFormat.deviceName, modifiedAt: Date())
        try writeJSON(manifest, to: packageURL.appendingPathComponent(LibraryFormat.manifestName))
        let readme = """
        This is a Fontwell library. It is safe to store it in Dropbox, Google Drive, Box, iCloud Drive,
        a network share or an external drive and to open it from several Macs.

        Fonts/     the font files
        Records/   one small JSON file per font and per set
        Trash/     fonts removed from the library (restore them from Fontwell)

        Please don't rename or move files inside this package by hand.
        """
        try? readme.write(to: packageURL.appendingPathComponent("README.txt"), atomically: true, encoding: .utf8)
        Log.library.info("Created library")
        return try open(at: packageURL)
    }

    func open(at url: URL) throws -> LibraryContents {
        let contents = try load(url)
        libraries[contents.manifest.id] = contents
        return contents
    }

    func close(_ id: UUID) {
        libraries[id] = nil
    }

    func contents(_ id: UUID) -> LibraryContents? { libraries[id] }

    func reload(_ id: UUID) throws -> LibraryContents {
        guard let existing = libraries[id] else { throw LibraryError.unknownLibrary }
        let contents = try load(existing.url)
        libraries[id] = contents
        return contents
    }

    private func load(_ url: URL) throws -> LibraryContents {
        let manifestURL = url.appendingPathComponent(LibraryFormat.manifestName)
        var manifest: LibraryManifest?
        try coordinateRead(manifestURL) { target in
            let data = try Data(contentsOf: target)
            manifest = try AtomicFile.decoder.decode(LibraryManifest.self, from: data)
        }
        guard let manifest, manifest.format == LibraryFormat.formatIdentifier else { throw LibraryError.notALibrary }
        let schemaTooNew = manifest.schemaVersion > LibraryFormat.schemaVersion
        let writable = fileManager.isWritableFile(atPath: url.path) && fileManager.isWritableFile(atPath: url.appendingPathComponent(LibraryFormat.fontRecordsDirectory).path)

        var conflicts: [LibraryConflict] = []
        let allFonts: [LibraryFontRecord] = loadRecords(in: url.appendingPathComponent(LibraryFormat.fontRecordsDirectory), kind: .font, conflicts: &conflicts)
        let sets: [FontSet] = loadRecords(in: url.appendingPathComponent(LibraryFormat.setRecordsDirectory), kind: .set, conflicts: &conflicts)

        let fonts = allFonts.filter { LibraryFormat.isSafeRelativePath($0.relativePath) }
        if fonts.count != allFonts.count { Log.library.error("Ignored \(allFonts.count - fonts.count) records that point outside the library") }

        var missing: [UUID] = []
        var referenced = Set<String>()
        for record in fonts {
            referenced.insert(record.relativePath)
            if !fileManager.fileExists(atPath: url.appendingPathComponent(record.relativePath).path) { missing.append(record.id) }
        }
        var orphans: [String] = []
        let fontsRoot = url.appendingPathComponent(LibraryFormat.fontsDirectory)
        if let enumerator = fileManager.enumerator(at: fontsRoot, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for case let fileURL as URL in enumerator where FontDiscovery.isFontFile(fileURL) {
                let relative = relativePath(of: fileURL, in: url)
                if !referenced.contains(relative) { orphans.append(relative) }
            }
        }
        return LibraryContents(
            manifest: manifest,
            url: url,
            fonts: fonts,
            sets: sets.map { var set = $0; set.libraryID = manifest.id; return set },
            conflicts: conflicts,
            trash: loadTrash(url),
            isReadOnly: schemaTooNew || !writable,
            missingBinaries: missing,
            orphanFiles: orphans,
            syncProvider: ConflictCopyDetector.syncProvider(for: url)
        )
    }

    private func loadRecords<T: Decodable & Identifiable>(in directory: URL, kind: LibraryConflict.Kind, conflicts: inout [LibraryConflict]) -> [T] where T.ID == UUID {
        guard let names = try? fileManager.contentsOfDirectory(atPath: directory.path) else { return [] }
        var records: [UUID: T] = [:]
        var conflictNames: [(UUID, String)] = []
        for name in names where name.hasSuffix(".json") {
            if let original = ConflictCopyDetector.originalID(forConflictFileName: name) {
                conflictNames.append((original, name))
                continue
            }
            let fileURL = directory.appendingPathComponent(name)
            if let data = try? Data(contentsOf: fileURL), let record = try? AtomicFile.decoder.decode(T.self, from: data) {
                records[record.id] = record
            } else {
                Log.library.error("Skipped unreadable library record")
            }
        }
        for (id, name) in conflictNames {
            let originalURL = directory.appendingPathComponent("\(id.uuidString).json")
            let conflictURL = directory.appendingPathComponent(name)
            conflicts.append(LibraryConflict(
                kind: kind,
                recordID: id,
                originalURL: originalURL,
                conflictURL: conflictURL,
                originalSummary: summary(of: originalURL, kind: kind),
                conflictSummary: summary(of: conflictURL, kind: kind),
                originalModified: (try? originalURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                conflictModified: (try? conflictURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            ))
        }
        return Array(records.values)
    }

    private func summary(of url: URL, kind: LibraryConflict.Kind) -> String {
        guard let data = try? Data(contentsOf: url) else { return String(localized: "Missing") }
        switch kind {
        case .set:
            guard let set = try? AtomicFile.decoder.decode(FontSet.self, from: data) else { return String(localized: "Unreadable") }
            return String(localized: "“\(set.name)”, \(set.members.count) fonts, edited by \(set.modifiedBy ?? "unknown")")
        case .font:
            guard let record = try? AtomicFile.decoder.decode(LibraryFontRecord.self, from: data) else { return String(localized: "Unreadable") }
            return String(localized: "\(record.originalFileName), tags: \(record.tags.isEmpty ? "none" : record.tags.joined(separator: ", ")), edited by \(record.modifiedBy ?? "unknown")")
        case .manifest:
            return String(localized: "Library settings")
        }
    }

    private func loadTrash(_ url: URL) -> [LibraryTrashItem] {
        let trash = url.appendingPathComponent(LibraryFormat.trashDirectory)
        guard let folders = try? fileManager.contentsOfDirectory(atPath: trash.path) else { return [] }
        return folders.compactMap { folder in
            let recordURL = trash.appendingPathComponent(folder).appendingPathComponent("record.json")
            guard let data = try? Data(contentsOf: recordURL), let record = try? AtomicFile.decoder.decode(LibraryFontRecord.self, from: data) else { return nil }
            let deleted = (try? recordURL.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date()
            return LibraryTrashItem(folderName: folder, record: record, deletedAt: deleted)
        }.sorted { $0.deletedAt > $1.deletedAt }
    }

    private func relativePath(of fileURL: URL, in libraryURL: URL) -> String {
        let base = libraryURL.standardizedFileURL.path
        let path = fileURL.standardizedFileURL.path
        guard path.hasPrefix(base + "/") else { return fileURL.lastPathComponent }
        return String(path.dropFirst(base.count + 1))
    }

    private func writable(_ id: UUID) throws -> LibraryContents {
        guard let library = libraries[id] else { throw LibraryError.unknownLibrary }
        if library.isReadOnly { throw LibraryError.readOnly }
        return library
    }

    // MARK: Library settings

    func rename(_ id: UUID, to name: String) throws -> LibraryContents {
        var library = try writable(id)
        library.manifest.name = name
        library.manifest.modifiedAt = Date()
        try writeJSON(library.manifest, to: library.url.appendingPathComponent(LibraryFormat.manifestName))
        libraries[id] = library
        return library
    }

    // MARK: Sets

    func saveSet(_ set: FontSet) throws -> LibraryContents {
        var library = try writable(set.libraryID)
        var updated = set
        updated.modifiedAt = Date()
        updated.modifiedBy = LibraryFormat.deviceName
        try writeJSON(updated, to: library.url.appendingPathComponent(LibraryFormat.setRecordsDirectory).appendingPathComponent("\(set.id.uuidString).json"))
        library.sets.removeAll { $0.id == set.id }
        library.sets.append(updated)
        libraries[set.libraryID] = library
        return library
    }

    /// Deletes a set and its nested sets. Fonts are never deleted by removing a set.
    func deleteSet(_ setID: UUID, in libraryID: UUID) throws -> LibraryContents {
        var library = try writable(libraryID)
        var toDelete: Set<UUID> = [setID]
        var changed = true
        while changed {
            changed = false
            for set in library.sets where set.parentID.map(toDelete.contains) == true && !toDelete.contains(set.id) {
                toDelete.insert(set.id)
                changed = true
            }
        }
        for id in toDelete {
            let url = library.url.appendingPathComponent(LibraryFormat.setRecordsDirectory).appendingPathComponent("\(id.uuidString).json")
            try coordinateWrite(url) { target in
                if fileManager.fileExists(atPath: target.path) { try fileManager.removeItem(at: target) }
            }
        }
        library.sets.removeAll { toDelete.contains($0.id) }
        libraries[libraryID] = library
        return library
    }

    // MARK: Tags

    func setTags(_ tags: [String], forRecordsContaining postScriptName: String, fingerprint: String?, in libraryID: UUID) throws -> LibraryContents {
        var library = try writable(libraryID)
        for index in library.fonts.indices where library.fonts[index].faces.contains(where: { $0.postScriptName == postScriptName }) && (fingerprint == nil || library.fonts[index].sha256 == fingerprint) {
            var record = library.fonts[index]
            guard Set(record.tags) != Set(tags) else { continue }
            record.tags = tags.sorted()
            record.modifiedAt = Date()
            record.modifiedBy = LibraryFormat.deviceName
            try writeJSON(record, to: recordURL(record.id, in: library))
            library.fonts[index] = record
        }
        libraries[libraryID] = library
        return library
    }

    /// The file a record points to, or an error if that is outside the library (through `..` or a
    /// symbolic link to another folder).
    private func binaryURL(_ record: LibraryFontRecord, in library: LibraryContents) throws -> URL {
        let url = library.url.appendingPathComponent(record.relativePath)
        guard LibraryFormat.isSafeRelativePath(record.relativePath),
              (url.deletingLastPathComponent().canonicalFileURL.path + "/").hasPrefix(library.url.canonicalFileURL.path + "/") else {
            throw LibraryError.outsideLibrary(record.originalFileName)
        }
        return url
    }

    private func recordURL(_ id: UUID, in library: LibraryContents) -> URL {
        library.url.appendingPathComponent(LibraryFormat.fontRecordsDirectory).appendingPathComponent("\(id.uuidString).json")
    }

    // MARK: Import (transactional)

    /// Copies accepted candidates into the library. Binaries are first copied to a hidden staging
    /// folder and verified; only then are they moved into place and their records written. If the
    /// task is cancelled or a step fails, everything written by this transaction is rolled back.
    /// `existingTags` holds the tags the user already gave these fonts, by file hash. The library's
    /// records decide its fonts' tags from here on, so they have to start with them.
    func importFiles(_ planned: [PlannedImport], into libraryID: UUID, options: ImportOptions, existingTags: [String: [String]] = [:], progress: (@Sendable (Int, Int) -> Void)? = nil) async throws -> LibraryImportResult {
        var library = try writable(libraryID)
        let accepted = planned.filter { $0.disposition.isAccepted }
        var result = LibraryImportResult(planned: planned)
        guard !accepted.isEmpty else { return result }

        let staging = library.url.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: staging) }

        // Phase 1: stage and verify (cancellable).
        var staged: [(PlannedImport, URL, UUID)] = []
        for (index, item) in accepted.enumerated() {
            if Task.isCancelled { result.cancelled = true; return result }
            let id = UUID()
            let stagedURL = staging.appendingPathComponent("\(id.uuidString).\(item.candidate.sourceURL.pathExtension.lowercased())")
            try fileManager.copyItem(at: item.candidate.sourceURL, to: stagedURL)
            let hash = try FileHasher.sha256(of: stagedURL)
            guard hash == item.candidate.sha256 else { throw LibraryError.integrityCheckFailed(item.candidate.sourceURL.lastPathComponent) }
            staged.append((item, stagedURL, id))
            progress?(index + 1, accepted.count + 1)
            await Task.yield()
        }
        if Task.isCancelled { result.cancelled = true; return result }

        // Phase 2: commit (not cancellable; rolled back on failure).
        var committedBinaries: [URL] = []
        var committedRecords: [URL] = []
        var replacedRecords: [(LibraryFontRecord, URL)] = []
        do {
            for (item, stagedURL, id) in staged {
                let family = sanitize(item.candidate.faces.first?.familyName ?? "Unknown")
                let folder = library.url.appendingPathComponent(LibraryFormat.fontsDirectory).appendingPathComponent(family, isDirectory: true)
                try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
                let destination = uniqueURL(folder.appendingPathComponent(sanitize(item.candidate.sourceURL.lastPathComponent)))
                try coordinateWrite(destination) { target in try fileManager.moveItem(at: stagedURL, to: target) }
                committedBinaries.append(destination)
                var tags = Set(existingTags[item.candidate.sha256 ?? ""] ?? [])
                if case .replace(let oldID, _) = item.disposition, let old = library.fonts.first(where: { $0.id == oldID }) { tags.formUnion(old.tags) }
                let record = LibraryFontRecord(
                    id: id,
                    relativePath: relativePath(of: destination, in: library.url),
                    sha256: item.candidate.sha256 ?? "",
                    size: item.candidate.size,
                    format: item.candidate.format.rawValue,
                    originalFileName: item.candidate.sourceURL.lastPathComponent,
                    addedAt: Date(),
                    addedBy: LibraryFormat.deviceName,
                    faces: item.candidate.faces,
                    tags: tags.sorted(),
                    modifiedAt: Date(),
                    modifiedBy: LibraryFormat.deviceName
                )
                let url = recordURL(id, in: library)
                try writeJSON(record, to: url)
                committedRecords.append(url)
                library.fonts.append(record)
                result.added.append(record)
                if case .replace(let oldID, _) = item.disposition, let old = library.fonts.first(where: { $0.id == oldID }) {
                    let trashURL = try moveRecordToTrash(old, in: library)
                    replacedRecords.append((old, trashURL))
                    library.fonts.removeAll { $0.id == oldID }
                    result.replaced.append(old)
                }
            }
        } catch {
            for url in committedRecords { try? fileManager.removeItem(at: url) }
            for url in committedBinaries { try? fileManager.removeItem(at: url) }
            for (old, trashURL) in replacedRecords { try? restore(trashFolder: trashURL, record: old, in: library) }
            Log.library.error("Import rolled back: \(error.localizedDescription, privacy: .public)")
            libraries[libraryID] = try? load(library.url)
            throw error
        }

        // Phase 3: sets. Files from a dropped folder go into nested sets mirroring the folder
        // structure (under the destination set, if any); loose files go into the destination set.
        var sets = library.sets
        var changedSetIDs = Set<UUID>()
        var createdIDs = Set<UUID>()
        func references(_ record: LibraryFontRecord) -> [FaceReference] {
            record.faces.map { FaceReference(postScriptName: $0.postScriptName, fingerprint: record.sha256, familyName: $0.familyName, styleName: $0.styleName) }
        }
        func findOrCreateSet(named name: String, parent: UUID?) -> Int {
            if let index = sets.firstIndex(where: { $0.name == name && $0.parentID == parent }) { return index }
            let set = FontSet(libraryID: libraryID, name: name, parentID: parent, sortIndex: sets.count)
            sets.append(set)
            createdIDs.insert(set.id)
            return sets.count - 1
        }
        for record in result.added {
            let candidate = staged.first(where: { $0.2 == record.id })?.0.candidate
            var targetIndex: Int?
            if options.createSetsFromFolders, let root = candidate?.rootFolderName {
                let components = [root] + (candidate?.folderPath?.split(separator: "/").map(String.init) ?? [])
                var parent = options.destinationSet
                for component in components {
                    let index = findOrCreateSet(named: component, parent: parent)
                    parent = sets[index].id
                    targetIndex = index
                }
            } else if let destination = options.destinationSet {
                targetIndex = sets.firstIndex { $0.id == destination }
            }
            if let targetIndex {
                sets[targetIndex].members.append(contentsOf: references(record))
                changedSetIDs.insert(sets[targetIndex].id)
            }
        }
        for index in sets.indices where changedSetIDs.contains(sets[index].id) || createdIDs.contains(sets[index].id) {
            sets[index].modifiedAt = Date()
            sets[index].modifiedBy = LibraryFormat.deviceName
            try writeJSON(sets[index], to: library.url.appendingPathComponent(LibraryFormat.setRecordsDirectory).appendingPathComponent("\(sets[index].id.uuidString).json"))
        }
        library.sets = sets
        result.createdSets = sets.filter { createdIDs.contains($0.id) }
        libraries[libraryID] = library
        progress?(accepted.count + 1, accepted.count + 1)
        Log.library.info("Imported \(result.added.count) fonts into a library")
        return result
    }

    private func sanitize(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\\u{0}").union(.controlCharacters)
        let cleaned = name.components(separatedBy: invalid).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        let trimmed = cleaned.hasPrefix(".") ? "_" + cleaned.dropFirst() : cleaned
        return trimmed.isEmpty ? "Untitled" : Self.shortened(trimmed)
    }

    /// Shortens a name to what a file system accepts (255 bytes, less room for a number), keeping
    /// the extension: without it the font would never be found again.
    static func shortened(_ name: String, maxBytes: Int = 200) -> String {
        guard name.utf8.count > maxBytes else { return name }
        var ext = (name as NSString).pathExtension
        if ext.utf8.count > 16 { ext = "" }
        var base = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        let limit = maxBytes - (ext.isEmpty ? 0 : ext.utf8.count + 1)
        while base.utf8.count > limit { base.removeLast() }
        base = base.trimmingCharacters(in: .whitespaces)
        return ext.isEmpty ? base : "\(base).\(ext)"
    }

    private func uniqueURL(_ url: URL) -> URL {
        guard fileManager.fileExists(atPath: url.path) else { return url }
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var counter = 2
        while true {
            let candidate = url.deletingLastPathComponent().appendingPathComponent("\(base) \(counter)").appendingPathExtension(ext)
            if !fileManager.fileExists(atPath: candidate.path) { return candidate }
            counter += 1
        }
    }

    // MARK: Trash

    /// Moves font records and binaries into the library's recoverable trash.
    func moveToTrash(recordIDs: [UUID], in libraryID: UUID) throws -> LibraryContents {
        var library = try writable(libraryID)
        for id in recordIDs {
            guard let record = library.fonts.first(where: { $0.id == id }) else { continue }
            _ = try moveRecordToTrash(record, in: library)
            library.fonts.removeAll { $0.id == id }
        }
        library.trash = loadTrash(library.url)
        libraries[libraryID] = library
        return library
    }

    private func moveRecordToTrash(_ record: LibraryFontRecord, in library: LibraryContents) throws -> URL {
        let binary = try binaryURL(record, in: library)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let folder = library.url.appendingPathComponent(LibraryFormat.trashDirectory).appendingPathComponent("\(stamp)-\(record.id.uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        // The record goes first: a font in the trash without one couldn't be restored.
        do {
            try writeJSON(record, to: folder.appendingPathComponent("record.json"))
            if fileManager.fileExists(atPath: binary.path) {
                try coordinateWrite(binary) { target in try fileManager.moveItem(at: target, to: folder.appendingPathComponent(binary.lastPathComponent)) }
            }
        } catch {
            try? fileManager.removeItem(at: folder)
            throw error
        }
        let recordFile = recordURL(record.id, in: library)
        try coordinateWrite(recordFile) { target in
            if fileManager.fileExists(atPath: target.path) { try fileManager.removeItem(at: target) }
        }
        return folder
    }

    func restoreFromTrash(_ item: LibraryTrashItem, in libraryID: UUID) throws -> LibraryContents {
        var library = try writable(libraryID)
        let folder = library.url.appendingPathComponent(LibraryFormat.trashDirectory).appendingPathComponent(item.folderName)
        try restore(trashFolder: folder, record: item.record, in: library)
        library = try load(library.url)
        libraries[libraryID] = library
        return library
    }

    private func restore(trashFolder: URL, record: LibraryFontRecord, in library: LibraryContents) throws {
        let destination = try binaryURL(record, in: library)
        let binaryName = URL(fileURLWithPath: record.relativePath).lastPathComponent
        let trashedBinary = trashFolder.appendingPathComponent(binaryName)
        try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        var restoredRecord = record
        if fileManager.fileExists(atPath: trashedBinary.path) {
            let target = uniqueURL(destination)
            try coordinateWrite(target) { url in try fileManager.moveItem(at: trashedBinary, to: url) }
            restoredRecord.relativePath = relativePath(of: target, in: library.url)
        }
        try writeJSON(restoredRecord, to: recordURL(record.id, in: library))
        try? fileManager.removeItem(at: trashFolder)
    }

    /// Permanently removes items from the library trash. Only called after explicit confirmation.
    func emptyTrash(in libraryID: UUID) throws -> LibraryContents {
        var library = try writable(libraryID)
        let trash = library.url.appendingPathComponent(LibraryFormat.trashDirectory)
        for item in library.trash {
            let folder = trash.appendingPathComponent(item.folderName)
            try coordinateWrite(folder) { target in try fileManager.removeItem(at: target) }
        }
        library.trash = []
        libraries[libraryID] = library
        return library
    }

    // MARK: Conflicts

    func resolve(_ conflict: LibraryConflict, choice: ConflictChoice, in libraryID: UUID) throws -> LibraryContents {
        let library = try writable(libraryID)
        switch choice {
        case .keepOriginal:
            try coordinateWrite(conflict.conflictURL) { target in try fileManager.removeItem(at: target) }
        case .keepConflict:
            let data = try Data(contentsOf: conflict.conflictURL)
            try coordinateWrite(conflict.originalURL) { target in try data.write(to: target, options: .atomic) }
            try coordinateWrite(conflict.conflictURL) { target in try fileManager.removeItem(at: target) }
        case .merge:
            switch conflict.kind {
            case .set:
                let a = try AtomicFile.decoder.decode(FontSet.self, from: Data(contentsOf: conflict.originalURL))
                let b = try AtomicFile.decoder.decode(FontSet.self, from: Data(contentsOf: conflict.conflictURL))
                var merged = a.modifiedAt >= b.modifiedAt ? a : b
                var seen = Set<FaceReference>()
                merged.members = (a.members + b.members).filter { seen.insert($0).inserted }
                merged.modifiedAt = Date()
                merged.modifiedBy = LibraryFormat.deviceName
                try writeJSON(merged, to: conflict.originalURL)
            case .font:
                let a = try AtomicFile.decoder.decode(LibraryFontRecord.self, from: Data(contentsOf: conflict.originalURL))
                let b = try AtomicFile.decoder.decode(LibraryFontRecord.self, from: Data(contentsOf: conflict.conflictURL))
                var merged = a.modifiedAt >= b.modifiedAt ? a : b
                merged.tags = Array(Set(a.tags).union(b.tags)).sorted()
                merged.modifiedAt = Date()
                merged.modifiedBy = LibraryFormat.deviceName
                try writeJSON(merged, to: conflict.originalURL)
            case .manifest:
                break
            }
            try coordinateWrite(conflict.conflictURL) { target in try fileManager.removeItem(at: target) }
        }
        let reloaded = try load(library.url)
        libraries[libraryID] = reloaded
        return reloaded
    }
}
