import Foundation
import Testing
@testable import Fontwell

@Suite("Portable libraries and import")
struct LibraryTests {
    func makeSourceFolder() throws -> (root: URL, family: String) {
        let root = try Fixtures.temporaryDirectory("import-src")
        let family = Fixtures.uniqueFamily("Lib")
        let brand = root.appendingPathComponent("Brand Kit", isDirectory: true)
        try Fixtures.makeFont(family: family, style: "Regular", in: brand)
        try Fixtures.makeFont(family: family, style: "Bold", in: brand.appendingPathComponent("Headlines"))
        try Data("not a font".utf8).write(to: brand.appendingPathComponent("broken.otf"))
        return (root, family)
    }

    @Test func createOpenAndImportTransactionally() async throws {
        let (source, family) = try makeSourceFolder()
        let libraryParent = try Fixtures.temporaryDirectory("libs")
        defer { Fixtures.remove(source); Fixtures.remove(libraryParent) }
        let service = LibraryService()
        let library = try await service.create(at: libraryParent.appendingPathComponent("Team"), name: "Team")
        #expect(library.url.pathExtension == "fontwelllibrary")
        #expect(FileManager.default.fileExists(atPath: library.url.appendingPathComponent("Library.json").path))

        let candidates = await ImportPreparer.prepare([source.appendingPathComponent("Brand Kit")])
        #expect(candidates.count == 3)
        var options = ImportOptions()
        options.destinationLibrary = library.manifest.id
        let plan = ImportPlanner.plan(candidates, existing: library.fonts, options: options)
        #expect(plan.filter { $0.disposition.isAccepted }.count == 2)
        let result = try await service.importFiles(plan, into: library.manifest.id, options: options)
        #expect(result.added.count == 2)
        #expect(Set(result.createdSets.map(\.name)) == ["Brand Kit", "Headlines"])
        let headlines = try #require(result.createdSets.first { $0.name == "Headlines" })
        let brand = try #require(result.createdSets.first { $0.name == "Brand Kit" })
        #expect(headlines.parentID == brand.id)
        #expect(headlines.members.map(\.postScriptName) == [Fixtures.postScriptName(family: family, style: "Bold")])

        // Reopen from disk: records, sets and binaries are all there; no staging folder remains.
        let reopened = try await LibraryService().open(at: library.url)
        #expect(reopened.fonts.count == 2)
        #expect(reopened.sets.count == 2)
        #expect(reopened.missingBinaries.isEmpty)
        #expect(reopened.orphanFiles.isEmpty)
        let contents = try FileManager.default.contentsOfDirectory(atPath: library.url.path)
        #expect(!contents.contains { $0.hasPrefix(".staging") })
        // Source files are untouched.
        #expect(FileManager.default.fileExists(atPath: source.appendingPathComponent("Brand Kit/broken.otf").path))
    }

    @Test func duplicatePlanning() async throws {
        let (source, family) = try makeSourceFolder()
        defer { Fixtures.remove(source) }
        let candidates = await ImportPreparer.prepare([source])
        let regular = try #require(candidates.first { $0.faces.first?.styleName == "Regular" })
        let existing = LibraryFontRecord(id: UUID(), relativePath: "Fonts/x.ttf", sha256: regular.sha256!, size: regular.size, format: "ttf", originalFileName: "x.ttf", addedAt: Date(), addedBy: nil, faces: regular.faces, tags: [], modifiedAt: Date(), modifiedBy: nil)
        var options = ImportOptions()
        let plan = ImportPlanner.plan(candidates + [regular], existing: [existing], options: options)
        let dispositions = plan.map(\.disposition)
        #expect(dispositions.contains { if case .skipExactDuplicate = $0 { true } else { false } })
        #expect(dispositions.contains { if case .skipDuplicateInBatch = $0 { true } else { false } })
        #expect(dispositions.contains { if case .rejected = $0 { true } else { false } })

        // Same PostScript name, different binary and newer version.
        let directory = try Fixtures.temporaryDirectory("versions")
        defer { Fixtures.remove(directory) }
        let newer = try Fixtures.makeFont(family: family, style: "Regular", version: "Version 3.000", in: directory, base: Fixtures.baseFonts[1])
        let newerCandidate = ImportPreparer.inspect(.init(url: newer))
        var existingV1 = existing
        existingV1.faces = existing.faces.map { var f = $0; f.version = "1.000"; return f }
        #expect(ImportPlanner.plan([newerCandidate], existing: [existingV1], options: options).first?.disposition == .newerVersion(existing: "x.ttf", existingVersion: "1.000"))
        options.collisionPolicy = .replaceOlder
        #expect(ImportPlanner.plan([newerCandidate], existing: [existingV1], options: options).first?.disposition == .replace(recordID: existing.id, existingVersion: "1.000"))
        options.collisionPolicy = .skip
        guard case .skipCollision = ImportPlanner.plan([newerCandidate], existing: [existingV1], options: options).first?.disposition else { Issue.record("skip policy"); return }
        #expect(ImportPlanner.compareVersions("Version 1.010", "1.009") == .orderedDescending)
        #expect(ImportPlanner.compareVersions("1.10", "1.9") == .orderedAscending) // font versions are decimal
        #expect(ImportPlanner.compareVersions("2.0", "2.000") == .orderedSame)
    }

    @Test func cancellationLeavesNoPartialMetadata() async throws {
        let (source, _) = try makeSourceFolder()
        let parent = try Fixtures.temporaryDirectory("cancel")
        defer { Fixtures.remove(source); Fixtures.remove(parent) }
        let service = LibraryService()
        let library = try await service.create(at: parent.appendingPathComponent("L"), name: "L")
        let candidates = await ImportPreparer.prepare([source])
        var options = ImportOptions()
        options.destinationLibrary = library.manifest.id
        let plan = ImportPlanner.plan(candidates, existing: [], options: options)
        let task = Task { try await service.importFiles(plan, into: library.manifest.id, options: options) }
        task.cancel()
        let result = try await task.value
        #expect(result.cancelled)
        let reopened = try await LibraryService().open(at: library.url)
        #expect(reopened.fonts.isEmpty)
        #expect(reopened.orphanFiles.isEmpty)
    }

    @Test func setsTrashAndRestore() async throws {
        let (source, _) = try makeSourceFolder()
        let parent = try Fixtures.temporaryDirectory("trash")
        defer { Fixtures.remove(source); Fixtures.remove(parent) }
        let service = LibraryService()
        let library = try await service.create(at: parent.appendingPathComponent("T"), name: "T")
        let id = library.manifest.id
        var options = ImportOptions()
        options.destinationLibrary = id
        options.createSetsFromFolders = false
        let plan = ImportPlanner.plan(await ImportPreparer.prepare([source]), existing: [], options: options)
        let imported = try await service.importFiles(plan, into: id, options: options)
        #expect(imported.createdSets.isEmpty)

        let parentSet = FontSet(libraryID: id, name: "Parent")
        let child = FontSet(libraryID: id, name: "Child", parentID: parentSet.id)
        _ = try await service.saveSet(parentSet)
        _ = try await service.saveSet(child)
        var afterDelete = try await service.deleteSet(parentSet.id, in: id)
        #expect(afterDelete.sets.isEmpty)
        #expect(afterDelete.fonts.count == 2) // deleting sets never deletes fonts

        let record = try #require(afterDelete.fonts.first)
        afterDelete = try await service.moveToTrash(recordIDs: [record.id], in: id)
        #expect(afterDelete.fonts.count == 1)
        #expect(afterDelete.trash.count == 1)
        #expect(!FileManager.default.fileExists(atPath: library.url.appendingPathComponent(record.relativePath).path))
        let restored = try await service.restoreFromTrash(afterDelete.trash[0], in: id)
        #expect(restored.fonts.count == 2)
        #expect(restored.trash.isEmpty)
        #expect(restored.missingBinaries.isEmpty)
    }

    @Test func syncConflictCopiesAreDetectedAndMerged() async throws {
        let parent = try Fixtures.temporaryDirectory("conflict")
        defer { Fixtures.remove(parent) }
        let service = LibraryService()
        let library = try await service.create(at: parent.appendingPathComponent("C"), name: "C")
        let id = library.manifest.id
        let a = FaceReference(postScriptName: "A-Regular", fingerprint: "a")
        let b = FaceReference(postScriptName: "B-Regular", fingerprint: "b")
        let set = FontSet(libraryID: id, name: "Shared", members: [a])
        _ = try await service.saveSet(set)
        // Another Mac edited the same set; Dropbox kept a conflicted copy.
        var other = set
        other.members = [b]
        let conflictURL = library.url.appendingPathComponent("Records/Sets/\(set.id.uuidString) (Jane's conflicted copy 2026-09-01).json")
        try AtomicFile.encoder.encode(other).write(to: conflictURL)

        let reloaded = try await service.reload(id)
        #expect(reloaded.conflicts.count == 1)
        #expect(reloaded.status == .conflicts)
        // The original is intact (never silently overwritten).
        #expect(reloaded.sets.first?.members == [a])
        let merged = try await service.resolve(reloaded.conflicts[0], choice: .merge, in: id)
        #expect(merged.conflicts.isEmpty)
        #expect(Set(merged.sets.first?.members ?? []) == [a, b])
        #expect(!FileManager.default.fileExists(atPath: conflictURL.path))
    }

    @Test func conflictNameDetection() {
        let id = UUID().uuidString
        #expect(ConflictCopyDetector.originalID(forConflictFileName: "\(id).json") == nil)
        #expect(ConflictCopyDetector.originalID(forConflictFileName: "\(id) (Jane's conflicted copy 2026-01-02).json")?.uuidString == id)
        #expect(ConflictCopyDetector.originalID(forConflictFileName: "\(id) 2.json")?.uuidString == id)
        #expect(ConflictCopyDetector.originalID(forConflictFileName: "\(id) (1).json")?.uuidString == id)
        #expect(ConflictCopyDetector.originalID(forConflictFileName: "notes.json") == nil)
        #expect(ConflictCopyDetector.syncProvider(for: URL(fileURLWithPath: "/Users/x/Library/CloudStorage/Dropbox/Fonts.fontwelllibrary")) == "Dropbox")
        #expect(ConflictCopyDetector.syncProvider(for: URL(fileURLWithPath: "/Users/x/Library/Mobile Documents/com~apple~CloudDocs/F")) == "iCloud Drive")
    }

    @Test func newerSchemaAndReadOnlyLibrariesOpenReadOnly() async throws {
        let parent = try Fixtures.temporaryDirectory("readonly")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent.appendingPathComponent("R.fontwelllibrary/Records/Fonts").path)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent.appendingPathComponent("R.fontwelllibrary").path)
            Fixtures.remove(parent)
        }
        let service = LibraryService()
        let library = try await service.create(at: parent.appendingPathComponent("R"), name: "R")
        var manifest = library.manifest
        manifest.schemaVersion = LibraryFormat.schemaVersion + 1
        try AtomicFile.write(manifest, to: library.url.appendingPathComponent("Library.json"))
        let future = try await LibraryService().open(at: library.url)
        #expect(future.isReadOnly)

        manifest.schemaVersion = LibraryFormat.schemaVersion
        try AtomicFile.write(manifest, to: library.url.appendingPathComponent("Library.json"))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: library.url.appendingPathComponent("Records/Fonts").path)
        let service2 = LibraryService()
        let locked = try await service2.open(at: library.url)
        #expect(locked.isReadOnly)
        await #expect(throws: LibraryError.self) {
            _ = try await service2.saveSet(FontSet(libraryID: locked.manifest.id, name: "Nope"))
        }
    }

    @Test func notALibraryIsRejected() async throws {
        let directory = try Fixtures.temporaryDirectory("notlib")
        defer { Fixtures.remove(directory) }
        await #expect(throws: (any Error).self) { _ = try await LibraryService().open(at: directory) }
    }
}
