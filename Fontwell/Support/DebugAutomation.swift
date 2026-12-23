#if DEBUG
import AppKit
import SwiftUI

/// DEBUG-only automation used by `script/build_and_run.sh --verify` and development checks.
/// Listens for distributed notifications named `app.fontwell.debug` carrying a `cmd` and
/// arguments, performs the action, and writes a JSON reply to `reply` (a path) if given.
/// Compiled out of Release builds.
@MainActor
enum DebugAutomation {
    static weak var workspace: WorkspaceState?
    private static var model: AppModel?

    static func install(model: AppModel) {
        self.model = model
        // AppKit suspends distributed notifications while the app is inactive; keep this DEBUG
        // channel live so verification can drive Fontwell while another app is frontmost.
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            DistributedNotificationCenter.default().suspended = false
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("app.fontwell.debug"), object: nil, queue: .main) { note in
            let info = (note.userInfo as? [String: String]) ?? [:]
            MainActor.assumeIsolated {
                _ = Task { await handle(info) }
            }
        }
    }

    private static func reply(_ info: [String: String], _ payload: [String: Any]) {
        guard let path = info["reply"], path.hasPrefix(NSTemporaryDirectory()) || path.hasPrefix("/tmp") || path.hasPrefix("/private/tmp") || path.contains("/scratchpad/") || path.contains("/build/") else { return }
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
        }
    }

    static func handle(_ info: [String: String]) async {
        guard let model else { return }
        let command = info["cmd"] ?? ""
        let argument = info["arg"] ?? ""
        let workspace = self.workspace
        switch command {
        case "select":
            workspace?.sidebarSelection = sidebarItem(argument, model: model)
        case "view":
            UserDefaults.fontwell.set(argument, forKey: SettingsKey.viewMode)
        case "search":
            workspace?.searchText = argument
        case "searchOpen":
            workspace?.isSearchOpen = argument == "1"
        case "searchAll":
            workspace?.searchAllSources = argument == "1"
        case "category":
            if let category = FontCategory(rawValue: argument) { workspace?.filters.categories = [category] } else { workspace?.filters = QuickFilters() }
        case "filterPanel":
            workspace?.showFilterPanel = argument == "1"
        case "selectFamily":
            if let family = workspace?.result.families.first(where: { $0.name == argument }) ?? (argument.isEmpty ? workspace?.result.families.first : nil) {
                workspace?.selection = [.family(family.id)]
                workspace?.focusedFaceID = family.representativeID
                workspace?.scrollToFamily = family.id
            }
        case "selectAll":
            if let workspace { workspace.selectAll(workspace.orderedItems(expandFamilies: false, catalog: model.catalog)) }
        case "inspectorTab":
            UserDefaults.fontwell.set(argument, forKey: SettingsKey.inspectorTab)
        case "reduceTransparency":
            UserDefaults.fontwell.set(argument == "1", forKey: DebugAccessibility.reduceTransparencyKey)
        case "increaseContrast":
            UserDefaults.fontwell.set(argument == "1", forKey: DebugAccessibility.increaseContrastKey)
        case "appearance":
            UserDefaults.fontwell.set(argument, forKey: SettingsKey.appearance)
        case "previewText":
            UserDefaults.fontwell.set(argument, forKey: SettingsKey.previewText)
        case "previewSize":
            UserDefaults.fontwell.set(Double(argument) ?? 36, forKey: SettingsKey.previewSize)
        case "expand":
            UserDefaults.fontwell.set(argument == "1", forKey: SettingsKey.expandFamilies)
        case "activate", "temporary", "deactivate":
            let faces = workspace?.selectedFaces(in: model.catalog) ?? []
            let result: BatchResult
            if command == "deactivate" {
                result = await model.activation.deactivate(faces, presentResult: false)
            } else {
                result = await model.activation.activate(faces, temporary: command == "temporary", presentResult: false)
            }
            reply(info, ["succeeded": result.succeeded, "skipped": result.skipped.map { "\($0.name): \($0.reason)" }, "failed": result.failed.map { "\($0.name): \($0.reason)" }])
            return
        case "createLibrary":
            let id = await model.libraries.createLibrary(name: argument, at: info["dir"].map { URL(fileURLWithPath: $0) })
            reply(info, ["id": id?.uuidString ?? ""])
            return
        case "import":
            // arg: path; lib: library name
            guard let library = model.libraries.libraries.first(where: { $0.name == info["lib"] }) else { reply(info, ["error": "no library"]); return }
            let candidates = await ImportPreparer.prepare([URL(fileURLWithPath: argument)])
            var options = ImportOptions()
            options.destinationLibrary = library.id
            options.activateAfterImport = info["activate"] == "1"
            let plan = ImportPlanner.plan(candidates, existing: model.libraries.contents[library.id]?.fonts ?? [], options: options)
            let result = await model.libraries.importPrepared(plan, options: options)
            reply(info, ["added": result?.added.count ?? -1, "sets": result?.createdSets.map(\.name) ?? [], "dispositions": plan.map(\.disposition.summary)])
            return
        case "addFolder":
            let id = await model.folders.addFolder(URL(fileURLWithPath: argument))
            reply(info, ["id": id?.uuidString ?? ""])
            return
        case "removeFolder":
            if let folder = model.folders.folders.first(where: { $0.path == argument || $0.name == argument }) { await model.folders.removeFolder(folder.id) }
        case "closeLibrary":
            if let library = model.libraries.libraries.first(where: { $0.name == argument }) { await model.libraries.close(library.id) }
        case "openURL":
            if let url = URL(string: argument) { model.open([url]) }
        case "checkDocument":
            await model.integrations.checkDocument(URL(fileURLWithPath: argument))
        case "dismissSheets":
            model.integrations.session = nil
            model.jobs.presentedResult = nil
            model.pendingImport = nil
            model.showOnboarding = false
            workspace?.editingSmartFilter = nil
            workspace?.newLibraryPrompt = false
        case "onboardingSnapshots":
            // arg: output directory. Renders every onboarding page in light and dark.
            let files = (try? FontwellOnboarding.writeSnapshots(model: model, to: URL(fileURLWithPath: argument))) ?? []
            reply(info, ["files": files.map(\.lastPathComponent)])
            return
        case "goTo":
            workspace?.showCollections = argument == "1"
        case "sheet":
            // arg: newSmartFilter, newLibrary, presets, or empty to close.
            switch argument {
            case "newSmartFilter": workspace?.editingSmartFilter = SmartFilter(name: "", root: FilterGroup(match: .all, children: []))
            case "newLibrary": workspace?.newLibraryPrompt = true
            case "presets": workspace?.presentingPresetEditor = true
            default:
                workspace?.editingSmartFilter = nil
                workspace?.newLibraryPrompt = false
                workspace?.presentingPresetEditor = false
            }
        case "componentSnapshots":
            // arg: output directory. Every Fontwell control in Light and Dark.
            let files = (try? ComponentGallery.writeSnapshots(to: URL(fileURLWithPath: argument))) ?? []
            reply(info, ["files": files.map(\.lastPathComponent)])
            return
        case "onboarding":
            model.showOnboarding = argument == "1"
            UserDefaults.fontwell.set(argument != "1", forKey: SettingsKey.onboardingComplete)
        case "tag":
            let faces = workspace?.selectedFaces(in: model.catalog) ?? []
            if let tag = model.organization.ensureTag(path: argument) { model.organization.setTag(tag.id, on: faces.map(\.metadataKey), assigned: true) }
        case "star":
            let faces = workspace?.selectedFaces(in: model.catalog) ?? []
            model.organization.setFavorite(faces.map(\.metadataKey), true)
        case "addToSet":
            let faces = workspace?.selectedFaces(in: model.catalog) ?? []
            if let set = model.libraries.allSets.values.first(where: { $0.name == argument }) {
                await model.libraries.add(faces, toSet: set.id)
            } else if let library = model.libraries.writableLibraries.first(where: { $0.name == info["lib"] }) ?? model.libraries.writableLibraries.first {
                await model.libraries.createSet(name: argument, in: library.id, members: faces.map(FaceReference.init))
            }
        case "smartFilter":
            // arg: name; field/op/value
            let rule = FilterRule(field: FilterField(rawValue: info["field"] ?? "") ?? .family, op: FilterOperator(rawValue: info["op"] ?? ""), value: info["value"] ?? "")
            let filter = SmartFilter(name: argument, root: FilterGroup(match: .all, children: [.rule(rule)]))
            model.organization.saveSmartFilter(filter)
        case "appSet":
            // arg: bundle id; name
            let faces = workspace?.selectedFaces(in: model.catalog) ?? []
            let appSet = AppSet(name: info["name"] ?? argument, bundleIdentifier: argument, appName: info["name"] ?? argument, appPath: NSWorkspace.shared.urlForApplication(withBundleIdentifier: argument)?.path, members: faces.map(FaceReference.init))
            model.organization.saveAppSet(appSet)
            await model.activation.reconcileAppSets()
        case "reconcile":
            await model.activation.reconcileAppSets()
        case "openDetail":
            if let face = workspace?.inspectedFace(in: model.catalog) {
                DebugOpenWindow.request = face.id
            }
        case "openWindow":
            DebugOpenWindow.shared.windowID = argument
        case "windowSize":
            let parts = argument.split(separator: "x").compactMap { Double($0) }
            let target = info["window"] ?? "main"
            if parts.count == 2, let window = NSApp.windows.first(where: { $0.identifier?.rawValue.contains(target) == true || (target == "main" && $0.title == "Fontwell") }) {
                var frame = window.frame
                frame.size = CGSize(width: parts[0], height: parts[1])
                window.setFrame(frame, display: true, animate: false)
            }
        case "settings":
            if !argument.isEmpty { UserDefaults.fontwell.set(argument, forKey: "settings.selectedTab") }
            SettingsOpener.open()
        case "closeSettings":
            NSApp.windows.filter { $0.identifier?.rawValue.contains("Settings") == true || $0.title.contains("Settings") || $0.title == "General" }.forEach { $0.close() }
        case "googleRefresh":
            model.google.refresh()
        case "downloadGoogle":
            if let family = model.google.families.first(where: { $0.family == argument }) { await model.google.download(family) }
        case "downloadIcons":
            if let collection = DownloadableIconCollection.all.first(where: { $0.id == argument }) { await model.icons.download(collection) }
        case "windows":
            let windows = NSApp.windows.filter(\.isVisible).map { ["title": $0.title, "id": String($0.windowNumber), "identifier": $0.identifier?.rawValue ?? "", "frame": NSStringFromRect($0.frame)] }
            reply(info, ["windows": windows])
            return
        case "demoJob":
            // Shows a sample progress job (for reviewing the activity UI without any network).
            let id = model.jobs.begin(.downloading, title: "Downloading DM Sans", total: 74) {}
            model.jobs.update(id, completed: 9)
            Task { try? await Task.sleep(for: .seconds(Double(argument) ?? 8)); model.jobs.end(id) }
        case "quit":
            reply(info, ["quitting": true])
            NSApp.terminate(nil)
            return
        default:
            break
        }
        // Allow the UI to settle, then report state.
        try? await Task.sleep(for: .milliseconds(Int(info["wait"] ?? "400") ?? 400))
        reply(info, state(model: model, workspace: workspace))
    }

    static func state(model: AppModel, workspace: WorkspaceState?) -> [String: Any] {
        let inspected = workspace.flatMap { $0.inspectedFace(in: model.catalog) }
        return [
            "faces": model.catalog.faceCount,
            "files": model.catalog.files.count,
            "issueFiles": model.catalog.issueFiles.count,
            "families": workspace?.result.families.count ?? 0,
            "resultFaces": workspace?.result.faceCount ?? 0,
            "firstFamilies": Array((workspace?.result.families ?? []).prefix(12).map(\.name)),
            "selection": workspace?.selection.count ?? 0,
            "inspected": inspected.map { "\($0.fullName) [\(model.activation.state(for: $0).rawValue)]" } ?? "",
            "sidebar": String(describing: workspace?.sidebarSelection),
            "libraries": model.libraries.libraries.map { "\($0.name) (\($0.fontCount), \($0.status.rawValue), sets: \($0.sets.map(\.name).joined(separator: "|")))" },
            "folders": model.folders.folders.map { "\($0.name) \($0.status.rawValue)" },
            "tags": model.organization.tags.map(\.name),
            "smartFilters": model.organization.smartFilters.map(\.name),
            "appSets": model.organization.appSets.map { "\($0.name): \($0.lastResult ?? "-") claimed=\(model.activation.appSetRuntime[$0.id]?.isClaimed == true)" },
            "ownedPaths": model.activation.snapshot.ownedPaths.map { "\(URL(fileURLWithPath: $0.key).lastPathComponent) temp=\($0.value)" },
            "jobs": model.jobs.jobs.map(\.title),
            "issues": model.jobs.issues.map { "\($0.title): \($0.detail)" },
            "toast": model.jobs.toast?.message ?? "",
            "presentedResult": model.jobs.presentedResult.map { "\($0.title): \($0.summary) failed=\($0.failed.map(\.reason))" } ?? "",
            "missingSession": model.integrations.session.map { $0.resolutions.map { "\($0.request.displayName)=\($0.state)" } } ?? [],
            "googleFamilies": model.google.families.count,
            "googleDownloaded": Array(model.google.downloaded),
            "iconCollections": model.icons.collections.map(\.name),
            "phase": String(describing: model.phase),
            "indexing": model.catalog.isIndexing,
        ]
    }

    static func sidebarItem(_ value: String, model: AppModel) -> SidebarItem {
        let parts = value.split(separator: ":", maxSplits: 1).map(String.init)
        let name = parts.count > 1 ? parts[1] : ""
        switch parts.first ?? "" {
        case "overview": return .overview
        case "system": return .systemFonts
        case "active": return .active
        case "starred": return .starred
        case "recents": return .recents
        case "google": return .google
        case "adobe": return .adobe
        case "icons": return .icons
        case "smartFilters": return .smartFilters
        case "library": return model.libraries.libraries.first { $0.name == name }.map { .library($0.id) } ?? .allFonts
        case "set": return model.libraries.allSets.values.first { $0.name == name }.map { .set($0.id) } ?? .allFonts
        case "folder": return model.folders.folders.first { $0.name == name }.map { .folder($0.id, subpath: nil) } ?? .allFonts
        case "tag": return model.organization.tags.first { $0.name == name }.map { .tag($0.id) } ?? .allFonts
        case "smartFilter": return model.organization.smartFilters.first { $0.name == name }.map { .smartFilter($0.id) } ?? .allFonts
        case "appSet": return model.organization.appSets.first { $0.name == name }.map { .appSet($0.id) } ?? .allFonts
        default: return .allFonts
        }
    }
}

/// Lets the debug hook ask the workspace to open a detail window (openWindow needs a view).
@MainActor
@Observable
final class DebugOpenWindow {
    static var request: UUID? {
        get { shared.request }
        set { shared.request = newValue }
    }
    static let shared = DebugOpenWindow()
    var request: UUID?
    var windowID: String?
}
#endif
