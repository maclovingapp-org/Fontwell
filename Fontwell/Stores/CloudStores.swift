import Foundation
import Observation

/// Google Fonts source state for the UI.
@MainActor
@Observable
final class GoogleFontsStore {
    private(set) var families: [GoogleFamily] = []
    private(set) var fetchedAt: Date?
    private(set) var isRefreshing = false
    private(set) var lastError: String?
    private(set) var downloaded: Set<String> = []
    private(set) var downloading: Set<String> = []
    /// Preview subsets by family. Not observed as a whole: each card waits for its own file
    /// (`previewURL(for:)`), so one finished download doesn't redraw every card.
    @ObservationIgnored private(set) var previewFiles: [String: URL] = [:]
    private(set) var failedPreviews: Set<String> = []

    @ObservationIgnored let service: GoogleFontsService
    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    init(service: GoogleFontsService) {
        self.service = service
    }

    var popularity: [String: Int] { Dictionary(families.map { ($0.family, $0.popularity) }, uniquingKeysWith: { a, _ in a }) }

    func load() async {
        if let cache = await service.cachedCatalog() {
            families = cache.families
            fetchedAt = cache.fetchedAt
        }
        downloaded = await service.downloadedFamilies()
        await indexDownloaded()
        let autoRefresh = UserDefaults.fontwell.bool(SettingsKey.googleAutoRefresh, default: false)
        if autoRefresh, (fetchedAt ?? .distantPast) < Date().addingTimeInterval(-86_400 * 7) {
            refresh()
        }
    }

    func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        lastError = nil
        let jobID = model?.jobs.begin(.syncing, title: String(localized: "Syncing Google Fonts catalog")) { [weak self] in self?.refreshTask?.cancel() }
        refreshTask = Task {
            defer {
                isRefreshing = false
                if let jobID { model?.jobs.end(jobID) }
            }
            do {
                let cache = try await service.refreshCatalog()
                families = cache.families
                fetchedAt = cache.fetchedAt
                UserDefaults.fontwell.set(cache.fetchedAt, forKey: SettingsKey.googleLastRefresh)
            } catch is CancellationError {
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    func cancelRefresh() { refreshTask?.cancel() }

    /// The family's preview subset, downloading it the first time.
    func previewURL(for googleFamily: GoogleFamily) async -> URL? {
        let family = googleFamily.family
        if let url = previewFiles[family] { return url }
        guard !failedPreviews.contains(family), UserDefaults.fontwell.bool(SettingsKey.googleLoadPreviews, default: true) else { return nil }
        do {
            let url = try await service.previewFont(for: family, native: googleFamily.previewScript)
            previewFiles[family] = url
            return url
        } catch NetworkError.offline {
            // Not the font's fault: try again the next time its card appears.
            return nil
        } catch {
            failedPreviews.insert(family)
            return nil
        }
    }

    func download(_ family: GoogleFamily, activate: Bool = false) async {
        guard !downloading.contains(family.family), let model else { return }
        downloading.insert(family.family)
        let jobID = model.jobs.begin(.downloading, title: String(localized: "Downloading \(family.family)"))
        defer {
            downloading.remove(family.family)
            model.jobs.end(jobID)
        }
        do {
            let files = try await service.download(family.family) { completed, total in
                Task { @MainActor in model.jobs.update(jobID, completed: completed, total: total) }
            }
            downloaded.insert(GoogleFontsService.safeFileName(family.family))
            let discovered = files.compactMap { FontDiscovery.discovered($0, location: .google) }
            await model.catalog.index(discovered, scope: .none, jobs: nil, title: family.family)
            await model.activation.refresh()
            if activate {
                let faces = model.catalog.faces.values.filter { $0.location == .google && $0.familyName == family.family }
                await model.activation.activate(Array(faces))
            } else {
                model.jobs.showToast(String(localized: "Downloaded \(family.family)"), symbol: "arrow.down.circle.fill")
            }
        } catch {
            model.jobs.presentedResult = BatchResult(title: String(localized: "Download from Google Fonts"), failed: [.init(name: family.family, reason: error.localizedDescription)])
        }
    }

    /// Removes a downloaded family (its cached files) after releasing any activation.
    func remove(_ family: String) async {
        guard let model else { return }
        let faces = model.catalog.faces.values.filter { $0.location == .google && $0.familyName == family }
        await model.activation.deactivate(Array(faces), force: true, presentResult: false)
        try? await service.remove(family)
        downloaded.remove(GoogleFontsService.safeFileName(family))
        await indexDownloaded()
    }

    func isDownloaded(_ family: String) -> Bool { downloaded.contains(GoogleFontsService.safeFileName(family)) }

    func indexDownloaded() async {
        guard let model else { return }
        let root = await service.familiesDirectory
        let discovered = await Task.detached { FontDiscovery.enumerate(root: root, location: .google) }.value
        await model.catalog.index(discovered, scope: .locations([FontLocation.google.storageKey]), jobs: nil, title: "Google Fonts")
    }
}

/// Adobe Fonts (read-only) source state.
@MainActor
@Observable
final class AdobeFontsStore {
    private(set) var status: AdobeFontsDiscovery.Status = .creativeCloudNotFound
    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private var watcher: FileSystemWatcher?
    @ObservationIgnored let discovery = AdobeFontsDiscovery()

    func refresh() async {
        guard let model else { return }
        let discovery = self.discovery
        let (status, files) = await Task.detached { discovery.discover() }.value
        self.status = status
        await model.catalog.index(files, scope: .locations([FontLocation.adobe.storageKey]), jobs: nil, title: "Adobe Fonts")
        if watcher == nil, FileManager.default.fileExists(atPath: discovery.coreSyncRoot.path) {
            let watcher = FileSystemWatcher(paths: [discovery.coreSyncRoot.path], debounce: 2) { [weak self] _ in
                Task { @MainActor in await self?.refresh() }
            }
            watcher.start()
            self.watcher = watcher
        }
    }
}

/// Icon collections: downloaded open-source sets plus symbol fonts already in the catalog.
@MainActor
@Observable
final class IconFontStore {
    private(set) var downloadedCollections: [IconCollection] = []
    private(set) var downloading: Set<String> = []
    private(set) var glyphs: [String: [IconGlyph]] = [:]

    @ObservationIgnored let service: IconFontService
    @ObservationIgnored weak var model: AppModel?

    init(service: IconFontService) {
        self.service = service
    }

    func load() async {
        downloadedCollections = await service.downloadedCollections()
    }

    /// All collections: downloaded ones first, then icon/symbol fonts in the catalog.
    var collections: [IconCollection] {
        var result = downloadedCollections
        guard let catalog = model?.catalog else { return result }
        var seenFamilies = Set<String>()
        let catalogIcons = catalog.faces.values
            .filter { $0.isIconFont && !$0.format.isWebFont }
            .sorted { $0.familyName.localizedStandardCompare($1.familyName) == .orderedAscending }
        for face in catalogIcons where seenFamilies.insert(face.familyKey + face.styleName).inserted {
            result.append(IconCollection(id: "face:\(face.id.uuidString)", name: face.styleName == "Regular" ? face.familyName : "\(face.familyName) \(face.styleName)", origin: .catalog(face.id), fileURL: face.fileURL, faceIndex: face.faceIndex, license: face.licenseSummary ?? String(localized: "See font info"), attribution: face.manufacturer ?? face.designer ?? face.location.displayName, sourceURL: nil))
        }
        return result
    }

    func loadGlyphs(_ collection: IconCollection) async {
        guard glyphs[collection.id] == nil else { return }
        glyphs[collection.id] = await service.glyphs(for: collection)
    }

    func download(_ collection: DownloadableIconCollection) async {
        guard let model, !downloading.contains(collection.id) else { return }
        downloading.insert(collection.id)
        let jobID = model.jobs.begin(.downloading, title: String(localized: "Downloading \(collection.name)"))
        defer {
            downloading.remove(collection.id)
            model.jobs.end(jobID)
        }
        do {
            _ = try await service.download(collection)
            downloadedCollections = await service.downloadedCollections()
            model.jobs.showToast(String(localized: "Added \(collection.name)"), symbol: "square.grid.3x3.fill")
        } catch {
            model.jobs.presentedResult = BatchResult(title: String(localized: "Download Icon Collection"), failed: [.init(name: collection.name, reason: error.localizedDescription)])
        }
    }

    func remove(_ id: String) async {
        try? await service.remove(id)
        glyphs[id] = nil
        downloadedCollections = await service.downloadedCollections()
    }
}

/// Preview presets: built-ins plus user presets, persisted in defaults.
@MainActor
@Observable
final class PreviewPresetStore {
    private(set) var customPresets: [PreviewPreset] = []

    init() {
        if let data = UserDefaults.fontwell.data(forKey: SettingsKey.customPresets), let presets = try? JSONDecoder().decode([PreviewPreset].self, from: data) {
            customPresets = presets
        }
    }

    var allPresets: [PreviewPreset] { PreviewPreset.builtIns + customPresets }

    func preset(_ id: UUID) -> PreviewPreset? { allPresets.first { $0.id == id } }

    @discardableResult
    func add(name: String, text: String) -> PreviewPreset {
        let preset = PreviewPreset(id: UUID(), name: name, text: text, isBuiltIn: false)
        customPresets.append(preset)
        persist()
        return preset
    }

    func update(_ preset: PreviewPreset) {
        guard let index = customPresets.firstIndex(where: { $0.id == preset.id }) else { return }
        customPresets[index] = preset
        persist()
    }

    func delete(_ id: UUID) {
        customPresets.removeAll { $0.id == id }
        persist()
    }

    func move(from source: IndexSet, to destination: Int) {
        customPresets.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(customPresets) {
            UserDefaults.fontwell.set(data, forKey: SettingsKey.customPresets)
        }
    }
}
