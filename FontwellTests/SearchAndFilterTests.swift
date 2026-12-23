import Foundation
import Testing
@testable import Fontwell

@Suite("Search, filters, smart filters and sorting")
struct SearchAndFilterTests {
    func context(_ faces: [FontFace], organization: OrganizationSnapshot = OrganizationSnapshot(), activation: ActivationSnapshot = ActivationSnapshot()) -> QueryContext {
        QueryContext(catalog: CatalogSnapshot(version: 1, faces: faces, issueFiles: []), organization: organization, activation: activation)
    }

    @Test func parsesQuotedPhrasesFieldsAndNegation() {
        let query = SearchQuery("\"Bold Italic\" designer:Frutiger -mono #brand cat:serif  plain")
        #expect(query.terms.count == 6)
        #expect(query.terms[5] == .init(field: .any, value: "plain", negated: false))
        #expect(query.terms[0] == .init(field: .any, value: "bold italic", negated: false))
        #expect(query.terms[1] == .init(field: .designer, value: "frutiger", negated: false))
        #expect(query.terms[2] == .init(field: .any, value: "mono", negated: true))
        #expect(query.terms[3] == .init(field: .tag, value: "brand", negated: false))
        #expect(query.terms[4] == .init(field: .category, value: "serif", negated: false))
        #expect(SearchQuery("   ").isEmpty)
        #expect(SearchQuery("Café").terms.first?.value == "cafe")
        #expect(SearchQuery("unknown:thing").terms.first?.field == .any)
    }

    @Test func searchMatchesNamesDesignersAndExcludes() throws {
        let faces = [
            Fixtures.face(family: "Aurora Sans", designer: "Ada"),
            Fixtures.face(family: "Aurora Mono", category: .monospace),
            Fixtures.face(family: "Borealis Serif", category: .serif, designer: "Ada"),
        ]
        let ctx = context(faces)
        var query = BrowserQuery()
        query.search = SearchQuery("aurora -mono")
        #expect(try QueryEngine.run(query, in: ctx).families.map(\.name) == ["Aurora Sans"])
        query.search = SearchQuery("designer:ada")
        #expect(Set(try QueryEngine.run(query, in: ctx).families.map(\.name)) == ["Aurora Sans", "Borealis Serif"])
        query.search = SearchQuery("cat:serif")
        #expect(try QueryEngine.run(query, in: ctx).families.map(\.name) == ["Borealis Serif"])
    }

    @Test func searchFindsTagsAndSets() throws {
        let face = Fixtures.face(family: "Tagged Grotesk")
        let tag = Tag(name: "Brand")
        var org = OrganizationSnapshot()
        org.tags = [tag.id: tag]
        org.tagAssignments = [face.metadataKey: [tag.id]]
        let set = FontSet(libraryID: UUID(), name: "Campaign 2026", members: [FaceReference(face: face)])
        org.sets = [set.id: set]
        let ctx = context([face, Fixtures.face(family: "Other")], organization: org)
        var query = BrowserQuery()
        query.search = SearchQuery("#brand")
        #expect(try QueryEngine.run(query, in: ctx).faceCount == 1)
        query.search = SearchQuery("campaign")
        #expect(try QueryEngine.run(query, in: ctx).faceCount == 1)
        query.search = SearchQuery("set:campaign")
        #expect(try QueryEngine.run(query, in: ctx).faceCount == 1)
    }

    @Test func quickFiltersCombine() throws {
        let faces = [
            Fixtures.face(family: "Light Sans", weight: 300),
            Fixtures.face(family: "Bold Sans", style: "Bold", weight: 700),
            Fixtures.face(family: "Italic Serif", style: "Italic", italic: true, category: .serif),
            Fixtures.face(family: "Var Sans", variable: true),
            Fixtures.face(family: "Greek Sans", scripts: ["Latin", "Greek"]),
        ]
        let ctx = context(faces)
        var query = BrowserQuery()
        query.filters.weightRange = 600...900
        #expect(try QueryEngine.run(query, in: ctx).families.map(\.name) == ["Bold Sans"])
        query.filters = QuickFilters()
        query.filters.italic = .italic
        #expect(try QueryEngine.run(query, in: ctx).families.map(\.name) == ["Italic Serif"])
        query.filters = QuickFilters()
        query.filters.variableOnly = true
        #expect(try QueryEngine.run(query, in: ctx).families.map(\.name) == ["Var Sans"])
        query.filters = QuickFilters()
        query.filters.scripts = ["Greek"]
        #expect(try QueryEngine.run(query, in: ctx).families.map(\.name) == ["Greek Sans"])
        query.filters = QuickFilters()
        query.filters.categories = [.serif]
        #expect(try QueryEngine.run(query, in: ctx).families.map(\.name) == ["Italic Serif"])
        #expect(query.filters.activeCount == 1)
    }

    @Test func categoryOverridesWin() throws {
        let face = Fixtures.face(family: "Misfiled", category: .display)
        var org = OrganizationSnapshot()
        org.categoryOverrides = [face.metadataKey: .slabSerif]
        var query = BrowserQuery()
        query.filters.categories = [.slabSerif]
        #expect(try QueryEngine.run(query, in: context([face], organization: org)).faceCount == 1)
    }

    @Test func nestedSmartFilterGroups() throws {
        // (category is serif) AND (weight > 600 OR italic)
        let faces = [
            Fixtures.face(family: "A Serif", style: "Bold", weight: 700, category: .serif),
            Fixtures.face(family: "B Serif", style: "Italic", italic: true, category: .serif),
            Fixtures.face(family: "C Serif", category: .serif),
            Fixtures.face(family: "D Sans", style: "Bold", weight: 700, category: .sansSerif),
        ]
        let inner = FilterGroup(match: .any, children: [
            .rule(FilterRule(field: .weight, op: .greaterThan, value: "600")),
            .rule(FilterRule(field: .italic, op: .isTrue)),
        ])
        let filter = SmartFilter(name: "Emphatic serifs", root: FilterGroup(match: .all, children: [
            .rule(FilterRule(field: .category, op: .is, value: FontCategory.serif.rawValue)),
            .group(inner),
        ]))
        var org = OrganizationSnapshot()
        org.smartFilters = [filter.id: filter]
        let result = try QueryEngine.run(BrowserQuery(scope: .smartFilter(filter.id)), in: context(faces, organization: org))
        #expect(Set(result.families.map(\.name)) == ["A Serif", "B Serif"])
    }

    @Test func smartFilterDateAndTextOperators() throws {
        let old = Fixtures.face(family: "Old Face", dateAdded: Date().addingTimeInterval(-90 * 86_400))
        let new = Fixtures.face(family: "New Face")
        let rule = FilterRule(field: .dateAdded, op: .inLastDays, value: "30")
        let filter = SmartFilter(name: "Recent", root: FilterGroup(children: [.rule(rule), .rule(FilterRule(field: .family, op: .beginsWith, value: "new"))]))
        var org = OrganizationSnapshot()
        org.smartFilters = [filter.id: filter]
        let result = try QueryEngine.run(BrowserQuery(scope: .smartFilter(filter.id)), in: context([old, new], organization: org))
        #expect(result.families.map(\.name) == ["New Face"])
        #expect(QueryEngine.compareText("hello", .endsWith, "llo"))
        #expect(!QueryEngine.compareText("hello", .doesNotContain, "ell"))
    }

    @Test func smartFiltersAreCodableRoundTrip() throws {
        let filter = SmartFilter(name: "X", root: FilterGroup(match: .any, children: [.rule(FilterRule(field: .tag, value: UUID().uuidString)), .group(FilterGroup(match: .all, children: []))]))
        let data = try JSONEncoder().encode(filter)
        #expect(try JSONDecoder().decode(SmartFilter.self, from: data) == filter)
        #expect(filter.root.ruleCount == 1)
    }

    @Test func sortingByKeys() throws {
        let faces = [
            Fixtures.face(family: "Zeta", style: "Regular"),
            Fixtures.face(family: "Alpha", style: "Regular"),
            Fixtures.face(family: "Alpha", style: "Bold", weight: 700),
            Fixtures.face(family: "Mid", designer: "Aaron"),
        ]
        let ctx = context(faces)
        var query = BrowserQuery()
        #expect(try QueryEngine.run(query, in: ctx).families.map(\.name) == ["Alpha", "Mid", "Zeta"])
        query.sort = SortDescriptor(key: .name, ascending: false)
        #expect(try QueryEngine.run(query, in: ctx).families.map(\.name) == ["Zeta", "Mid", "Alpha"])
        query.sort = SortDescriptor(key: .styles, ascending: true)
        #expect(try QueryEngine.run(query, in: ctx).families.first?.name == "Alpha")
        query.sort = SortDescriptor(key: .random, ascending: true, randomSeed: 7)
        let a = try QueryEngine.run(query, in: ctx).families.map(\.name)
        let b = try QueryEngine.run(query, in: ctx).families.map(\.name)
        #expect(a == b)
    }

    @Test func familiesGroupAndPickRegularRepresentative() throws {
        let faces = [
            Fixtures.face(family: "Groupy", style: "Bold", weight: 700),
            Fixtures.face(family: "Groupy", style: "Italic", italic: true),
            Fixtures.face(family: "Groupy", style: "Regular"),
        ]
        let result = try QueryEngine.run(BrowserQuery(), in: context(faces))
        #expect(result.families.count == 1)
        let family = try #require(result.families.first)
        #expect(family.representativeID == faces[2].id)
        #expect(family.faceIDs.first == faces[2].id)
    }

    @Test func duplicateStatesAreDistinguished() {
        let a = Fixtures.face(family: "Dup", version: "1.0", fingerprint: "hash-a")
        var b = Fixtures.face(family: "Dup", version: "1.0", fingerprint: "hash-a")
        b.location = .folder(UUID())
        let c = Fixtures.face(family: "Dup", version: "2.0", fingerprint: "hash-c")
        let d = Fixtures.face(family: "Solo")
        let snapshot = CatalogSnapshot(version: 1, faces: [a, b, c, d], issueFiles: [])
        #expect(snapshot.duplicateStates[0] == .exactDuplicate)
        #expect(snapshot.duplicateStates[1] == .exactDuplicate)
        #expect(snapshot.duplicateStates[2] == .otherVersion)
        #expect(snapshot.duplicateStates[3] == .unique)
    }

    @Test func scopesForSystemActiveStarredAndSets() throws {
        let system = Fixtures.face(family: "Sys", location: .system)
        let library = Fixtures.face(family: "Lib", location: .library(UUID()))
        let folder = Fixtures.face(family: "Fold", location: .folder(UUID()))
        var org = OrganizationSnapshot()
        org.favorites = [folder.metadataKey: Date()]
        let set = FontSet(libraryID: UUID(), name: "S", members: [FaceReference(face: library)])
        org.sets = [set.id: set]
        var activation = ActivationSnapshot()
        activation.ownedPaths = [library.fileURL.path: false]
        let ctx = context([system, library, folder], organization: org, activation: activation)
        #expect(try QueryEngine.run(BrowserQuery(scope: .systemFonts), in: ctx).families.map(\.name) == ["Sys"])
        #expect(try QueryEngine.run(BrowserQuery(scope: .active), in: ctx).families.map(\.name) == ["Lib"])
        #expect(try QueryEngine.run(BrowserQuery(scope: .starred), in: ctx).families.map(\.name) == ["Fold"])
        #expect(try QueryEngine.run(BrowserQuery(scope: .set(set.id)), in: ctx).families.map(\.name) == ["Lib"])
    }

    @Test func activationStateDerivation() {
        var snapshot = ActivationSnapshot()
        let system = Fixtures.face(family: "S", location: .system)
        let installed = Fixtures.face(family: "I", location: .user)
        let owned = Fixtures.face(family: "O", location: .folder(UUID()))
        let temp = Fixtures.face(family: "T", location: .folder(UUID()))
        let external = Fixtures.face(family: "E", location: .folder(UUID()))
        let conflict = Fixtures.face(family: "C", location: .folder(UUID()))
        let web = Fixtures.face(family: "W", location: .folder(UUID()), format: .woff2)
        snapshot.ownedPaths = [owned.fileURL.path: false, temp.fileURL.path: true]
        snapshot.availablePaths = [external.fileURL.path]
        snapshot.availablePostScriptNames = [conflict.postScriptName]
        #expect(snapshot.state(for: system) == .protectedSystem)
        #expect(snapshot.state(for: installed) == .activeExternally)
        #expect(snapshot.state(for: owned) == .activeByFontwell)
        #expect(snapshot.state(for: temp) == .activeTemporarily)
        #expect(snapshot.state(for: external) == .activeExternally)
        #expect(snapshot.state(for: conflict) == .conflict)
        #expect(snapshot.state(for: web) == .unsupported)
        #expect(snapshot.state(for: Fixtures.face(family: "N", location: .folder(UUID()))) == .inactive)
    }
}
