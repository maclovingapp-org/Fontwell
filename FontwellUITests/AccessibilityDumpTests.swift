import XCTest

/// Diagnostic: prints the accessibility hierarchy in several states so the identifiers used by
/// the UI tests can be checked. Skipped unless `FONTWELL_UI_DUMP=1` is set for the test run.
@MainActor
final class AccessibilityDumpTests: XCTestCase {
    func testDumpHierarchy() throws {
        guard ProcessInfo.processInfo.environment["FONTWELL_UI_DUMP"] != nil || FileManager.default.fileExists(atPath: "/tmp/fontwell-ui-dump.request") else {
            throw XCTSkip("Set FONTWELL_UI_DUMP=1 to dump the accessibility hierarchy.")
        }
        let support = FileManager.default.temporaryDirectory.appendingPathComponent("FontwellUIDump-\(UUID().uuidString)")
        let app = XCUIApplication()
        app.launchEnvironment["FONTWELL_UI_TEST"] = "1"
        app.launchEnvironment["FONTWELL_SUPPORT_DIR"] = support.path
        app.launchEnvironment["FONTWELL_DEFAULTS_SUITE"] = "app.fontwell.uitests"
        app.launchArguments += ["-onboarding.complete", "YES", "-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        _ = app.windows.firstMatch.waitForExistence(timeout: 20)
        sleep(6)
        func dump(_ label: String) { print("FWDUMP-\(label)-BEGIN\n\(app.debugDescription)\nFWDUMP-\(label)-END") }
        dump("main")
        app.typeKey("f", modifierFlags: .command)
        app.typeText("Georgia")
        sleep(2)
        app.typeKey(.return, modifierFlags: [])
        sleep(2)
        dump("afterReturn")
        app.terminate()
    }
}
