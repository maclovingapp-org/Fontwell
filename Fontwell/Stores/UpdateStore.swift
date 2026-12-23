import Foundation
import Observation
import Sparkle

/// Automatic updates through Sparkle 2, fed by macloving.app. Sparkle checks at launch and once a
/// day, verifies each update's EdDSA signature and Developer ID signature, and shows its own update
/// window. Nothing here asks macOS for extra permissions.
@MainActor
@Observable
final class UpdateStore {
    @ObservationIgnored private var controller: SPUStandardUpdaterController!
    @ObservationIgnored private let delegate = UpdaterDelegate()
    @ObservationIgnored weak var jobs: JobCenter?

    let currentVersion: String
    let currentBuild: Int
    private(set) var lastChecked: Date?
    private(set) var availableVersion: String?

    init(bundle: Bundle = .main) {
        let info = bundle.infoDictionary ?? [:]
        currentVersion = info["CFBundleShortVersionString"] as? String ?? "0"
        currentBuild = (info["CFBundleVersion"] as? String).flatMap(Int.init) ?? 0
        delegate.owner = self
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: delegate, userDriverDelegate: nil)
        lastChecked = controller.updater.lastUpdateCheckDate
    }

    var isConfigured: Bool {
        let feed = (Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String) ?? ""
        let key = (Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String) ?? ""
        return !feed.isEmpty && !key.isEmpty
    }

    func start() {
        guard isConfigured, !AppEnvironment.isRunningUnitTests else { return }
        controller.startUpdater()
    }

    var canCheck: Bool { controller.updater.canCheckForUpdates }

    /// Shows Sparkle's update window: progress, then the new version's notes or "up to date".
    func check() {
        controller.checkForUpdates(nil)
        lastChecked = Date()
    }

    var automaticallyChecks: Bool {
        get { access(keyPath: \.automaticallyChecks); return controller.updater.automaticallyChecksForUpdates }
        set { withMutation(keyPath: \.automaticallyChecks) { controller.updater.automaticallyChecksForUpdates = newValue } }
    }

    var automaticallyDownloads: Bool {
        get { access(keyPath: \.automaticallyDownloads); return controller.updater.automaticallyDownloadsUpdates }
        set { withMutation(keyPath: \.automaticallyDownloads) { controller.updater.automaticallyDownloadsUpdates = newValue } }
    }

    /// Beta versions (tags like v1.4.0-beta.1) come from Macloving's "beta" channel. Same key as MaclovingKit.
    var betaUpdates: Bool = UserDefaults.standard.bool(forKey: "macloving.betaUpdates") {
        didSet { UserDefaults.standard.set(betaUpdates, forKey: "macloving.betaUpdates") }
    }

    fileprivate func found(version: String) { availableVersion = version }
}

private final class UpdaterDelegate: NSObject, SPUUpdaterDelegate {
    weak var owner: UpdateStore?

    nonisolated func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        MainActor.assumeIsolated { owner?.betaUpdates == true ? ["beta"] : [] }
    }

    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        Task { @MainActor [weak self] in self?.owner?.found(version: version) }
    }
}
