import Foundation
import SwiftUI
import Testing
@testable import Fontwell

@Suite("Search band summary")
@MainActor
struct SearchSummaryTests {
    @Test("Each page counts what it lists")
    func counts() {
        let state = WorkspaceState()
        state.searchText = "bangla"
        state.googleMatchCount = 2
        state.iconMatchCount = 1
        state.sidebarSelection = .google
        #expect(SearchSummary(state: state).matches == "2 families match")
        #expect(!SearchSummary(state: state).searchesLibrary)
        state.sidebarSelection = .icons
        #expect(SearchSummary(state: state).matches == "1 icon matches")
        state.sidebarSelection = .allFonts
        #expect(SearchSummary(state: state).matches == "0 families match")
        #expect(SearchSummary(state: state).searchesLibrary)
        state.searchText = " "
        #expect(SearchSummary(state: state).matches == "Type to search")
    }

    @Test("Google Fonts reports the families it lists as the search changes")
    func googleReports() async throws {
        let root = try Fixtures.temporaryDirectory("google-count")
        defer { Fixtures.remove(root) }
        func family(_ name: String) -> GoogleFamily {
            GoogleFamily(family: name, category: "Serif", subsets: ["latin"], styles: ["400"], axes: [], designers: [], popularity: 1, isNoto: false)
        }
        let paths = AppPaths(supportRoot: root)
        let folder = root.appendingPathComponent("Google Fonts", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try AtomicFile.write(GoogleCatalogCache(fetchedAt: Date(), families: ["Tiro Bangla", "Anek Bangla", "Inter"].map(family)), to: folder.appendingPathComponent("catalog.json"))
        let model = AppModel(paths: paths)
        await model.google.load()
        try #require(model.google.families.count == 3)
        let state = WorkspaceState()
        state.sidebarSelection = .google
        state.searchText = "bangla"
        // An unopened window: nothing appears on screen, and no preview is downloaded for it.
        let saved = UserDefaults.fontwell.object(forKey: SettingsKey.googleLoadPreviews)
        UserDefaults.fontwell.set(false, forKey: SettingsKey.googleLoadPreviews)
        defer { UserDefaults.fontwell.set(saved, forKey: SettingsKey.googleLoadPreviews) }
        _ = try await BandRender.bitmap(GoogleFontsBrowser(previewText: "", previewSize: 72, state: state).environment(model).fontwellDesign(), size: CGSize(width: 1000, height: 600), dark: false)
        #expect(state.googleMatchCount == 2)
    }
}
