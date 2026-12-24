import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import Fontwell

@Suite("Missing fonts and connectors")
struct MissingFontTests {
    func catalog(_ faces: [FontFace]) -> CatalogSnapshot { CatalogSnapshot(version: 1, faces: faces, issueFiles: []) }

    @Test func exactPostScriptMatchIsUniqueAndChosen() {
        let bold = Fixtures.face(family: "Corpo", style: "Bold", weight: 700, location: .library(UUID()))
        let regular = Fixtures.face(family: "Corpo", location: .library(UUID()))
        let request = MissingFontRequest(postScriptName: "Corpo-Bold", familyName: nil, styleName: nil, sourceApp: "Test")
        let result = MissingFontResolver.resolve([request], catalog: catalog([bold, regular]), activation: ActivationSnapshot())
        #expect(result.first?.state == .uniqueExact)
        #expect(result.first?.chosen == bold.id)
        #expect(result.first?.candidates.first?.quality == .exactPostScript)
    }

    @Test func alternativesAreNeverSilentlySubstituted() {
        let regular = Fixtures.face(family: "Corpo", location: .folder(UUID()))
        let request = MissingFontRequest(postScriptName: "Corpo-Black", familyName: "Corpo", styleName: "Black", sourceApp: "Test")
        let resolution = MissingFontResolver.resolve([request], catalog: catalog([regular]), activation: ActivationSnapshot()).first
        #expect(resolution?.state == .alternativesOnly)
        #expect(resolution?.chosen == nil)
        #expect(resolution?.candidates.first?.quality == .alternative)
        let silent = MissingFontResolver.silentActivations([resolution!])
        #expect(silent.activate.isEmpty)
        #expect(silent.needsAttention.count == 1)
    }

    @Test func differentBinariesAreAmbiguousIdenticalCopiesAreNot() {
        let v1 = Fixtures.face(family: "Twin", location: .library(UUID()), version: "1.0", fingerprint: "one")
        let v2 = Fixtures.face(family: "Twin", location: .folder(UUID()), version: "2.0", fingerprint: "two")
        let request = MissingFontRequest(postScriptName: "Twin-Regular", familyName: nil, styleName: nil, sourceApp: "Test")
        #expect(MissingFontResolver.resolve([request], catalog: catalog([v1, v2]), activation: ActivationSnapshot()).first?.state == .ambiguous)
        let copy = Fixtures.face(family: "Twin", location: .folder(UUID()), version: "1.0", fingerprint: "one")
        #expect(MissingFontResolver.resolve([request], catalog: catalog([v1, copy]), activation: ActivationSnapshot()).first?.state == .uniqueExact)
    }

    @Test func familyStyleMatchingDoesNotCollapseStyles() {
        let light = Fixtures.face(family: "Nimbus", style: "Light", weight: 300)
        let semibold = Fixtures.face(family: "Nimbus", style: "SemiBold", weight: 600)
        let request = MissingFontRequest(postScriptName: nil, familyName: "nimbus", styleName: "Semibold", sourceApp: "Figma")
        let resolution = MissingFontResolver.resolve([request], catalog: catalog([light, semibold]), activation: ActivationSnapshot()).first
        #expect(resolution?.chosen == semibold.id)
        #expect(resolution?.candidates.first { $0.faceID == light.id }?.quality == .alternative)
    }

    @Test func availableAndNotFoundStates() {
        var activation = ActivationSnapshot()
        activation.availablePostScriptNames = ["Helvetica"]
        let requests = [
            MissingFontRequest(postScriptName: "Helvetica", familyName: nil, styleName: nil, sourceApp: "T"),
            MissingFontRequest(postScriptName: "Nowhere-Regular", familyName: nil, styleName: nil, sourceApp: "T"),
            MissingFontRequest(postScriptName: "Nowhere-Regular", familyName: nil, styleName: nil, sourceApp: "T"),
        ]
        let result = MissingFontResolver.resolve(requests, catalog: catalog([]), activation: activation)
        #expect(result.count == 2) // de-duplicated
        #expect(result[0].state == .alreadyAvailable)
        #expect(result[1].state == .notFound)
    }

    @Test func webFontsAreListedButNotActivatable() {
        let web = Fixtures.face(family: "Webby", format: .woff2)
        let request = MissingFontRequest(postScriptName: "Webby-Regular", familyName: nil, styleName: nil, sourceApp: "T")
        let resolution = MissingFontResolver.resolve([request], catalog: catalog([web]), activation: ActivationSnapshot()).first
        #expect(resolution?.candidates.first?.canActivate == false)
        #expect(resolution?.chosen == nil)
    }

    @Test func rememberedMappingsApply() {
        let target = Fixtures.face(family: "Chosen")
        let mapping = RememberedMapping(app: "Figma", document: "Deck", requestedName: "Legacy-Regular", reference: FaceReference(face: target))
        let request = MissingFontRequest(postScriptName: "Legacy-Regular", familyName: nil, styleName: nil, sourceApp: "Figma", document: "Deck")
        let resolution = MissingFontResolver.resolve([request], catalog: catalog([target]), activation: ActivationSnapshot(), remembered: [mapping]).first
        #expect(resolution?.chosen == target.id)
    }

    // MARK: Connector URLs

    func url(_ fonts: [[String: String]], app: String = "Figma", extra: String = "") -> URL {
        let data = try! JSONSerialization.data(withJSONObject: fonts)
        return URL(string: "fontwell://missing-fonts?app=\(app)&document=Deck&fonts=\(ConnectorURLParser.base64URLEncode(data))\(extra)")!
    }

    @Test func parsesValidMissingFontRequest() throws {
        let request = try ConnectorURLParser.parse(url([["family": "Inter", "style": "Bold"], ["postscript": "Roboto-Regular"]]))
        guard case .missingFonts(let app, let document, let requests) = request else { Issue.record("wrong kind"); return }
        #expect(app == "Figma")
        #expect(document == "Deck")
        #expect(requests.count == 2)
        #expect(requests[0].familyName == "Inter")
        #expect(requests[0].styleName == "Bold")
        #expect(requests[1].postScriptName == "Roboto-Regular")
        #expect(try ConnectorURLParser.parse(URL(string: "fontwell://show?ps=Helvetica")!) == .show(postScriptName: "Helvetica"))
    }

    @Test func rejectsMalformedAndOversizedRequests() {
        #expect(throws: ConnectorURLError.wrongScheme) { try ConnectorURLParser.parse(URL(string: "https://example.com")!) }
        #expect(throws: ConnectorURLError.unknownAction) { try ConnectorURLParser.parse(URL(string: "fontwell://activate-everything")!) }
        #expect(throws: ConnectorURLError.malformedPayload) { try ConnectorURLParser.parse(URL(string: "fontwell://missing-fonts?app=Figma&fonts=%%%")!) }
        #expect(throws: ConnectorURLError.malformedPayload) { try ConnectorURLParser.parse(URL(string: "fontwell://missing-fonts?app=Figma")!) }
        #expect(throws: ConnectorURLError.invalidValue("app")) { try ConnectorURLParser.parse(self.url([["family": "A"]], app: "")) }
        #expect(throws: ConnectorURLError.invalidValue("family")) { try ConnectorURLParser.parse(self.url([["family": "Bad\u{0007}Name"]])) }
        #expect(throws: ConnectorURLError.invalidValue("family")) { try ConnectorURLParser.parse(self.url([["family": String(repeating: "x", count: 300)]])) }
        #expect(throws: ConnectorURLError.invalidValue("font")) { try ConnectorURLParser.parse(self.url([["style": "Bold"]])) }
        #expect(throws: ConnectorURLError.tooManyFonts) { try ConnectorURLParser.parse(self.url(Array(repeating: ["family": "A"], count: 501))) }
        let huge = "fontwell://missing-fonts?app=F&fonts=" + String(repeating: "A", count: 100_000)
        #expect(throws: ConnectorURLError.payloadTooLarge) { try ConnectorURLParser.parse(URL(string: huge)!) }
    }
}

@Suite("Document parsers")
struct DocumentParserTests {
    @Test func rtfFontTable() {
        let rtf = "{\\rtf1\\ansi{\\fonttbl\\f0\\fswiss\\fcharset0 Helvetica-Bold;\\f1\\froman\\fcharset0 Times New Roman;}\\f0 Hello}"
        let fonts = DocumentFontParser.rtf(Data(rtf.utf8))
        #expect(fonts.count == 2)
        #expect(fonts[0].postScriptName == "Helvetica-Bold")
        #expect(fonts[1].familyName == "Times New Roman")
    }

    @Test func officeOpenXMLFamilies() throws {
        let directory = try Fixtures.temporaryDirectory("docx")
        defer { Fixtures.remove(directory) }
        let fontTable = #"<w:fonts><w:font w:name="Brandon Grotesque"/><w:font w:name="Calibri"/></w:fonts>"#
        let document = #"<w:document><w:r><w:rPr><w:rFonts w:ascii="Freight Text" w:hAnsi="Freight Text"/></w:rPr></w:r><a:latin typeface="+mn-lt"/></w:document>"#
        let url = directory.appendingPathComponent("test.docx")
        try ZipWriter.make([("word/fontTable.xml", Data(fontTable.utf8)), ("word/document.xml", Data(document.utf8))]).write(to: url)
        let names = try DocumentFontParser.fonts(in: url).compactMap(\.familyName)
        #expect(Set(names) == ["Brandon Grotesque", "Calibri", "Freight Text"])

        let pptx = directory.appendingPathComponent("deck.pptx")
        try ZipWriter.make([("ppt/slides/slide1.xml", Data(#"<a:latin typeface="Graphik"/><a:latin typeface="+mj-lt"/>"#.utf8))]).write(to: pptx)
        #expect(try DocumentFontParser.fonts(in: pptx).compactMap(\.familyName) == ["Graphik"])
        let xlsx = directory.appendingPathComponent("book.xlsx")
        try ZipWriter.make([("xl/styles.xml", Data(#"<font><name val="Aptos Narrow"/></font>"#.utf8))]).write(to: xlsx)
        #expect(try DocumentFontParser.fonts(in: xlsx).compactMap(\.familyName) == ["Aptos Narrow"])
    }

    @Test func idmlAndSketch() throws {
        let directory = try Fixtures.temporaryDirectory("idml")
        defer { Fixtures.remove(directory) }
        let fontsXML = #"<FontFamily><Font Self="x" FontFamily="Minion Pro" Name="Minion Pro Bold" PostScriptName="MinionPro-Bold" FontStyleName="Bold" Status="NotAvailable"/></FontFamily>"#
        let idml = directory.appendingPathComponent("doc.idml")
        try ZipWriter.make([("Resources/Fonts.xml", Data(fontsXML.utf8))]).write(to: idml)
        let idmlFonts = try DocumentFontParser.fonts(in: idml)
        #expect(idmlFonts.first?.postScriptName == "MinionPro-Bold")
        #expect(idmlFonts.first?.styleName == "Bold")
        let page = #"{"layers":[{"attributedString":{"attributes":[{"attributes":{"MSAttributedStringFontAttribute":{"attributes":{"name":"Inter-SemiBold","size":14}}}}]}}]}"#
        let sketch = directory.appendingPathComponent("file.sketch")
        try ZipWriter.make([("pages/abc.json", Data(page.utf8))]).write(to: sketch)
        #expect(try DocumentFontParser.fonts(in: sketch).first?.postScriptName == "Inter-SemiBold")
    }

    @Test func pdfFontsAndEmbedding() throws {
        let directory = try Fixtures.temporaryDirectory("pdf")
        defer { Fixtures.remove(directory) }
        let url = directory.appendingPathComponent("doc.pdf")
        var box = CGRect(x: 0, y: 0, width: 200, height: 100)
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        let font = CTFontCreateWithName("Georgia" as CFString, 18, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Hello", attributes: [.init(kCTFontAttributeName as String): font]))
        context.textPosition = CGPoint(x: 10, y: 40)
        CTLineDraw(line, context)
        context.endPDFPage()
        context.closePDF()
        let fonts = try DocumentFontParser.fonts(in: url)
        #expect(fonts.contains { $0.postScriptName == "Georgia" })
        #expect(fonts.allSatisfy { $0.isEmbedded }) // Quartz embeds subsets
        #expect(DocumentFontParser.stripSubsetPrefix("ABCDEF+Helvetica-Bold") == "Helvetica-Bold")
        #expect(DocumentFontParser.stripSubsetPrefix("Helvetica") == "Helvetica")
    }

    @Test func cssAndSVG() {
        let css = "body { font-family: 'Söhne', \"Helvetica Neue\", sans-serif; } h1{font-family:Tiempos Headline!important}"
        let names = Set(DocumentFontParser.css(css).compactMap(\.familyName))
        #expect(names == ["Söhne", "Helvetica Neue", "Tiempos Headline"])
        let svg = #"<text font-family="Recoleta, serif">Hi</text>"#
        #expect(DocumentFontParser.css(svg).compactMap(\.familyName) == ["Recoleta"])
    }

    @Test func extendScriptOutputParsing() {
        let output = "Brochure.indd\nMinionPro-Regular\tMinion Pro\tRegular\tinstalled\nFuturaPT-Bold\tFutura PT\tBold\tmissing\n"
        let parsed = ExtendScriptAdapter.parseScanOutput(output)
        #expect(parsed.document == "Brochure.indd")
        #expect(parsed.references.count == 1)
        #expect(parsed.references[0].postScriptName == "FuturaPT-Bold")
    }

    @Test func zipReaderRejectsGarbage() {
        #expect(throws: (any Error).self) { _ = try ZipReader(data: Data(repeating: 1, count: 100)) }
    }

    @Test func integrationCatalogIsHonest() {
        let descriptors = IntegrationCatalog.descriptors()
        let affinity = descriptors.first { $0.id == "affinity" }
        #expect(affinity?.verification == .connectorRequired)
        #expect(affinity?.capabilities.isEmpty == true)
        // Every non-descriptor-only adapter declares a mechanism and limitations.
        #expect(descriptors.allSatisfy { !$0.mechanism.isEmpty && !$0.limitations.isEmpty })
        // Only integrations exercised on a Mac may claim "verified".
        let verified = Set(descriptors.filter { $0.verification == .verified }.map(\.id))
        #expect(verified == ["documents"])
    }
}

@Suite("Cloud sources")
struct CloudSourceTests {
    static let metadata = Data(#")]}'{"familyMetadataList":[{"family":"Test Sans","category":"Sans Serif","subsets":["latin"],"fonts":{"400":{},"700":{}},"axes":[{"tag":"wght","min":100,"max":900}],"designers":["A. Designer"],"lastModified":"2026-01-01","dateAdded":"2020-01-01","popularity":3,"isNoto":false,"somethingNew":true}]}"#.utf8)

    @Test func parsesMetadataAndCachesCatalog() async throws {
        let root = try Fixtures.temporaryDirectory("google")
        defer { Fixtures.remove(root) }
        let client = MockHTTPClient()
        client.responses["https://fonts.google.com/metadata/fonts"] = Self.metadata
        let service = GoogleFontsService(root: root, client: client)
        #expect(await service.cachedCatalog() == nil)
        let cache = try await service.refreshCatalog()
        #expect(cache.families.count == 1)
        let family = try #require(cache.families.first)
        #expect(family.family == "Test Sans")
        #expect(family.styles == ["400", "700"])
        #expect(family.isVariable)
        #expect(family.fontCategory == .sansSerif)
        #expect(await service.cachedCatalog()?.families.count == 1) // works offline afterwards
    }

    @Test func downloadVerifiesFontsAndRejectsBadData() async throws {
        let root = try Fixtures.temporaryDirectory("google-dl")
        let fontsDirectory = try Fixtures.temporaryDirectory("google-font")
        defer { Fixtures.remove(root); Fixtures.remove(fontsDirectory) }
        let fontURL = try Fixtures.makeFont(family: Fixtures.uniqueFamily("Google"), in: fontsDirectory)
        let client = MockHTTPClient()
        let manifest = #")]}'{"zipName":"x.zip","manifest":{"files":[{"filename":"OFL.txt","contents":"SIL Open Font License"}],"fileRefs":[{"filename":"TestSans-Regular.ttf","url":"https://fonts.gstatic.com/s/testsans/a.ttf"}]}}"#
        client.responses["https://fonts.google.com/download/list"] = Data(manifest.utf8)
        client.responses["https://fonts.gstatic.com/s/testsans/a.ttf"] = try Data(contentsOf: fontURL)
        let service = GoogleFontsService(root: root, client: client)
        let files = try await service.download("Test Sans")
        #expect(files.count == 1)
        #expect(FileManager.default.fileExists(atPath: files[0].path))
        #expect(FileManager.default.fileExists(atPath: files[0].deletingLastPathComponent().appendingPathComponent("OFL.txt").path))
        #expect(await service.isDownloaded("Test Sans"))

        client.responses["https://fonts.gstatic.com/s/testsans/a.ttf"] = Data("<html>not a font</html>".utf8)
        await #expect(throws: NetworkError.self) { _ = try await service.download("Test Sans") }
        #expect(await service.isDownloaded("Test Sans")) // previous good copy kept
    }

    @Test func previewCSSParsingAcceptsOnlyGstatic() {
        #expect(GoogleFontsService.firstFontURL(inCSS: "src: url(https://fonts.gstatic.com/l/font?kit=abc) format('truetype');")?.host == "fonts.gstatic.com")
        #expect(GoogleFontsService.firstFontURL(inCSS: "src: url(https://evil.example/font.ttf)") == nil)
        #expect(GoogleFontsService.stripXSSIPrefix(Data(")]}'{}".utf8)) == Data("{}".utf8))
    }

    @Test func httpClientRefusesUnexpectedHosts() async {
        let client = URLSessionHTTPClient(allowedHosts: ["fonts.google.com"])
        await #expect(throws: NetworkError.self) { _ = try await client.get(URL(string: "https://example.com/x")!, headers: [:]) }
        await #expect(throws: NetworkError.self) { _ = try await client.get(URL(string: "http://fonts.google.com/x")!, headers: [:]) }
    }

    @Test func adobeDiscoveryFromFixtureHome() throws {
        let home = try Fixtures.temporaryDirectory("adobe-home")
        defer { Fixtures.remove(home) }
        var discovery = AdobeFontsDiscovery()
        discovery.home = home
        #expect(discovery.discover().status == .creativeCloudNotFound)
        try FileManager.default.createDirectory(at: discovery.coreSyncRoot, withIntermediateDirectories: true)
        #expect(discovery.discover().status == .syncFolderMissing)
        try FileManager.default.createDirectory(at: discovery.fontsDirectory, withIntermediateDirectories: true)
        #expect(discovery.discover().status == .noFonts)
        try Fixtures.makeFont(family: Fixtures.uniqueFamily("Adobe"), in: discovery.fontsDirectory, fileName: ".28374.otf")
        let result = discovery.discover()
        #expect(result.status == .ready(count: 1))
        #expect(result.files.first?.location == .adobe)
        let xml = "<typekitSyncState><fonts><font><id>28374</id><properties><fullName>Acumin Pro Bold</fullName></properties></font></fonts></typekitSyncState>"
        #expect(AdobeFontsDiscovery.parseEntitlements(Data(xml.utf8))["28374"] == "Acumin Pro Bold")
    }

    @Test func iconNameIndexes() {
        let codepoints = Data("home e88a\nsearch e8b6\nhome e9ba\n".utf8)
        let names = IconFontService.parseNames(codepoints, format: .codepoints)
        #expect(names[String(0xE88A)] == "home")
        #expect(names[String(0xE8B6)] == "search")
        let lucide = Data(#"{"a-arrow-down":{"encodedCode":"\\e585"}}"#.utf8)
        #expect(IconFontService.parseNames(lucide, format: .lucideInfoJSON)[String(0xE585)] == "a-arrow-down")
    }

    @Test func iconGlyphEnumerationAndSVGForSystemSymbolFont() async throws {
        let root = try Fixtures.temporaryDirectory("icons")
        defer { Fixtures.remove(root) }
        let service = IconFontService(root: root, client: MockHTTPClient())
        let collection = IconCollection(id: "zapf", name: "Zapf Dingbats", origin: .catalog(UUID()), fileURL: URL(fileURLWithPath: "/System/Library/Fonts/ZapfDingbats.ttf"), faceIndex: 0, license: "Apple", attribution: "Apple", sourceURL: nil)
        let glyphs = await service.glyphs(for: collection)
        #expect(glyphs.count > 100)
        let font = try #require(FontRenderCache.shared.font(fileURL: collection.fileURL, faceIndex: 0, size: 96))
        let scissors = try #require(glyphs.first { $0.scalar == 0x2701 })
        let svg = try #require(GlyphRenderer.svgDocument(font: font, glyph: scissors.glyph))
        #expect(svg.contains("<path"))
        #expect(glyphs.allSatisfy { !$0.searchText.isEmpty })
    }

    @MainActor
    @Test func iconDragProvidesSVGPDFAndText() throws {
        let collection = IconCollection(id: "zapf", name: "Zapf", origin: .catalog(UUID()), fileURL: URL(fileURLWithPath: "/System/Library/Fonts/ZapfDingbats.ttf"), faceIndex: 0, license: "", attribution: "", sourceURL: nil)
        let font = try #require(FontRenderCache.shared.font(fileURL: collection.fileURL, faceIndex: 0, size: 32))
        let glyph = try #require(GlyphRenderer.glyph(for: Unicode.Scalar(0x2701)!, in: font))
        let icon = IconGlyph(glyph: glyph, scalar: 0x2701, name: "scissors", searchText: "scissors")
        let provider = IconPasteboard.itemProvider(collection: collection, glyph: icon)
        #expect(provider.hasItemConformingToTypeIdentifier("public.svg-image"))
        #expect(provider.hasItemConformingToTypeIdentifier("com.adobe.pdf"))
        #expect(provider.hasItemConformingToTypeIdentifier("public.utf8-plain-text") || provider.hasItemConformingToTypeIdentifier("public.plain-text"))
    }
}

@Suite("Settings and persistence")
struct SettingsTests {
    @Test func shortcutsPersist() {
        let shortcut = KeyShortcut(keyCode: 3, modifiers: 256 | 2048, characters: "f")
        KeyShortcut.save(shortcut, "test.shortcut")
        #expect(KeyShortcut.load("test.shortcut") == shortcut)
        #expect(shortcut.displayString == "⌥⌘F")
        KeyShortcut.save(nil, "test.shortcut")
        #expect(KeyShortcut.load("test.shortcut") == nil)
    }

    @MainActor
    @Test func customPresetsPersistAcrossInstances() {
        UserDefaults.fontwell.removeObject(forKey: SettingsKey.customPresets)
        let store = PreviewPresetStore()
        let preset = store.add(name: "Brand line", text: "Every font, ready when needed.")
        var edited = preset
        edited.name = "Brand"
        store.update(edited)
        let reloaded = PreviewPresetStore()
        #expect(reloaded.customPresets.map(\.name) == ["Brand"])
        #expect(reloaded.allPresets.count == PreviewPreset.builtIns.count + 1)
        reloaded.delete(preset.id)
        #expect(PreviewPresetStore().customPresets.isEmpty)
    }

    @Test func quickFiltersAndSidebarItemsAreCodable() throws {
        var filters = QuickFilters()
        filters.categories = [.serif]
        filters.weightRange = 300...700
        filters.activation = [.inactive]
        let data = try JSONEncoder().encode(filters)
        #expect(try JSONDecoder().decode(QuickFilters.self, from: data) == filters)
        let item = SidebarItem.folder(UUID(), subpath: "A/B")
        #expect(try JSONDecoder().decode(SidebarItem.self, from: JSONEncoder().encode(item)) == item)
        #expect(FontLocation(storageKey: FontLocation.library(UUID()).storageKey) != .external)
    }

    @Test func activationJournalRoundTrip() throws {
        var journal = ActivationJournal(pid: 1, cleanShutdown: false)
        journal.records["/x.ttf"] = ActivationRecord(path: "/x.ttf", postScriptNames: ["X"], owners: [.manual, .appSet(UUID()), .missingFont(app: "Word", document: "a")], registeredAt: Date())
        let data = try AtomicFile.encoder.encode(journal)
        let decoded = try AtomicFile.decoder.decode(ActivationJournal.self, from: data)
        #expect(decoded.records["/x.ttf"]?.owners.count == 3)
    }
}

@Suite("Performance")
struct PerformanceTests {
    /// Thresholds are deliberately generous (Debug build, any Apple silicon Mac); they catch
    /// accidental quadratic behaviour rather than micro-regressions. See README › Performance.
    func measure(_ faces: Int, snapshotLimit: Double, queryLimit: Double) throws {
        let catalog = Fixtures.syntheticCatalog(count: faces)
        let clock = ContinuousClock()
        var snapshot: CatalogSnapshot!
        let build = clock.measure { snapshot = CatalogSnapshot(version: 1, faces: catalog, issueFiles: []) }
        let context = QueryContext(catalog: snapshot, organization: OrganizationSnapshot(), activation: ActivationSnapshot())
        var query = BrowserQuery()
        let all = try clock.measure { _ = try QueryEngine.run(query, in: context) }
        query.search = SearchQuery("grotesk bold")
        var result = QueryResult.empty
        let search = try clock.measure { result = try QueryEngine.run(query, in: context) }
        query.search = SearchQuery("")
        query.filters.categories = [.serif]
        query.filters.weightRange = 300...700
        query.sort = SortDescriptor(key: .styles, ascending: true)
        let filtered = try clock.measure { _ = try QueryEngine.run(query, in: context) }
        #expect(result.faceCount > 0)
        print("[perf] \(faces) faces — snapshot \(build), all \(all), search \(search), filter+sort \(filtered)")
        #expect(build < .seconds(snapshotLimit))
        #expect(all < .seconds(queryLimit))
        #expect(search < .seconds(queryLimit))
        #expect(filtered < .seconds(queryLimit))
    }

    /// Tag filters, set sorting and "Activate entire family" on a large, well-organized catalog.
    @Test @MainActor func organizedCatalog() async throws {
        let faces = Fixtures.syntheticCatalog(count: 10_000)
        var organization = OrganizationSnapshot()
        let top = Tag(name: "Top")
        let children = (0..<150).map { Tag(name: "Child \($0)", parentID: top.id) }
        organization.tags = Dictionary(uniqueKeysWithValues: ([top] + children).map { ($0.id, $0) })
        for (index, face) in faces.enumerated() where index % 3 == 0 { organization.tagAssignments[face.metadataKey] = [children[index % 150].id] }
        let library = UUID()
        for number in 0..<60 {
            let members = (0..<200).map { FaceReference(face: faces[(number * 137 + $0 * 7) % faces.count]) }
            let set = FontSet(libraryID: library, name: "Set \(number)", parentID: nil, sortIndex: number, members: members)
            organization.sets[set.id] = set
        }
        let context = QueryContext(catalog: CatalogSnapshot(version: 1, faces: faces, issueFiles: []), organization: organization, activation: ActivationSnapshot())
        let clock = ContinuousClock()
        var byTag = BrowserQuery()
        byTag.filters.tagIDs = [top.id]
        var tagged = QueryResult.empty
        let tagTime = try clock.measure { tagged = try QueryEngine.run(byTag, in: context) }
        #expect(tagged.faceCount == 3_334)
        var bySets = BrowserQuery()
        bySets.sort = SortDescriptor(key: .sets, ascending: true)
        var sorted = QueryResult.empty
        let setTime = try clock.measure { sorted = try QueryEngine.run(bySets, in: context) }
        let counts = sorted.families.map { family in
            let names = Set(family.faceIDs.compactMap { context.catalog.face($0)?.postScriptName })
            return organization.sets.values.filter { $0.members.contains { names.contains($0.postScriptName) } }.count
        }
        #expect(counts == counts.sorted(by: >))

        let directory = try Fixtures.temporaryDirectory("family-members")
        defer { Fixtures.remove(directory) }
        let store = CatalogStore(database: try CatalogDatabase(url: directory.appendingPathComponent("db.sqlite")))
        var delta = IndexDelta()
        for face in faces {
            delta.files.append(FontFile(id: face.fileID, url: face.fileURL, location: face.location, format: face.format, size: 1, modified: Date(), sha256: nil, faceCount: 1, issue: nil))
            delta.faces[face.fileID] = [face]
        }
        store.apply(delta)
        var members: [FontFace] = []
        let familyTime = clock.measure { members = store.familyMembers(of: (0..<400).map { faces[$0 * 8] }) }
        #expect(members.count == 3_200)
        print("[perf] organized 10000 faces: tag filter \(tagTime), sort by sets \(setTime), 400 families \(familyTime)")
        #expect(tagTime < .seconds(1.5))
        #expect(setTime < .seconds(1.5))
        #expect(familyTime < .seconds(1))
    }

    @Test func tenThousandFaces() throws { try measure(10_000, snapshotLimit: 3, queryLimit: 1.5) }
    @Test func fiftyThousandFaces() throws { try measure(50_000, snapshotLimit: 12, queryLimit: 6) }
}
