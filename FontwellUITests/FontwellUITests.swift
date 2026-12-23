import XCTest

/// UI tests for Fontwell's primary flows. Each test launches an isolated instance: a temporary
/// support directory and defaults suite, so tests never touch real libraries, folders or
/// activations.
///
/// The tests drive the app mainly with the keyboard (the same paths keyboard and VoiceOver users
/// take) and query elements by accessibility identifier regardless of element type. That keeps
/// them independent of pointer position and of other apps' windows or overlays on the test Mac.
@MainActor
final class FontwellUITests: XCTestCase {
    var app: XCUIApplication!
    var supportDirectory: URL!

    override func setUp() async throws {
        continueAfterFailure = false
        supportDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("FontwellUITests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        app?.terminate()
        try? FileManager.default.removeItem(at: supportDirectory)
    }

    // MARK: Helpers

    func launch(onboarding: Bool = false, appearance: String = "system", reduceTransparency: Bool = false, increaseContrast: Bool = false) {
        app = XCUIApplication()
        app.launchEnvironment["FONTWELL_UI_TEST"] = "1"
        app.launchEnvironment["FONTWELL_SUPPORT_DIR"] = supportDirectory.path
        app.launchEnvironment["FONTWELL_DEFAULTS_SUITE"] = "app.fontwell.uitests"
        app.launchArguments += [
            "-onboarding.complete", onboarding ? "NO" : "YES",
            "-general.appearance", appearance,
            "-debug.forceReduceTransparency", reduceTransparency ? "YES" : "NO",
            "-debug.forceIncreaseContrast", increaseContrast ? "YES" : "NO",
            "-ApplePersistenceIgnoreState", "YES",
        ]
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20))
        // The app opens on the Overview; ⌘2 (Go to's second place) shows All Fonts. Then wait for
        // the first index of installed fonts to stream into the bands.
        XCTAssertTrue(element("overview").waitForExistence(timeout: 20))
        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(element("font-bands").waitForExistence(timeout: 60))
        // Bands are drawn lazily, so wait for any band rather than a particular family.
        XCTAssertTrue(anyBand.waitForExistence(timeout: 60))
    }

    /// The first band the bands view has drawn.
    var anyBand: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'band-'")).firstMatch
    }

    /// Any element with this accessibility identifier, whatever its type.
    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    /// ⌘F opens the search band with its field focused.
    func search(_ text: String) {
        app.typeKey("f", modifierFlags: .command)
        XCTAssertTrue(element("search-field").waitForExistence(timeout: 5))
        app.typeText(text)
    }

    /// Searches and presses Return, which selects the first result and focuses the browser.
    @discardableResult
    func searchAndSelect(_ text: String) -> XCUIElement {
        search(text)
        let band = element("band-\(text)")
        XCTAssertTrue(band.waitForExistence(timeout: 20))
        app.typeKey(.return, modifierFlags: [])
        wait(until: band.exists && band.isSelected, "Return in search should select the first result")
        return band
    }

    /// Clicks at the middle of an element's frame, for elements XCTest reports as not hittable
    /// although they're on screen (buttons inside SwiftUI scroll views).
    func click(_ element: XCUIElement) {
        let window = app.windows.firstMatch
        let frame = element.frame
        let origin = window.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: frame.midX - window.frame.minX, dy: frame.midY - window.frame.minY)).click()
    }

    func wait(until condition: @autoclosure @escaping () -> Bool, timeout: TimeInterval = 10, _ message: String = "") {
        let predicate = NSPredicate { _, _ in condition() }
        let result = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: timeout)
        XCTAssertEqual(result, .completed, message)
    }

    // MARK: Tests

    func testOnboardingAppearsAndCanBeDismissed() {
        app = XCUIApplication()
        app.launchEnvironment["FONTWELL_UI_TEST"] = "1"
        app.launchEnvironment["FONTWELL_SUPPORT_DIR"] = supportDirectory.path
        app.launchEnvironment["FONTWELL_DEFAULTS_SUITE"] = "app.fontwell.uitests"
        app.launchArguments += ["-onboarding.complete", "NO", "-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        // Three pages on the shared template: welcome, the optional Automation permission, and done.
        let welcome = app.staticTexts["Welcome to Fontwell"]
        XCTAssertTrue(welcome.waitForExistence(timeout: 20))
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["Find missing fonts in documents"].waitForExistence(timeout: 5), "The permission page explains the optional Automation permission")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["You’re ready"].waitForExistence(timeout: 5))
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(welcome.waitForNonExistence(timeout: 5))
    }

    func testFontsShowAsBandsAndCardsOnRequest() {
        launch()
        XCTAssertTrue(element("font-bands").exists, "Bands are the default")
        XCTAssertFalse(element("font-grid").exists)
        // View › Show Fonts As › Cards swaps in the card grid.
        app.menuBars.menuBarItems["View"].click()
        let showAs = app.menuBars.menuItems["Show Fonts As"]
        XCTAssertTrue(showAs.waitForExistence(timeout: 5))
        showAs.hover()
        let cards = app.menuBars.menuItems["Cards"]
        XCTAssertTrue(cards.waitForExistence(timeout: 5))
        cards.click()
        XCTAssertTrue(element("font-grid").waitForExistence(timeout: 10))
        XCTAssertFalse(element("font-list").exists, "There is no list view any more")
    }

    func testSearchBandNarrowsResultsAndEscapeCloses() {
        launch()
        search("Helvetica")
        XCTAssertTrue(element("band-Helvetica").waitForExistence(timeout: 20))
        XCTAssertTrue(element("band-Arial").waitForNonExistence(timeout: 5))
        // Escape closes the search band and clears the search.
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element("search-field").waitForNonExistence(timeout: 5))
        // The whole list is back (bands are drawn lazily, so look for any other band).
        let other = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'band-' AND NOT (identifier CONTAINS 'Helvetica')")).firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 20))
    }

    func testSearchButtonOpensSearchBand() {
        launch()
        element("search-button").click()
        XCTAssertTrue(element("search-field").waitForExistence(timeout: 5))
    }

    func testReturnOpensFontDetailsWithAllTabs() {
        launch()
        searchAndSelect("Georgia")
        app.typeKey(.return, modifierFlags: [])
        let details = element("font-details")
        XCTAssertTrue(details.waitForExistence(timeout: 10), "Return should open the font details window")
        let tabs = element("inspector-tabs")
        for tab in ["Styles", "Specimen", "Glyphs", "Features", "Info"] {
            // The tabs are strip pills, exposed as buttons.
            XCTAssertTrue(tabs.buttons[tab].waitForExistence(timeout: 5), "Missing details tab \(tab)")
        }
    }

    func testSpacePlaysAndEscapeStops() {
        launch()
        let first = searchAndSelect("Arial")
        let play = element("play-button")
        XCTAssertEqual(play.label, "Play through the fonts")
        app.typeKey(.space, modifierFlags: [])
        wait(until: play.label == "Pause", timeout: 5, "Space should start playing")
        // Play opens the next band every two seconds.
        wait(until: !first.exists || !first.isSelected, timeout: 8, "Play should move to the next band")
        app.typeKey(.escape, modifierFlags: [])
        wait(until: play.label == "Play through the fonts", timeout: 5, "Escape should stop playing")
    }

    func testWindowHasStripAndBottomBarInsteadOfPlacesBar() {
        launch()
        XCTAssertTrue(element("top-strip").exists)
        XCTAssertTrue(element("bottom-bar").exists)
        XCTAssertFalse(element("places-bar").exists, "The places bar is gone")
        XCTAssertFalse(element("collections-button").exists)
        // There is no Hide Sidebar command, and its old shortcut does nothing.
        XCTAssertFalse(app.menuBars.menuItems["Hide Sidebar"].exists)
        app.typeKey("s", modifierFlags: [.control, .command])
        XCTAssertTrue(element("top-strip").exists)
    }

    func testAppMenuHasAboutAndCheckForUpdates() {
        launch()
        // The shared About window and Check for Updates both live in the Fontwell menu.
        XCTAssertTrue(app.menuBars.menuItems["About Fontwell"].exists)
        XCTAssertTrue(app.menuBars.menuItems["Check for Updates…"].exists)
        // The window has no title bar, so there are no tab commands.
        XCTAssertFalse(app.menuBars.menuItems["Show Tab Bar"].exists)
    }

    func testGoToShowsPlacesAndCollapsedCollections() {
        launch()
        // ⌘L opens Go to: every place as a band, the collections in the column beside them.
        XCTAssertFalse(element("sidebar-google").exists)
        app.typeKey("l", modifierFlags: .command)
        for place in ["overview", "allFonts", "active", "starred", "recents", "systemFonts", "google", "adobe", "icons"] {
            XCTAssertTrue(element("sidebar-\(place)").waitForExistence(timeout: 5), "Missing place \(place)")
        }
        XCTAssertTrue(element("sidebar-allFonts").isSelected, "The current place is marked")
        // Collection section headers are visible; their "New …" rows stay hidden until expanded.
        XCTAssertTrue(app.descendants(matching: .any)["Libraries"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["New Library…"].exists)
        XCTAssertFalse(app.buttons["Add Folder…"].exists)
        // Escape closes it.
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element("sidebar-google").waitForNonExistence(timeout: 5))
    }

    func testGoToPlaceSwitchesPage() {
        launch()
        element("go-to-button").click()
        let google = element("sidebar-google")
        XCTAssertTrue(google.waitForExistence(timeout: 5))
        // Accessibility hit-testing inside Go to's scroll view returns the scroll view, so
        // XCTest won't click the band itself; click at its place in the window instead.
        click(google)
        XCTAssertTrue(google.waitForNonExistence(timeout: 5), "Choosing a place closes Go to")
        XCTAssertTrue(element("font-bands").waitForNonExistence(timeout: 10))
        // ⌘1 is the Overview, ⌘2 All Fonts.
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(element("overview").waitForExistence(timeout: 10))
        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(element("font-bands").waitForExistence(timeout: 10))
    }

    func testNoInspectorColumn() {
        launch()
        searchAndSelect("Georgia")
        XCTAssertFalse(element("inspector-toggle").exists)
        XCTAssertFalse(element("font-details").exists, "Selecting a font must not open a details window")
    }

    func testKeyboardNavigationMovesSelection() {
        launch()
        let first = searchAndSelect("Arial")
        XCTAssertTrue(first.isSelected)
        app.typeKey(.downArrow, modifierFlags: [])
        wait(until: first.exists && !first.isSelected, timeout: 5, "Down arrow should open the next band")
    }

    func testFilterPanelOpensWithShortcut() {
        launch()
        app.typeKey("f", modifierFlags: [.command, .option])
        XCTAssertTrue(element("filter-panel").waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element("filter-panel").waitForNonExistence(timeout: 5))
    }

    func testPreviewTextEditing() {
        launch()
        // ⌘E opens the sample menu's "Your text" field.
        app.typeKey("e", modifierFlags: .command)
        let field = element("preview-text")
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        app.typeText("Handgloves")
        wait(until: (field.value as? String) == "Handgloves", timeout: 5)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        // A menu button reports its name as its title.
        let sample = element("preview-sample")
        wait(until: sample.label == "Preview sample: Your text" || sample.title == "Preview sample: Your text", timeout: 5, "The sample menu shows your text")
    }

    func testSmartFilterCreation() {
        launch()
        app.typeKey("n", modifierFlags: [.command, .option])
        let name = element("smart-filter-name")
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        app.typeKey("a", modifierFlags: .command)
        app.typeText("UI Test Filter")
        XCTAssertTrue(element("save-smart-filter").exists)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        // The new filter is listed in Go to's collections column.
        app.typeKey("l", modifierFlags: .command)
        XCTAssertTrue(app.descendants(matching: .any)["UI Test Filter"].waitForExistence(timeout: 5))
    }

    func testSettingsOpenWithShortcut() {
        launch()
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(element("settings").waitForExistence(timeout: 10))
        // Every settings tab is present.
        for tab in ["General", "Go To", "Import", "Activation", "Auto Activation", "Sources", "Advanced", "About"] {
            XCTAssertTrue(app.buttons[tab].exists || app.toolbars.buttons[tab].exists || app.radioButtons[tab].exists || app.tabs[tab].exists, "Missing settings tab \(tab)")
        }
    }

    func testDarkModeWithAccessibilityFallbacks() {
        launch(appearance: "dark", reduceTransparency: true, increaseContrast: true)
        let band = searchAndSelect("Georgia")
        XCTAssertTrue(band.isSelected)
    }

    func testSystemFontsOfferNoActivationAction() {
        launch()
        searchAndSelect("Georgia")
        // Protected system fonts can never be activated or deactivated: the Font menu's Activate
        // item is disabled for them.
        let activate = app.menuBars.menuBarItems["Font"].menus.menuItems["Activate"]
        app.menuBars.menuBarItems["Font"].click()
        XCTAssertTrue(activate.waitForExistence(timeout: 5))
        XCTAssertFalse(activate.isEnabled)
        app.typeKey(.escape, modifierFlags: [])
    }

    func testCoreControlsAreReachable() {
        launch()
        // The strip.
        for id in ["go-to-button", "category-chips", "preview-sample", "preview-size", "sort-menu", "filters-button", "add-menu"] {
            XCTAssertTrue(element(id).exists, "Missing strip control \(id)")
        }
        // The bottom bar.
        XCTAssertTrue(element("play-button").exists)
        XCTAssertTrue(element("search-button").exists)
        XCTAssertTrue(element("collections-pill").exists)
    }

    func testStripMenusAreFontwellMenus() {
        launch()
        // The sort pill opens Fontwell's own menu, not a macOS one.
        element("sort-menu").click()
        let menu = element("fw-menu")
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "The sort menu opens")
        XCTAssertTrue(element("fw-menu-item-Name").exists || element("fw-menu-item-A to Z").exists || menu.buttons.count > 2)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "sort-menu"
        shot.lifetime = .keepAlways
        add(shot)
        // Escape closes it.
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(menu.waitForNonExistence(timeout: 5))
        // The Add menu offers New Library.
        element("add-menu").click()
        XCTAssertTrue(element("fw-menu-item-New Library…").waitForExistence(timeout: 5))
        let add = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        add.name = "add-menu"
        add.lifetime = .keepAlways
        self.add(add)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element("fw-menu").waitForNonExistence(timeout: 5))
    }

    func testBottomBarSwitchesPlaces() {
        launch()
        // Every place is in the bottom bar, the current one marked.
        for place in ["overview", "allFonts", "active", "starred", "recents", "systemFonts", "google", "adobe", "icons"] {
            XCTAssertTrue(element("place-\(place)").exists, "Missing place \(place) in the bottom bar")
        }
        XCTAssertTrue(element("place-allFonts").isSelected)
        element("place-overview").click()
        XCTAssertTrue(element("overview").waitForExistence(timeout: 10))
        XCTAssertTrue(element("place-overview").isSelected)
        // The bar stays on pages without bands, and its search goes to All Fonts.
        element("search-button").click()
        XCTAssertTrue(element("search-field").waitForExistence(timeout: 5))
        XCTAssertTrue(element("place-allFonts").isSelected)
        app.typeKey(.escape, modifierFlags: [])
        // Collections opens Go to.
        element("collections-pill").click()
        XCTAssertTrue(element("sidebar-google").waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element("sidebar-google").waitForNonExistence(timeout: 5))
    }
}
