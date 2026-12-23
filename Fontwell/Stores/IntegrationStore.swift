import AppKit
import Foundation
import Observation

/// A Missing Fonts sheet session.
struct MissingFontSession: Identifiable, Equatable {
    var id = UUID()
    var appName: String
    var documentName: String?
    var documentPath: String?
    var resolutions: [MissingFontResolution]
    var note: String?
    var reloadHint: String?
}

/// Installed state of an integration's target app.
struct InstalledApp: Equatable, Sendable {
    var bundleIdentifier: String
    var url: URL
    var version: String?
}

/// Integrations: per-app adapters, Automation permission state, auto-activation on app switch,
/// manual checks, Apply Font, and `fontwell://` connector requests.
@MainActor
@Observable
final class IntegrationStore {
    let descriptors = IntegrationCatalog.descriptors()
    private(set) var installed: [String: InstalledApp] = [:]
    private(set) var permissions: [String: AutomationPermission] = [:]
    private(set) var diagnostics: [String: String] = [:]
    private(set) var enabled: Set<String> = []
    var session: MissingFontSession?
    private(set) var isScanning = false
    private(set) var lastTargetApp: NSRunningApplication?

    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private var lastScanned: [String: String] = [:]
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var permissionTask: Task<Void, Never>?

    init() {
        if let stored = UserDefaults.fontwell.stringArray(forKey: SettingsKey.enabledIntegrations) {
            enabled = Set(stored)
        }
    }

    // MARK: Setup

    func start() {
        refreshInstalled()
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.applicationActivated(app) }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                guard let self, let bundleID, self.descriptor(forBundleIdentifier: bundleID) != nil else { return }
                self.refreshPermissions()
            }
        })
        if let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier != Bundle.main.bundleIdentifier {
            lastTargetApp = front
        }
    }

    func refreshInstalled() {
        var result: [String: InstalledApp] = [:]
        for descriptor in descriptors {
            for bundleID in descriptor.bundleIdentifiers {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                    let version = Bundle(url: url)?.infoDictionary?["CFBundleShortVersionString"] as? String
                    result[descriptor.id] = InstalledApp(bundleIdentifier: bundleID, url: url, version: version)
                    break
                }
            }
        }
        installed = result
        refreshPermissions()
    }

    /// Checks Automation permission for installed adapters. `AEDeterminePermissionToAutomateTarget`
    /// can block while a target app is launching, so it always runs off the main actor.
    func refreshPermissions() {
        let targets = descriptors.filter { $0.permission == .automation }.compactMap { descriptor in
            installed[descriptor.id].map { (descriptor.id, $0.bundleIdentifier) }
        }
        permissionTask?.cancel()
        permissionTask = Task { [weak self] in
            let result = await Task.detached(priority: .utility) {
                var result: [String: AutomationPermission] = [:]
                for (id, bundleID) in targets { result[id] = AutomationPermissions.check(bundleID) }
                return result
            }.value
            guard !Task.isCancelled else { return }
            self?.permissions = result
        }
    }

    func descriptor(_ id: String) -> IntegrationDescriptor? { descriptors.first { $0.id == id } }

    func descriptor(forBundleIdentifier bundleID: String) -> IntegrationDescriptor? {
        descriptors.first { $0.bundleIdentifiers.contains(bundleID) }
    }

    func isEnabled(_ id: String) -> Bool { enabled.contains(id) }

    /// Enabling an Automation adapter asks for permission right away (the user just asked for it),
    /// after Settings has explained why.
    func setEnabled(_ id: String, _ value: Bool) {
        if value { enabled.insert(id) } else { enabled.remove(id) }
        UserDefaults.fontwell.set(Array(enabled).sorted(), forKey: SettingsKey.enabledIntegrations)
        if value, let descriptor = descriptor(id), descriptor.permission == .automation, let app = installed[id] {
            Task.detached {
                _ = AutomationPermissions.check(app.bundleIdentifier, askIfNeeded: true)
                await MainActor.run { self.refreshPermissions() }
            }
        }
    }

    func requestPermission(_ id: String) {
        guard let app = installed[id] else { return }
        Task.detached {
            let status = AutomationPermissions.check(app.bundleIdentifier, askIfNeeded: true)
            await MainActor.run {
                self.refreshPermissions()
                if status == .appNotRunning {
                    self.diagnostics[id] = String(localized: "Open \(app.url.deletingPathExtension().lastPathComponent) first, then request permission again.")
                }
            }
        }
    }

    /// macOS can only show the Automation prompt while the target app is running. If it isn't,
    /// open it in the background first (the user asked for this explicitly), then ask.
    func requestPermissionLaunchingIfNeeded(_ id: String) {
        guard let app = installed[id] else { return }
        enabled.insert(id)
        UserDefaults.fontwell.set(Array(enabled).sorted(), forKey: SettingsKey.enabledIntegrations)
        let isRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleIdentifier).isEmpty
        guard !isRunning else { requestPermission(id); return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: app.url, configuration: configuration) { _, _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                self.requestPermission(id)
            }
        }
    }

    /// Runs a harmless check: app installed, running, permission, and a read-only script call.
    func runDiagnostics(_ id: String) async {
        guard let descriptor = descriptor(id) else { return }
        var lines: [String] = []
        guard let app = installed[id] else {
            diagnostics[id] = String(localized: "\(descriptor.name) isn't installed on this Mac.")
            return
        }
        lines.append(String(localized: "Installed: version \(app.version ?? "unknown")"))
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleIdentifier).isEmpty
        lines.append(running ? String(localized: "Running: yes") : String(localized: "Running: no (open it to test scripting)"))
        if descriptor.permission == .automation {
            let bundleID = app.bundleIdentifier
            let permission = await Task.detached { AutomationPermissions.check(bundleID) }.value
            lines.append(String(localized: "Automation permission: \(permission.title)"))
            if running && permission == .granted {
                do {
                    let name = try await AppleScriptRunner(timeout: 6).run("tell application id \"\(app.bundleIdentifier)\" to return name")
                    lines.append(String(localized: "Scripting responded: \(name)"))
                } catch {
                    lines.append(String(localized: "Scripting failed: \(error.localizedDescription)"))
                }
            }
        }
        lines.append(String(localized: "Status: \(descriptor.verification.title)"))
        diagnostics[id] = lines.joined(separator: "\n")
        refreshPermissions()
    }

    // MARK: Auto activation

    private func applicationActivated(_ app: NSRunningApplication?) {
        guard let app, app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        lastTargetApp = app
        let defaults = UserDefaults.fontwell
        guard defaults.bool(SettingsKey.autoActivationEnabled, default: false), !defaults.bool(SettingsKey.autoActivationPaused, default: false) else { return }
        guard let bundleID = app.bundleIdentifier, let descriptor = descriptor(forBundleIdentifier: bundleID), isEnabled(descriptor.id), descriptor.capabilities.contains(.missingFonts), descriptor.permission == .automation else { return }
        Task {
            let granted = await Task.detached { AutomationPermissions.check(bundleID) == .granted }.value
            guard granted else { return }
            await scan(descriptor, automatic: true)
        }
    }

    /// Manual check of the frontmost supported app (menu command or global shortcut).
    func checkFrontmostApp() async {
        guard let app = lastTargetApp, let bundleID = app.bundleIdentifier else {
            model?.jobs.showToast(String(localized: "Switch to a supported app, then check again."), symbol: "questionmark.app", warning: true)
            return
        }
        guard let descriptor = descriptor(forBundleIdentifier: bundleID), descriptor.capabilities.contains(.missingFonts), descriptor.permission == .automation else {
            model?.jobs.showToast(String(localized: "\(app.localizedName ?? "This app") has no missing-font adapter. Use File › Check Document for Missing Fonts…"), symbol: "questionmark.app", warning: true)
            return
        }
        await scan(descriptor, automatic: false)
    }

    func scan(_ descriptor: IntegrationDescriptor, automatic: Bool) async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }
        let adapter = IntegrationCatalog.adapter(for: descriptor)
        do {
            let scan = try await adapter.scanFrontDocument()
            let documentKey = scan.documentPath ?? scan.documentName ?? ""
            if automatic {
                // Don't re-check the same document every time the user switches back to the app.
                if lastScanned[descriptor.id] == documentKey, !documentKey.isEmpty { return }
                lastScanned[descriptor.id] = documentKey
            }
            await present(scan, automatic: automatic, reloadHint: nil)
        } catch {
            if !automatic {
                model?.jobs.presentedResult = BatchResult(title: String(localized: "Check \(descriptor.name)"), failed: [.init(name: descriptor.name, reason: error.localizedDescription)])
            } else {
                Log.integrations.info("Automatic scan skipped: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Resolves requests and either shows the sheet or (Silent Mode) activates unique exact matches.
    func present(_ scan: MissingFontScan, automatic: Bool, reloadHint: String?) async {
        guard let model else { return }
        let resolutions = MissingFontResolver.resolve(scan.requests, catalog: model.catalog.snapshot, activation: model.activation.snapshot, remembered: model.organization.rememberedMappings)
        let needing = resolutions.filter { $0.state != .alreadyAvailable }
        if needing.isEmpty {
            if !automatic {
                model.jobs.showToast(String(localized: "No missing fonts in \(scan.documentName ?? scan.appName)"))
            }
            return
        }
        let silent = UserDefaults.fontwell.bool(SettingsKey.autoActivationSilent, default: false)
        if silent {
            let plan = MissingFontResolver.silentActivations(resolutions)
            if !plan.activate.isEmpty {
                let faces = model.catalog.faces(withIDs: plan.activate)
                let owner = ClaimOwner.missingFont(app: scan.appName, document: scan.documentPath ?? scan.documentName ?? "")
                let entireFamily = UserDefaults.fontwell.bool(SettingsKey.autoActivationEntireFamily, default: false)
                await model.activation.activate(faces, owner: owner, entireFamily: entireFamily, presentResult: false)
            }
            if plan.needsAttention.isEmpty {
                model.jobs.showToast(String(localized: "Activated \(plan.activate.count) missing fonts for \(scan.documentName ?? scan.appName)"), symbol: "wand.and.stars")
                return
            }
            session = MissingFontSession(appName: scan.appName, documentName: scan.documentName, documentPath: scan.documentPath, resolutions: plan.needsAttention, note: String(localized: "Unique exact matches were activated automatically. These need your decision."), reloadHint: reloadHint)
        } else {
            session = MissingFontSession(appName: scan.appName, documentName: scan.documentName, documentPath: scan.documentPath, resolutions: needing, note: scan.note, reloadHint: reloadHint)
        }
        NSApp.activate()
    }

    /// Activates the chosen matches from the Missing Fonts sheet.
    func activate(_ session: MissingFontSession) async {
        guard let model else { return }
        var faces: [FontFace] = []
        for resolution in session.resolutions where !resolution.ignored {
            guard let chosen = resolution.chosen, let face = model.catalog.face(chosen) else { continue }
            faces.append(face)
            if resolution.remember {
                model.organization.remember(RememberedMapping(app: session.appName, document: session.documentPath ?? session.documentName, requestedName: resolution.request.displayName, reference: FaceReference(face: face)))
            }
        }
        self.session = nil
        guard !faces.isEmpty else { return }
        let owner = ClaimOwner.missingFont(app: session.appName, document: session.documentPath ?? session.documentName ?? "")
        let entireFamily = UserDefaults.fontwell.bool(SettingsKey.autoActivationEntireFamily, default: false)
        let result = await model.activation.activate(faces, owner: owner, entireFamily: entireFamily)
        if result.isCompleteSuccess, let hint = session.reloadHint {
            model.jobs.showToast(hint, symbol: "arrow.clockwise")
        }
    }

    // MARK: Document check

    func checkDocument(_ url: URL) async {
        do {
            let references = try await Task.detached { try DocumentFontParser.fonts(in: url) }.value
            let adapter = DescriptorOnlyAdapter(descriptor: descriptor("documents")!)
            let requests = adapter.requests(from: references, appName: String(localized: "Document"), document: url.path)
            let embedded = references.filter(\.isEmbedded).count
            var note = String(localized: "\(references.count) fonts referenced.")
            if embedded > 0 { note += " " + String(localized: "\(embedded) are embedded in the file and don't need activation.") }
            await present(MissingFontScan(appName: url.lastPathComponent, documentName: url.lastPathComponent, documentPath: url.path, requests: requests, note: note), automatic: false, reloadHint: nil)
        } catch {
            model?.jobs.presentedResult = BatchResult(title: String(localized: "Check Document"), failed: [.init(name: url.lastPathComponent, reason: error.localizedDescription)])
        }
    }

    // MARK: Apply font

    var applyTargetDescriptor: IntegrationDescriptor? {
        guard let bundleID = lastTargetApp?.bundleIdentifier, let descriptor = descriptor(forBundleIdentifier: bundleID), descriptor.capabilities.contains(.applyFont) else { return nil }
        return descriptor
    }

    func applyFont(_ face: FontFace) async {
        guard let model else { return }
        guard let descriptor = applyTargetDescriptor, let app = lastTargetApp else {
            model.jobs.showToast(String(localized: "Switch to a supported app (Word, PowerPoint, Excel, Keynote, Pages, Numbers or Pixelmator Pro), select text, then choose Apply Font."), symbol: "character.cursor.ibeam", warning: true)
            return
        }
        if !isEnabled(descriptor.id) { setEnabled(descriptor.id, true) }
        if !model.activation.state(for: face).isActive {
            let result = await model.activation.activate([face], presentResult: true)
            guard result.failed.isEmpty, !result.succeeded.isEmpty || model.activation.state(for: face).isActive else { return }
        }
        do {
            let message = try await IntegrationCatalog.adapter(for: descriptor).applyFont(ApplyFontRequest(postScriptName: face.postScriptName, familyName: face.familyName, styleName: face.styleName, fullName: face.fullName))
            model.organization.recordUse([face.metadataKey])
            model.jobs.showToast(message.isEmpty ? String(localized: "Applied \(face.fullName)") : message, symbol: "character.cursor.ibeam")
            app.activate()
        } catch {
            model.jobs.presentedResult = BatchResult(title: String(localized: "Apply Font"), failed: [.init(name: "\(face.fullName) → \(descriptor.name)", reason: error.localizedDescription)])
        }
    }

    // MARK: Connector URLs

    func handle(_ url: URL) async {
        guard let model else { return }
        do {
            switch try ConnectorURLParser.parse(url) {
            case .missingFonts(let app, let document, let requests):
                let scan = MissingFontScan(appName: app, documentName: document, documentPath: nil, requests: requests, note: nil)
                let hint = app.lowercased().contains("figma") ? String(localized: "Fonts activated. In Figma, reopen the file (or use Plugins › Fontwell Connector › Check Again) so Figma picks them up.") : nil
                // Connector requests may list fonts Figma already has; filter those that are available.
                let filtered = MissingFontScan(appName: scan.appName, documentName: scan.documentName, documentPath: nil, requests: requests.filter { request in
                    if let ps = request.postScriptName { return !model.activation.snapshot.availablePostScriptNames.contains(ps) }
                    return true
                }, note: nil)
                await present(filtered, automatic: false, reloadHint: hint)
            case .show(let ps):
                model.pendingReveal = ps
                NSApp.activate()
            }
        } catch {
            model.jobs.report(ActionableIssue(severity: .warning, title: String(localized: "Ignored a connector request"), detail: error.localizedDescription, whatFontwellDid: String(localized: "Nothing was activated."), nextAction: String(localized: "If you use the Figma plug-in, update it from Integrations/FigmaPlugin.")))
        }
    }
}
