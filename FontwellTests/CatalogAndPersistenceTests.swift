import Foundation
import Testing
@testable import Fontwell

@Suite("Catalog index, persistence and folders")
struct CatalogAndPersistenceTests {
    @Test func databaseMigratesToCurrentSchema() async throws {
        let directory = try Fixtures.temporaryDirectory("db")
        defer { Fixtures.remove(directory) }
        let database = try CatalogDatabase(url: directory.appendingPathComponent("catalog.sqlite"))
        #expect(await database.schemaVersion == CatalogDatabase.currentSchemaVersion)
        // Re-opening an existing database is a no-op migration.
        let again = try CatalogDatabase(url: directory.appendingPathComponent("catalog.sqlite"))
        #expect(await again.schemaVersion == CatalogDatabase.currentSchemaVersion)
    }

    @Test func incrementalIndexingAddsChangesAndRemovesFiles() async throws {
        let directory = try Fixtures.temporaryDirectory("index")
        defer { Fixtures.remove(directory) }
        let database = try CatalogDatabase(url: directory.appendingPathComponent("db.sqlite"))
        let indexer = CatalogIndexer(database: database)
        let fonts = directory.appendingPathComponent("fonts", isDirectory: true)
        let family = Fixtures.uniqueFamily("Index")
        let regular = try Fixtures.makeFont(family: family, in: fonts)
        try Fixtures.makeFont(family: family, style: "Bold", in: fonts.appendingPathComponent("Sub"))
        let folderID = UUID()
        let scope = IndexScope.locations([FontLocation.folder(folderID).storageKey])

        let first = try await indexer.index(FontDiscovery.enumerate(root: fonts, location: .folder(folderID)), scope: scope)
        #expect(first.files.count == 2)
        let (_, faces) = try await database.loadCatalog()
        let regularFace = try #require(faces.first { $0.styleName == "Regular" })

        // Unchanged files are skipped.
        let second = try await indexer.index(FontDiscovery.enumerate(root: fonts, location: .folder(folderID)), scope: scope)
        #expect(second.files.isEmpty)
        #expect(second.unchanged == 2)

        // Tag the face, then update the file in place (new version, same PostScript name).
        let tag = Tag(name: "Keep")
        try await database.saveTag(tag)
        try await database.setTagAssignments([tag.id], for: regularFace.metadataKey)
        try await Task.sleep(for: .milliseconds(1100))
        try Fixtures.makeFont(family: family, version: "Version 9.000", in: fonts, base: Fixtures.baseFonts[1])
        let third = try await indexer.index(FontDiscovery.enumerate(root: fonts, location: .folder(folderID)), scope: scope)
        #expect(third.files.count == 1)
        let updated = try #require(try await database.loadCatalog().faces.first { $0.styleName == "Regular" })
        #expect(updated.id == regularFace.id)           // stable identity
        #expect(updated.version == "9.000")
        #expect(updated.fingerprint != regularFace.fingerprint)
        #expect(try await database.loadTagAssignments()[updated.metadataKey]?.count == 1) // metadata migrated

        // Removal is detected within scope.
        try FileManager.default.removeItem(at: regular)
        let fourth = try await indexer.index(FontDiscovery.enumerate(root: fonts, location: .folder(folderID)), scope: scope)
        #expect(fourth.removedFileIDs.count == 1)
        #expect(try await database.counts().faces == 1)
    }

    @Test func corruptFilesAreIndexedAsIssuesWithoutStoppingTheBatch() async throws {
        let directory = try Fixtures.temporaryDirectory("corrupt")
        defer { Fixtures.remove(directory) }
        let database = try CatalogDatabase(url: directory.appendingPathComponent("db.sqlite"))
        let fonts = directory.appendingPathComponent("fonts", isDirectory: true)
        try Fixtures.makeFont(family: Fixtures.uniqueFamily("Good"), in: fonts)
        try FileManager.default.createDirectory(at: fonts, withIntermediateDirectories: true)
        try Data(repeating: 7, count: 300).write(to: fonts.appendingPathComponent("bad.ttf"))
        let delta = try await CatalogIndexer(database: database).index(FontDiscovery.enumerate(root: fonts, location: .folder(UUID())), scope: .none)
        #expect(delta.files.count == 2)
        #expect(delta.issues.count == 1)
        #expect(try await database.counts().faces == 1)
    }

    @Test func organizationDataRoundTrips() async throws {
        let directory = try Fixtures.temporaryDirectory("org")
        defer { Fixtures.remove(directory) }
        let database = try CatalogDatabase(url: directory.appendingPathComponent("db.sqlite"))
        let tag = Tag(name: "Brand")
        try await database.saveTag(tag)
        let key = FaceKey(postScriptName: "X-Regular", fingerprint: "abc")
        try await database.setTagAssignments([tag.id], for: key)
        try await database.setFavorite(key, true)
        try await database.recordUse([key])
        try await database.recordUse([key])
        try await database.setCategoryOverride(.display, for: key)
        try await database.setValue(["a": 1], forKey: "test")
        #expect(try await database.loadTags().map(\.name) == ["Brand"])
        #expect(try await database.loadTagAssignments()[key] == [tag.id])
        #expect(try await database.loadFavorites()[key] != nil)
        #expect(try await database.loadUsage()[key]?.count == 2)
        #expect(try await database.loadCategoryOverrides()[key] == .display)
        #expect(await database.value([String: Int].self, forKey: "test") == ["a": 1])
        try await database.deleteTag(tag.id)
        #expect(try await database.loadTagAssignments()[key] == nil) // cascade
        #expect(FaceKey(storageString: key.storageString) == key)
    }

    @Test func atomicFileRecoversFromBackup() throws {
        let directory = try Fixtures.temporaryDirectory("atomic")
        defer { Fixtures.remove(directory) }
        let url = directory.appendingPathComponent("state.json")
        try AtomicFile.write(["value": 1], to: url, keepBackup: true)
        try AtomicFile.write(["value": 2], to: url, keepBackup: true)
        try Data("{corrupt".utf8).write(to: url)
        let recovered = try AtomicFile.read([String: Int].self, from: url, recoverFromBackup: true)
        #expect(recovered["value"] == 1)
    }

    @Test func bookmarksResolveAndStatusReflectsAccess() throws {
        let directory = try Fixtures.temporaryDirectory("bookmark")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.appendingPathComponent("locked").path)
            Fixtures.remove(directory)
        }
        let folder = directory.appendingPathComponent("Fonts", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bookmark = try #require(BookmarkStore.makeBookmark(for: folder))
        let resolved = try #require(BookmarkStore.resolve(bookmark))
        #expect(resolved.url.standardizedFileURL.path == folder.standardizedFileURL.path)
        if resolved.didStartAccess { resolved.url.stopAccessingSecurityScopedResource() }
        #expect(BookmarkStore.status(of: folder) == .ready)
        #expect(BookmarkStore.status(of: directory.appendingPathComponent("gone")) == .missing)
        #expect(BookmarkStore.status(of: URL(fileURLWithPath: "/Volumes/FontwellNoSuchVolume/Fonts")) == .offline)
        let locked = directory.appendingPathComponent("locked", isDirectory: true)
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        #expect(BookmarkStore.status(of: locked) == .permissionDenied)
    }

    @Test func watcherReportsCoalescedChanges() async throws {
        let directory = try Fixtures.temporaryDirectory("watch")
        defer { Fixtures.remove(directory) }
        let collected = LockedBox<[String]>([])
        let watcher = FileSystemWatcher(paths: [directory.path], latency: 0.1, debounce: 0.3) { changes in
            collected.mutate { $0 += changes.map(\.path) }
        }
        watcher.start()
        defer { watcher.stop() }
        try await Task.sleep(for: .milliseconds(300))
        for index in 0..<5 {
            try Fixtures.makeFont(family: Fixtures.uniqueFamily("Watch\(index)"), in: directory)
        }
        var waited = 0
        while collected.value.filter({ $0.hasSuffix(".ttf") }).count < 5 && waited < 50 {
            try await Task.sleep(for: .milliseconds(100))
            waited += 1
        }
        #expect(collected.value.filter { $0.hasSuffix(".ttf") }.count >= 5)
    }

    @Test func folderTreesCountFontsPerSubfolder() {
        let id = UUID()
        let folder = ReferencedFolder(id: id, name: "Root", path: "/fonts", bookmark: nil, sortIndex: 0, status: .ready)
        let entries: [(FontLocation, String)] = [(.folder(id), "/fonts/A"), (.folder(id), "/fonts/A/B"), (.folder(id), "/fonts/A/B"), (.folder(id), "/fonts"), (.folder(UUID()), "/fonts/A")]
        let trees = FolderStore.buildTrees(folders: [folder], entries: entries)
        let a = trees[id]?.first
        #expect(a?.name == "A")
        #expect(a?.fontCount == 3)
        #expect(a?.children.first?.name == "B")
        #expect(a?.children.first?.fontCount == 2)
    }
}

final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value
    init(_ value: Value) { storage = value }
    var value: Value { lock.lock(); defer { lock.unlock() }; return storage }
    func mutate(_ body: (inout Value) -> Void) { lock.lock(); body(&storage); lock.unlock() }
}
