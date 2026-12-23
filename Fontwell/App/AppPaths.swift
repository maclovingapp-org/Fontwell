import Foundation

/// File-system locations used by Fontwell. The support directory can be redirected with the
/// `FONTWELL_SUPPORT_DIR` environment variable or `-FontwellSupportDirectory <path>` launch
/// argument, which UI tests and the verification script use to stay isolated from real data.
struct AppPaths: Sendable {
    var supportRoot: URL

    static func resolve() -> AppPaths {
        let environment = ProcessInfo.processInfo.environment
        if AppEnvironment.isRunningUnitTests {
            return AppPaths(supportRoot: FileManager.default.temporaryDirectory.appendingPathComponent("FontwellTestHost-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true))
        }
        if let override = environment["FONTWELL_SUPPORT_DIR"], !override.isEmpty {
            return AppPaths(supportRoot: URL(fileURLWithPath: override, isDirectory: true))
        }
        if let override = UserDefaults.standard.string(forKey: "FontwellSupportDirectory"), !override.isEmpty {
            return AppPaths(supportRoot: URL(fileURLWithPath: override, isDirectory: true))
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return AppPaths(supportRoot: base.appendingPathComponent("Fontwell", isDirectory: true))
    }

    var catalogDatabase: URL { supportRoot.appendingPathComponent("Index/catalog.sqlite") }
    var activationJournal: URL { supportRoot.appendingPathComponent("ActivationJournal.json") }
    var googleRoot: URL { supportRoot.appendingPathComponent("Google Fonts", isDirectory: true) }
    var iconsRoot: URL { supportRoot.appendingPathComponent("Icon Collections", isDirectory: true) }
    var defaultLibrariesRoot: URL { supportRoot.appendingPathComponent("Libraries", isDirectory: true) }
    var diagnosticsRoot: URL { supportRoot.appendingPathComponent("Diagnostics", isDirectory: true) }

    /// Fontwell's own disposable data (never macOS or other apps' caches).
    var disposableCaches: [URL] { [supportRoot.appendingPathComponent("Index", isDirectory: true), googleRoot.appendingPathComponent("Previews", isDirectory: true)] }

    func ensureDirectories() {
        for url in [supportRoot, catalogDatabase.deletingLastPathComponent(), googleRoot, iconsRoot, defaultLibrariesRoot] {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }
}

/// UserDefaults keys. Views use `@AppStorage` with these keys; services read them directly.
enum SettingsKey {
    static let viewMode = "browser.viewMode"
    static let previewText = "preview.text"
    static let previewPresetID = "preview.presetID"
    /// The text last typed under "Your text", kept while another sample is shown.
    static let previewCustomText = "preview.customText"
    static let previewSize = "preview.size"
    /// The text size of the Bands view (its own, larger than the cards' preview size).
    static let bandsSize = "preview.bandsSize"
    static let previewPaper = "preview.paper"
    static let expandFamilies = "browser.expandFamilies"
    static let sortKey = "browser.sortKey"
    static let sortAscending = "browser.sortAscending"
    static let inspectorTab = "inspector.tab"
    static let expandedSidebarSections = "sidebar.expandedSections"
    static let customPresets = "preview.customPresets"
    static let presetOrder = "preview.presetOrder"
    static let hiddenBuiltInSources = "sidebar.hiddenSources"
    static let sectionOrder = "sidebar.sectionOrder"
    static let hiddenSections = "sidebar.hiddenSections"
    static let appearance = "general.appearance"
    static let showMenuBarItem = "general.showMenuBarItem"
    static let keepRunningInBackground = "general.keepRunning"
    static let restoreWindows = "general.restoreWindows"
    static let floatOnTop = "window.floatOnTop"
    static let showFontwellHotKey = "general.showHotKey"
    static let importSkipDuplicates = "import.skipDuplicates"
    static let importCollisionPolicy = "import.collisionPolicy"
    static let importActivate = "import.activate"
    static let importCreateSets = "import.createSets"
    static let activateEntireFamily = "activation.entireFamily"
    static let restoreManualActivations = "activation.restoreManual"
    static let deactivateManualOnQuit = "activation.deactivateManualOnQuit"
    static let deactivateAutoOnQuit = "activation.deactivateAutoOnQuit"
    static let confirmBeforeDeactivate = "activation.confirmDeactivate"
    static let autoActivationEnabled = "auto.enabled"
    static let autoActivationSilent = "auto.silent"
    static let autoActivationPaused = "auto.paused"
    static let autoActivationEntireFamily = "auto.entireFamily"
    static let enabledIntegrations = "auto.enabledIntegrations"
    static let manualCheckHotKey = "auto.manualCheckHotKey"
    static let googleAutoRefresh = "google.autoRefresh"
    static let googleLoadPreviews = "google.loadPreviews"
    static let googleLastRefresh = "google.lastRefresh"
    static let onboardingComplete = "onboarding.complete"
    static let suppressedWarnings = "warnings.suppressed"
    static let glyphFilter = "inspector.glyphFilter"
    static let glyphCategory = "inspector.glyphCategory"
    static let listColumnCustomization = "list.columns"
    static let expandedFamilyIDs = "browser.expandedFamilies"
}

/// Facts about how the app was launched.
enum AppEnvironment {
    /// True when the app is hosting unit tests: the real app model is not started and all data
    /// goes to a temporary directory.
    static let isRunningUnitTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil && ProcessInfo.processInfo.environment["FONTWELL_UI_TEST"] == nil
}

extension UserDefaults {
    /// Defaults store; UI tests can isolate with `FONTWELL_DEFAULTS_SUITE`.
    nonisolated(unsafe) static let fontwell: UserDefaults = {
        if AppEnvironment.isRunningUnitTests, let defaults = UserDefaults(suiteName: "app.fontwell.Fontwell.unittests") {
            return defaults
        }
        if let suite = ProcessInfo.processInfo.environment["FONTWELL_DEFAULTS_SUITE"], let defaults = UserDefaults(suiteName: suite) {
            // UI tests reuse one suite and start from a clean slate each launch (launch-argument
            // values still apply: they live in the argument domain).
            if ProcessInfo.processInfo.environment["FONTWELL_UI_TEST"] != nil {
                defaults.removePersistentDomain(forName: suite)
            }
            return defaults
        }
        return .standard
    }()

    func bool(_ key: String, default value: Bool) -> Bool {
        object(forKey: key) == nil ? value : bool(forKey: key)
    }
}
