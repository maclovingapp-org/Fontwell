import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

/// App-wide services and stores, injected into scenes through the environment. Per-window state
/// lives in `WorkspaceState`.
@MainActor
@Observable
final class AppModel {
    enum LaunchPhase: Equatable {
        case starting
        case ready
        case failed(String)
    }

    let paths: AppPaths
    @ObservationIgnored let database: CatalogDatabase

    let jobs = JobCenter()
    let catalog: CatalogStore
    let organization: OrganizationStore
    let activation: ActivationStore
    let libraries = LibraryStore()
    let folders = FolderStore()
    let presets = PreviewPresetStore()
    let google: GoogleFontsStore
    let adobe = AdobeFontsStore()
    let icons: IconFontStore
    let integrations = IntegrationStore()
    let updates = UpdateStore()

    private(set) var phase: LaunchPhase = .starting
    /// Files opened from Finder/Dock/drag that should go to the import sheet.
    var pendingImport: ImportRequest?
    /// A PostScript name to reveal in the browser (from a connector link).
    var pendingReveal: String?
    var showOnboarding = false
    var showMigrationAssistant = false

    struct ImportRequest: Identifiable, Equatable {
        var id = UUID()
        var urls: [URL]
        var destinationLibrary: UUID?
        var destinationSet: UUID?
        var isMigration = false
    }

    @ObservationIgnored private var started = false

    init(paths: AppPaths = .resolve()) {
        self.paths = paths
        paths.ensureDirectories()
        let (database, databaseProblem) = CatalogDatabase.open(at: paths.catalogDatabase)
        self.database = database
        catalog = CatalogStore(database: database)
        organization = OrganizationStore(database: database)
        activation = ActivationStore(service: FontActivationService(journalURL: paths.activationJournal))
        google = GoogleFontsStore(service: GoogleFontsService(root: paths.googleRoot))
        icons = IconFontStore(service: IconFontService(root: paths.iconsRoot))

        activation.model = self
        libraries.model = self
        folders.model = self
        google.model = self
        adobe.model = self
        icons.model = self
        integrations.model = self
        organization.onLibraryTagChange = { [weak self] key, paths in
            self?.libraries.syncTags(for: key, paths: paths)
        }
        switch databaseProblem {
        case .replacedDamaged(let copy):
            jobs.report(ActionableIssue(severity: .warning, title: String(localized: "The catalog was damaged"), detail: String(localized: "Fontwell couldn't read its catalog, so it started a new one. Tags, favorites and App Sets saved in it are not shown."), whatFontwellDid: String(localized: "Kept the damaged file as \(copy.lastPathComponent).")))
        case .temporary(let reason):
            jobs.report(ActionableIssue(severity: .error, title: String(localized: "The catalog couldn't be opened"), detail: String(localized: "Changes to tags, favorites and App Sets won't be saved until Fontwell can open it again.") + " " + reason, whatFontwellDid: String(localized: "Left the catalog file as it is."), nextAction: String(localized: "Check that your disk has free space, then quit and reopen Fontwell.")))
        case nil: break
        }
    }

    // MARK: Launch

    func start() async {
        guard !started else { return }
        started = true
        let signpost = Log.signposter.beginInterval("launch")
        if await database.value(Int.self, forKey: "extractionVersion") != CatalogIndexer.extractionVersion {
            // The index is a disposable cache: rebuild it when extraction logic changes.
            try? await database.wipeIndex()
            try? await database.setValue(CatalogIndexer.extractionVersion, forKey: "extractionVersion")
        }
        await catalog.loadCache()
        await organization.load()
        await folders.load()
        await activation.recover()
        phase = .ready
        showOnboarding = !UserDefaults.fontwell.bool(SettingsKey.onboardingComplete, default: false)
        Log.signposter.endInterval("launch", signpost)

        integrations.start()
        updates.jobs = jobs
        updates.start()
        await libraries.loadAndOpenAll()
        await indexInstalledFonts()
        await folders.startAll()
        await google.load()
        await adobe.refresh()
        await icons.load()
        await activation.adoptRecoveredAppSetClaims()
        activation.startAppSetMonitoring()
        configureHotKeys()
        await activation.refresh()
    }

    func indexInstalledFonts(force: Bool = false) async {
        let excluded = [paths.supportRoot.path] + libraries.libraries.map(\.url.path) + folders.folders.map(\.path)
        let discovered = await Task.detached(priority: .utility) { FontDiscovery.discoverInstalled(excludedPrefixes: excluded) }.value
        let scope = IndexScope.locations([FontLocation.system.storageKey, FontLocation.computer.storageKey, FontLocation.user.storageKey, FontLocation.external.storageKey])
        await catalog.index(discovered, scope: scope, force: force, jobs: jobs, title: String(localized: "Indexing installed fonts"))
    }

    func configureHotKeys() {
        let center = GlobalHotKeyCenter.shared
        center.setHandler(.showFontwell) { [weak self] in self?.bringToFront() }
        center.setHandler(.checkMissingFonts) { [weak self] in
            Task { await self?.integrations.checkFrontmostApp() }
        }
        center.reloadFromSettings()
    }

    func bringToFront() {
        NSApp.activate()
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.contains("main") == true || $0.canBecomeMain }) {
            window.makeKeyAndOrderFront(nil)
        }
    }

    /// Releases temporary (and, per settings, other) activations before quitting.
    func prepareForTermination() async {
        await activation.shutdown()
    }

    // MARK: Snapshots

    func organizationSnapshot() -> OrganizationSnapshot {
        organization.snapshot(sets: libraries.allSets, libraryNames: libraries.libraryNames, folders: folders.folders, googlePopularity: google.popularity)
    }

    func queryContext() -> QueryContext {
        QueryContext(catalog: catalog.snapshot, organization: organizationSnapshot(), activation: activation.snapshot)
    }

    /// Resolves portable references to faces in the catalog.
    func resolve(_ references: [FaceReference]) -> [FontFace] {
        let snapshot = catalog.snapshot
        return snapshot.resolve(references).map { snapshot.faces[$0] }
    }

    // MARK: Opening files

    /// Handles files opened from Finder, the Dock icon or `open`.
    func open(_ urls: [URL]) {
        var fontsAndFolders: [URL] = []
        for url in urls {
            if url.scheme == "fontwell" {
                Task { await integrations.handle(url) }
            } else if url.pathExtension == LibraryFormat.packageExtension {
                Task { await libraries.open(url: url) }
            } else if url.pathExtension == "fontvault" {
                pendingImport = ImportRequest(urls: [url], isMigration: true)
            } else if DocumentFontParser.supportedExtensions.contains(url.pathExtension.lowercased()) && !FontDiscovery.isFontFile(url) {
                Task { await integrations.checkDocument(url) }
            } else {
                fontsAndFolders.append(url)
            }
        }
        if !fontsAndFolders.isEmpty {
            pendingImport = ImportRequest(urls: fontsAndFolders)
        }
        bringToFront()
    }

    // MARK: Maintenance

    func rebuildIndex() async {
        await catalog.wipe()
        FontRenderCache.shared.removeAll()
        await indexInstalledFonts(force: true)
        for library in libraries.libraries { await libraries.reindex(library.id) }
        for folder in folders.folders { await folders.rescan(folder.id, force: true) }
        await google.indexDownloaded()
        await adobe.refresh()
        await activation.refresh()
        jobs.showToast(String(localized: "Index rebuilt"))
    }

    /// Clears only Fontwell's disposable caches (never macOS or other apps' font caches).
    func clearPreviewCaches() async {
        FontRenderCache.shared.removeAll()
        await google.service.clearPreviews()
        jobs.showToast(String(localized: "Cleared Fontwell's preview cache"))
    }

    func cacheSize() async -> Int64 {
        var total: Int64 = 0
        for url in paths.disposableCaches { total += FileManager.default.allocatedSize(of: url) }
        return total
    }

    // MARK: Actions shared by menus, toolbars and context menus

    func reveal(_ faces: [FontFace]) {
        NSWorkspace.shared.activateFileViewerSelecting(Array(Set(faces.map(\.fileURL))))
    }

    func copyPaths(_ faces: [FontFace]) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(Array(Set(faces.map(\.fileURL.path))).sorted().joined(separator: "\n"), forType: .string)
    }

    func copyNames(_ faces: [FontFace]) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(faces.map(\.postScriptName).joined(separator: "\n"), forType: .string)
        organization.recordUse(faces.map(\.metadataKey))
    }

    /// Copies the selected font files to a folder the user picks. Protected files are copied too
    /// (copying never modifies the source), but web fonts are included as-is.
    func export(_ faces: [FontFace], to directory: URL) async -> BatchResult {
        var result = BatchResult(title: String(localized: "Export Fonts"))
        var seen = Set<URL>()
        for face in faces where seen.insert(face.fileURL).inserted {
            var destination = directory.appendingPathComponent(face.fileURL.lastPathComponent)
            var counter = 2
            while FileManager.default.fileExists(atPath: destination.path) {
                destination = directory.appendingPathComponent("\(face.fileURL.deletingPathExtension().lastPathComponent) \(counter).\(face.fileURL.pathExtension)")
                counter += 1
            }
            do {
                try FileManager.default.copyItem(at: face.fileURL, to: destination)
                result.succeeded.append(face.fileURL.lastPathComponent)
            } catch {
                result.failed.append(.init(name: face.fileURL.lastPathComponent, reason: error.localizedDescription))
            }
        }
        return result
    }
}
