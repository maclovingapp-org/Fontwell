import CoreText
import Foundation
import Testing
@testable import Fontwell

@Suite("Tags survive edits and imports")
@MainActor
struct TagSafetyTests {
    @Test func editingATagKeepsItsAssignments() async throws {
        let directory = try Fixtures.temporaryDirectory("tag-edit")
        defer { Fixtures.remove(directory) }
        let url = directory.appendingPathComponent("db.sqlite")
        let database = try CatalogDatabase(url: url)
        var tag = Tag(name: "Brand")
        let child = Tag(name: "Primary", parentID: tag.id)
        try await database.saveTag(tag)
        try await database.saveTag(child)
        let key = FaceKey(postScriptName: "X-Regular", fingerprint: "abc")
        try await database.setTagAssignments([tag.id, child.id], for: key)
        tag.name = "Client"
        tag.sortIndex = 4
        try await database.saveTag(tag)
        let reopened = try CatalogDatabase(url: url)
        #expect(try await reopened.loadTagAssignments()[key] == [tag.id, child.id])
        #expect(try await reopened.loadTags().first { $0.id == tag.id }?.name == "Client")
    }

    @Test func importingAFontKeepsTheTagsItAlreadyHas() async throws {
        let root = try Fixtures.temporaryDirectory("tag-import")
        defer { Fixtures.remove(root) }
        let font = try Fixtures.makeFont(family: Fixtures.uniqueFamily("Tagged"), in: root.appendingPathComponent("source"))
        let model = AppModel(paths: AppPaths(supportRoot: root.appendingPathComponent("support")))
        let candidates = await ImportPreparer.prepare([font])
        let candidate = try #require(candidates.first)
        let key = FaceKey(postScriptName: try #require(candidate.faces.first).postScriptName, fingerprint: candidate.sha256)
        let tag = try #require(model.organization.ensureTag(path: "Brand/Primary"))
        model.organization.setTag(tag.id, on: [key], assigned: true)

        let library = try #require(await model.libraries.createLibrary(name: "Team"))
        var options = ImportOptions()
        options.destinationLibrary = library
        let result = await model.libraries.importPrepared(ImportPlanner.plan(candidates, existing: [], options: options), options: options)
        #expect(result?.added.first?.tags == ["Brand/Primary"])
        #expect(model.organization.tagAssignments[key] == [tag.id])
    }

    @Test func readOnlyLibrariesDoNotClearLocalTags() throws {
        let directory = try Fixtures.temporaryDirectory("tag-ro")
        defer { Fixtures.remove(directory) }
        let store = OrganizationStore(database: try CatalogDatabase(url: directory.appendingPathComponent("db.sqlite")))
        let key = FaceKey(postScriptName: "X", fingerprint: "1")
        let mine = store.createTag(name: "Mine")
        store.setTag(mine.id, on: [key], assigned: true)
        store.applyLibraryTags(["Theirs"], to: key, keepingLocal: true)
        #expect(store.tagPaths(for: key) == ["Mine", "Theirs"])
        store.applyLibraryTags(["Theirs"], to: key)
        #expect(store.tagPaths(for: key) == ["Theirs"])
    }
}

@Suite("Shared libraries can't reach other files")
struct LibraryContainmentTests {
    /// A library with one font whose record has been rewritten by `edit`.
    private func library(in parent: URL, _ edit: (inout LibraryFontRecord, URL) throws -> Void) async throws -> (service: LibraryService, contents: LibraryContents) {
        let font = try Fixtures.makeFont(family: Fixtures.uniqueFamily("Contained"), in: parent.appendingPathComponent("source"))
        let service = LibraryService()
        let created = try await service.create(at: parent.appendingPathComponent("Shared"), name: "Shared")
        let options = ImportOptions(destinationLibrary: created.manifest.id)
        let plan = ImportPlanner.plan(await ImportPreparer.prepare([font]), existing: [], options: options)
        var record = try #require(try await service.importFiles(plan, into: created.manifest.id, options: options).added.first)
        try edit(&record, created.url)
        try AtomicFile.write(record, to: created.url.appendingPathComponent("Records/Fonts/\(record.id.uuidString).json"))
        return (service, try await service.reload(created.manifest.id))
    }

    @Test func recordsPointingOutsideAreIgnored() async throws {
        let parent = try Fixtures.temporaryDirectory("escape")
        defer { Fixtures.remove(parent) }
        let victim = parent.appendingPathComponent("private.ttf")
        try Data("mine".utf8).write(to: victim)
        let (service, contents) = try await library(in: parent) { record, _ in record.relativePath = "Fonts/../../private.ttf" }
        #expect(contents.fonts.isEmpty)
        _ = try await service.moveToTrash(recordIDs: contents.fonts.map(\.id), in: contents.manifest.id)
        #expect(FileManager.default.fileExists(atPath: victim.path))
    }

    @Test func linksOutOfTheLibraryAreNotFollowed() async throws {
        let parent = try Fixtures.temporaryDirectory("escape-link")
        defer { Fixtures.remove(parent) }
        let outside = parent.appendingPathComponent("Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let victim = outside.appendingPathComponent("private.ttf")
        try Data("mine".utf8).write(to: victim)
        let (service, contents) = try await library(in: parent) { record, url in
            try FileManager.default.createSymbolicLink(at: url.appendingPathComponent("Fonts/Linked"), withDestinationURL: outside)
            record.relativePath = "Fonts/Linked/private.ttf"
        }
        let record = try #require(contents.fonts.first)
        await #expect(throws: LibraryError.self) { _ = try await service.moveToTrash(recordIDs: [record.id], in: contents.manifest.id) }
        #expect(FileManager.default.fileExists(atPath: victim.path))
    }

    @Test func restoringNeverWritesOutside() async throws {
        let parent = try Fixtures.temporaryDirectory("escape-restore")
        defer { Fixtures.remove(parent) }
        let (service, contents) = try await library(in: parent) { _, _ in }
        let record = try #require(contents.fonts.first)
        let trashed = try await service.moveToTrash(recordIDs: [record.id], in: contents.manifest.id)
        var item = try #require(trashed.trash.first)
        item.record.relativePath = "../planted.ttf"
        await #expect(throws: LibraryError.self) { _ = try await service.restoreFromTrash(item, in: contents.manifest.id) }
        #expect(!FileManager.default.fileExists(atPath: parent.appendingPathComponent("planted.ttf").path))
    }

    @Test func pathRules() {
        for good in ["Fonts/Inter/Inter.ttf", "Fonts/a..b/..c.ttf", "x.ttf"] { #expect(LibraryFormat.isSafeRelativePath(good)) }
        for bad in ["", "/etc/x", "../x", "Fonts/../../x", "Fonts/./x", "Fonts//x", "Fonts/x/", "Fonts/x\0.ttf"] { #expect(!LibraryFormat.isSafeRelativePath(bad)) }
    }

    @Test func longNamesKeepTheirExtensionAndImport() async throws {
        let shortened = LibraryService.shortened(String(repeating: "é", count: 300) + ".ttf")
        #expect(shortened.hasSuffix(".ttf") && shortened.utf8.count <= 200)

        let parent = try Fixtures.temporaryDirectory("long-name")
        defer { Fixtures.remove(parent) }
        // 130 characters used to lose ".ttf"; a long family in Japanese used to exceed 255 bytes.
        let family = String(repeating: "書体", count: 60)
        let font = try Fixtures.makeFont(family: family, in: parent.appendingPathComponent("source"), fileName: String(repeating: "a", count: 130) + ".ttf")
        let service = LibraryService()
        let created = try await service.create(at: parent.appendingPathComponent("Long"), name: "Long")
        let options = ImportOptions(destinationLibrary: created.manifest.id)
        let result = try await service.importFiles(ImportPlanner.plan(await ImportPreparer.prepare([font]), existing: [], options: options), into: created.manifest.id, options: options)
        let record = try #require(result.added.first)
        #expect(record.relativePath.hasSuffix(".ttf"))
        #expect(FileManager.default.fileExists(atPath: created.url.appendingPathComponent(record.relativePath).path))
    }
}

@Suite("Catalog file problems")
struct DatabaseRecoveryTests {
    @Test func damagedFileIsSetAsideWithItsLog() async throws {
        let directory = try Fixtures.temporaryDirectory("db-damaged")
        defer { Fixtures.remove(directory) }
        let url = directory.appendingPathComponent("catalog.sqlite")
        try Data(repeating: 0x5A, count: 8_192).write(to: url)
        try Data("old log".utf8).write(to: URL(fileURLWithPath: url.path + "-wal"))
        let (database, problem) = CatalogDatabase.open(at: url)
        guard case .replacedDamaged(let copy) = problem else { Issue.record("Expected a replacement, got \(String(describing: problem))"); return }
        #expect(FileManager.default.fileExists(atPath: copy.path))
        #expect(try Data(contentsOf: copy) == Data(repeating: 0x5A, count: 8_192))
        try await database.saveTag(Tag(name: "Works"))
        #expect(try await CatalogDatabase(url: url).loadTags().count == 1)
    }

    @Test func otherProblemsLeaveTheFileAlone() async throws {
        let directory = try Fixtures.temporaryDirectory("db-locked")
        let url = directory.appendingPathComponent("catalog.sqlite")
        do {
            let database = try CatalogDatabase(url: url)
            try await database.saveTag(Tag(name: "Precious"))
        }
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        defer { Fixtures.remove(directory) }
        let (temporary, problem) = CatalogDatabase.open(at: url)
        guard case .temporary = problem else { Issue.record("Expected a temporary catalog, got \(String(describing: problem))"); return }
        try await temporary.saveTag(Tag(name: "Session only"))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #expect(try await CatalogDatabase(url: url).loadTags().map(\.name) == ["Precious"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).allSatisfy { !$0.contains("damaged") })
    }
}

/// Answers requests locally; nothing reaches the network.
private final class StubProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, let client else { return }
        func respond(_ status: Int, _ headers: [String: String] = [:]) -> HTTPURLResponse {
            HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        }
        switch url.path {
        case "/leave", "/stay":
            let target = URL(string: url.path == "/leave" ? "https://elsewhere.example/font.ttf" : "https://good.example/ok")!
            client.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: respond(302, ["Location": target.absoluteString]))
        case "/endless":
            client.urlProtocol(self, didReceive: respond(200), cacheStoragePolicy: .notAllowed)
            for _ in 0..<64 { client.urlProtocol(self, didLoad: Data(count: 1_024)) }
        case "/announced":
            client.urlProtocol(self, didReceive: respond(200, ["Content-Length": "999999999"]), cacheStoragePolicy: .notAllowed)
            client.urlProtocolDidFinishLoading(self)
        case "/missing":
            client.urlProtocol(self, didReceive: respond(404), cacheStoragePolicy: .notAllowed)
            client.urlProtocolDidFinishLoading(self)
        default:
            client.urlProtocol(self, didReceive: respond(200), cacheStoragePolicy: .notAllowed)
            client.urlProtocol(self, didLoad: Data("hello ".utf8))
            client.urlProtocol(self, didLoad: Data("world".utf8))
            client.urlProtocolDidFinishLoading(self)
        }
    }
}

@Suite("Download limits", .timeLimit(.minutes(1)))
struct DownloadLimitTests {
    private let client: URLSessionHTTPClient = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return URLSessionHTTPClient(allowedHosts: ["good.example"], maxBytes: 16 * 1_024, session: URLSession(configuration: configuration))
    }()

    private func get(_ path: String) async throws -> String {
        String(decoding: try await client.get(URL(string: "https://good.example\(path)")!).0, as: UTF8.self)
    }

    @Test func normalAnswersAndAllowedRedirectsWork() async throws {
        #expect(try await get("/ok") == "hello world")
        #expect(try await get("/stay") == "hello world")
    }

    @Test func redirectToAnotherHostIsRefused() async {
        let error = await #expect(throws: NetworkError.self) { _ = try await get("/leave") }
        guard case .disallowedHost("elsewhere.example") = error else { Issue.record("Got \(String(describing: error))"); return }
    }

    @Test(arguments: ["/endless", "/announced"]) func oversizedAnswersStopEarly(path: String) async {
        let error = await #expect(throws: NetworkError.self) { _ = try await get(path) }
        guard case .tooLarge = error else { Issue.record("Got \(String(describing: error))"); return }
    }

    @Test func errorStatusIsReported() async {
        let error = await #expect(throws: NetworkError.self) { _ = try await get("/missing") }
        guard case .badStatus(404) = error else { Issue.record("Got \(String(describing: error))"); return }
    }
}

@Suite("Hostile files", .timeLimit(.minutes(1)))
struct HostileFileTests {
    @Test func documentsThatUnpackToTooMuchAreRefused() throws {
        let slide = Data(#"<a:latin typeface="Inter"/>"#.utf8) + Data(count: 1_000)
        let deck = try ZipReader(data: ZipWriter.make((0..<50).map { ("ppt/slides/slide\($0).xml", slide) }))
        #expect(try DocumentFontParser.officeOpenXML(deck, kind: "pptx").map(\.familyName) == ["Inter"])
        #expect(throws: DocumentParseError.self) { _ = try DocumentFontParser.officeOpenXML(deck, kind: "pptx", budget: 10_000) }
        let sketch = try ZipReader(data: ZipWriter.make((0..<50).map { ("pages/\($0).json", slide) }))
        #expect(throws: DocumentParseError.self) { _ = try DocumentFontParser.sketch(sketch, budget: 10_000) }
    }

    /// Damages random bytes, table offsets and lengths of a real font, and random ZIP bytes, then
    /// reads everything Fontwell reads. Passing means nothing trapped or hung.
    @Test func damagedFontsAndArchivesNeverCrash() throws {
        let directory = try Fixtures.temporaryDirectory("fuzz")
        defer { Fixtures.remove(directory) }
        var random = SeededRandom(state: 0x5EED)
        let font = try Data(contentsOf: Fixtures.makeFont(family: Fixtures.uniqueFamily("Fuzz"), in: directory))
        let url = directory.appendingPathComponent("damaged.ttf")
        for round in 0..<150 {
            var data = font
            switch round % 3 {
            case 0: data = data.prefix(Int(random.next() % UInt64(data.count)))
            case 1: for _ in 0..<8 { data[12 + Int(random.next() % 320)] = UInt8(truncatingIfNeeded: random.next()) }
            default: for _ in 0..<64 { data[Int(random.next() % UInt64(data.count))] = UInt8(truncatingIfNeeded: random.next()) }
            }
            try Data(data).write(to: url)
            for face in FontInspector.inspect(url: url).faces { _ = (face.featureTags, face.axes) }
            _ = OpenTypeLayout.featureTags(in: Data(data.dropFirst(Int(random.next() % 64)).prefix(4_096)))
            _ = OS2Info.parse(Data(data.dropFirst(Int(random.next() % 64)).prefix(100)))
        }
        let archive = ZipWriter.make([("word/fontTable.xml", Data(#"<w:font w:name="A"/>"#.utf8)), ("word/document.xml", Data(count: 200))])
        for _ in 0..<5_000 {
            var data = archive
            for _ in 0..<3 { data[Int(random.next() % UInt64(data.count))] = UInt8(truncatingIfNeeded: random.next()) }
            guard let zip = try? ZipReader(data: data) else { continue }
            for entry in zip.entries { _ = try? zip.extract(entry) }
        }
    }

    @Test func excludedFoldersMatchWholeNames() throws {
        let parent = try Fixtures.temporaryDirectory("excluded")
        defer { Fixtures.remove(parent) }
        let inside = try Fixtures.makeFont(family: Fixtures.uniqueFamily("In"), in: parent.appendingPathComponent("Fonts"))
        let beside = try Fixtures.makeFont(family: Fixtures.uniqueFamily("Out"), in: parent.appendingPathComponent("Fonts Old"))
        let found = Set(FontDiscovery.discoverInstalled(excludedPrefixes: [parent.appendingPathComponent("Fonts").path], available: [inside, beside]).map(\.url.path))
        #expect(found.contains(beside.path) && !found.contains(inside.path))
    }
}

struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 29)
    }
}

@Suite("Watcher lifetime", .timeLimit(.minutes(1)))
struct WatcherLifetimeTests {
    /// Releases watchers while events for them are still arriving.
    @Test func releasingDuringEventsIsSafe() async throws {
        let directory = try Fixtures.temporaryDirectory("watch-release")
        defer { Fixtures.remove(directory) }
        for round in 0..<60 {
            var watcher: FileSystemWatcher? = FileSystemWatcher(paths: [directory.path], latency: 0.001, debounce: 0.001) { _ in }
            watcher?.start()
            for index in 0..<20 { try Data("x".utf8).write(to: directory.appendingPathComponent("\(round)-\(index)")) }
            try await Task.sleep(for: .milliseconds(5))
            watcher = nil
        }
    }
}
