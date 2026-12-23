import AppKit
import MaclovingAbout
import SwiftUI

/// Standard macOS menus. Enablement follows the focused window's selection via `FocusedValues`.
struct FontwellCommands: Commands {
    var model: AppModel
    @FocusedValue(\.workspace) private var workspace
    @AppStorage(SettingsKey.viewMode, store: .fontwell) private var viewModeRaw = BrowserViewMode.bands.rawValue
    @AppStorage(SettingsKey.previewSize, store: .fontwell) private var previewSize = 36.0
    @AppStorage(SettingsKey.bandsSize, store: .fontwell) private var bandsSize = 72.0
    @AppStorage(SettingsKey.previewText, store: .fontwell) private var previewText = PreviewPreset.defaultText
    @AppStorage(SettingsKey.expandFamilies, store: .fontwell) private var expandFamilies = false
    @AppStorage(SettingsKey.floatOnTop, store: .fontwell) private var floatOnTop = false
    @Environment(\.openWindow) private var openWindow

    private var selectedFaces: [FontFace] { workspace?.selectedFaces(in: model.catalog) ?? [] }

    /// The size commands change the Bands' own size on font pages shown as Bands.
    private var usesBandsSize: Bool {
        guard BrowserViewMode(saved: viewModeRaw) == .bands else { return false }
        switch workspace?.sidebarSelection ?? .allFonts {
        case .overview, .icons, .smartFilters, .appSets: return false
        default: return true
        }
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Library…") { workspace?.newLibraryPrompt = true }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(workspace == nil)
            Button("New Smart Filter…") {
                workspace?.editingSmartFilter = SmartFilter(name: String(localized: "New Smart Filter"), root: FilterGroup(match: .all, children: [.rule(FilterRule(field: .family))]))
            }
            .keyboardShortcut("n", modifiers: [.command, .option])
            .disabled(workspace == nil)
            Button("New App Set…") { if let workspace { newAppSet(model: model, state: workspace) } }
                .disabled(workspace == nil)
            Divider()
            Button("Open Library…") {
                if let url = FilePanels.chooseLibrary() {
                    Task { if let id = await model.libraries.open(url: url) { workspace?.sidebarSelection = .library(id) } }
                }
            }
            .keyboardShortcut("o", modifiers: .command)
            Button("Add Folder…") {
                if let url = FilePanels.chooseFolder(message: String(localized: "Choose a folder of fonts. Fontwell indexes it in place and never copies, moves or deletes its files."), prompt: String(localized: "Add Folder")) {
                    Task { if let id = await model.folders.addFolder(url) { workspace?.sidebarSelection = .folder(id, subpath: nil) } }
                }
            }
            .keyboardShortcut("o", modifiers: [.command, .option])
            Button("Import Fonts…") {
                let urls = FilePanels.chooseFontsOrFolders()
                if !urls.isEmpty { model.pendingImport = .init(urls: urls, destinationLibrary: currentLibrary) }
            }
            .keyboardShortcut("i", modifiers: .command)
            Button("Migration Assistant…") {
                if let url = FilePanels.chooseFolder(message: String(localized: "Choose a folder of fonts or a Suitcase Fusion .fontvault to migrate."), prompt: String(localized: "Migrate")) {
                    model.pendingImport = .init(urls: [url], isMigration: true)
                }
            }
            Divider()
            Button("Check Document for Missing Fonts…") {
                if let url = FilePanels.chooseDocument() { Task { await model.integrations.checkDocument(url) } }
            }
            Button("Check Front App for Missing Fonts") { Task { await model.integrations.checkFrontmostApp() } }
            Divider()
            Button("Export Copies of Selected Fonts…") { FontActionRunner(model: model, state: workspace).exportFonts(selectedFaces) }
                .disabled(selectedFaces.isEmpty)
        }

        CommandGroup(replacing: .textEditing) {
            Button("Select All") {
                if let responder = NSApp.keyWindow?.firstResponder, responder is NSText || responder is NSTextView {
                    NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                } else if let workspace {
                    workspace.selectAll(workspace.orderedItems(expandFamilies: expandFamilies, catalog: model.catalog))
                }
            }
            .keyboardShortcut("a", modifiers: .command)
            Button("Find") { NotificationCenter.default.post(name: .fontwellFocusSearch, object: nil) }
                .keyboardShortcut("f", modifiers: .command)
        }

        CommandMenu("Font") {
            let faces = selectedFaces
            // Only offered when a selected style can actually be turned on (not macOS or Adobe
            // fonts, not ones already active).
            let canActivate = faces.contains { face in
                face.format.canActivate && face.location != .system && face.location != .adobe
                    && [ActivationState.inactive, .conflict].contains(model.activation.state(for: face))
            }
            Button("Activate") { FontActionRunner(model: model, state: workspace).activate(faces) }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!canActivate)
            Button("Activate Temporarily") { FontActionRunner(model: model, state: workspace).activate(faces, temporary: true) }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(!canActivate)
            Button("Deactivate") { FontActionRunner(model: model, state: workspace).deactivate(faces) }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(faces.isEmpty)
            Divider()
            Button(model.integrations.applyTargetDescriptor.map { "Apply to Selection in \($0.name)" } ?? "Apply Font") {
                if let face = workspace?.inspectedFace(in: model.catalog) { FontActionRunner(model: model, state: workspace).apply(face) }
            }
            .keyboardShortcut(.return, modifiers: [.command])
            .disabled(faces.isEmpty)
            Button("Show Details") {
                if let face = workspace?.inspectedFace(in: model.catalog) { openWindow(id: "detail", value: face.id) }
            }
            .keyboardShortcut("y", modifiers: .command)
            .disabled(faces.isEmpty)
            Button(faces.allSatisfy { model.organization.isFavorite($0.metadataKey) } && !faces.isEmpty ? "Remove Star" : "Star") {
                model.organization.toggleFavorite(faces.map(\.metadataKey))
            }
            .keyboardShortcut("d", modifiers: .command)
            .disabled(faces.isEmpty)
            Divider()
            Button("Reveal in Finder") { model.reveal(faces) }
                .keyboardShortcut("r", modifiers: [.command, .shift, .option])
                .disabled(faces.isEmpty)
            Button("Copy PostScript Name") { model.copyNames(faces) }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(faces.isEmpty)
            Divider()
            Button("Remove…") { FontActionRunner(model: model, state: workspace).requestRemoval(faces) }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(faces.isEmpty)
            Divider()
            Button("Deactivate Everything Fontwell Activated") { Task { await model.activation.deactivateAllFontwellActivations() } }
        }

        CommandGroup(after: .toolbar) {
            Picker("Show Fonts As", selection: Binding(get: { BrowserViewMode(saved: viewModeRaw) }, set: { viewModeRaw = $0.rawValue })) {
                ForEach(BrowserViewMode.offered) { mode in Text(mode.title).tag(mode) }
            }
            Toggle("Show Every Style", isOn: $expandFamilies)
                .keyboardShortcut("g", modifiers: .command)
            Menu("Preview Sample") {
                ForEach(model.presets.allPresets.filter { !$0.text.isEmpty }) { preset in
                    Toggle(preset.name, isOn: Binding(get: { previewText == preset.text }, set: { _ in previewText = preset.text }))
                }
                Divider()
                Button("Save Current Text as Sample…") {
                    if let name = TextPrompt.run(title: String(localized: "New Sample"), message: nil, placeholder: String(localized: "Sample name")) {
                        model.presets.add(name: name, text: previewText)
                    }
                }
                .disabled(previewText.isEmpty)
                Button("Edit Samples…") { workspace?.presentingPresetEditor = true }
                    .disabled(workspace == nil)
            }
            Button("Type Your Own Preview Text") { NotificationCenter.default.post(name: .fontwellEditPreview, object: nil) }
                .keyboardShortcut("e", modifiers: .command)
            Button("Larger Preview") {
                if usesBandsSize { bandsSize = min(160, bandsSize + 4) } else { previewSize = min(160, previewSize + 4) }
            }
            .keyboardShortcut("+", modifiers: .command)
            Button("Smaller Preview") {
                if usesBandsSize { bandsSize = max(10, bandsSize - 4) } else { previewSize = max(10, previewSize - 4) }
            }
            .keyboardShortcut("-", modifiers: .command)
            Button("Default Preview Size") {
                if usesBandsSize { bandsSize = 72 } else { previewSize = 36 }
            }
            .keyboardShortcut("0", modifiers: .command)
            Divider()
            Button("Go To…") { workspace?.showCollections.toggle() }
                .keyboardShortcut("l", modifiers: .command)
                .disabled(workspace == nil)
            ForEach(Array(GoToView.places.enumerated()), id: \.element) { index, place in
                Button(place.defaultTitle) {
                    workspace?.sidebarSelection = place
                    workspace?.showCollections = false
                }
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                .disabled(workspace == nil)
            }
            Button("Show Filters") { workspace?.showFilterPanel.toggle() }
                .keyboardShortcut("f", modifiers: [.command, .option])
                .disabled(workspace == nil)
            Button("Reset Filters") { workspace?.resetFilters() }
                .disabled(workspace?.filters.isEmpty ?? true)
        }

        CommandGroup(after: .windowArrangement) {
            Toggle("Float on Top", isOn: $floatOnTop)
                .keyboardShortcut("t", modifiers: [.command, .option])
        }

        // The shared Macloving About window replaces the standard About panel; Check for Updates stays beside it.
        CommandGroup(replacing: .appInfo) {
            Button("About Fontwell") { MaclovingAbout.show() }
            Button("Check for Updates…") { model.updates.check() }
                .disabled(!model.updates.isConfigured || !model.updates.canCheck)
        }

        CommandGroup(after: .help) {
            Button("Welcome to Fontwell") { FontwellOnboarding.show(model: model) }
            Button("Permissions Guide") { openWindow(id: "permissions") }
        }

        // The sidebar is always visible: no Hide Sidebar command.
        CommandGroup(replacing: .sidebar) {}
    }

    private var currentLibrary: UUID? {
        switch workspace?.sidebarSelection {
        case .library(let id): id
        case .set(let id): model.libraries.set(id)?.libraryID
        default: nil
        }
    }
}

/// Compact menu bar item for background use.
struct MenuBarContent: View {
    @Environment(AppModel.self) private var model
    @AppStorage(SettingsKey.autoActivationPaused) private var paused = false
    @AppStorage(SettingsKey.autoActivationEnabled) private var autoEnabled = false

    var body: some View {
        Button("Open Fontwell") { model.bringToFront() }
        Divider()
        let recentSets = model.libraries.allSets.values.sorted { $0.modifiedAt > $1.modifiedAt }.prefix(5)
        if !recentSets.isEmpty {
            Section("Recent Sets") {
                ForEach(Array(recentSets)) { set in
                    Button("Activate \(set.name)") { Task { await model.activation.activate(model.resolve(set.members)) } }
                }
            }
        }
        if !model.organization.appSets.isEmpty {
            Section("App Sets") {
                ForEach(model.organization.appSets) { appSet in
                    let runtime = model.activation.appSetRuntime[appSet.id]
                    Text("\(appSet.name): \(runtime?.isClaimed == true ? "active" : "idle")")
                }
            }
        }
        Divider()
        Text("\(model.activation.snapshot.ownedPaths.count) font files active via Fontwell")
        Button("Deactivate All") { Task { await model.activation.deactivateAllFontwellActivations() } }
            .disabled(model.activation.snapshot.ownedPaths.isEmpty)
        Divider()
        Toggle("Pause Auto-Activation", isOn: $paused)
            .disabled(!autoEnabled)
        Button("Check Front App") { Task { await model.integrations.checkFrontmostApp() } }
        Divider()
        SettingsLink { Text("Settings…") }
        Button("Quit Fontwell") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
