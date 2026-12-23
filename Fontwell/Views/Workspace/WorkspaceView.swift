import AppKit
import SwiftUI

/// The main workspace: the sidebar on the window's translucent material, beside one rounded
/// container card that holds the top bar and the font browser. Drawn directly (no split view or
/// system toolbar) because both would pin the bar to the window's edge and give the sidebar its
/// own surface and divider.
struct WorkspaceView: View {
    @Environment(\.fwOverlays) private var overlays
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var state = WorkspaceState()
    @AppStorage(SettingsKey.viewMode) private var viewModeRaw = BrowserViewMode.bands.rawValue
    @AppStorage(SettingsKey.previewText) private var previewText = PreviewPreset.defaultText
    @AppStorage(SettingsKey.previewSize) private var previewSize = 36.0
    @AppStorage(SettingsKey.bandsSize) private var bandsSize = 72.0
    @AppStorage(SettingsKey.previewPaper) private var paperRaw = SpecimenPaper.automatic.rawValue
    @AppStorage(SettingsKey.expandFamilies) private var expandFamilies = false
    @AppStorage(SettingsKey.sortKey) private var sortKeyRaw = SortKey.name.rawValue
    @AppStorage(SettingsKey.sortAscending) private var sortAscending = true
    @State private var randomSeed: UInt64 = UInt64.random(in: 1...UInt64.max)
    @State private var debouncedSearch = ""
    /// The header card's height, so the content starts just below it.
    @State private var headerHeight: CGFloat = 64

    /// Fonts show as Bands (owner decision, 12 Nov 2026) or, from the View menu, as cards. A
    /// saved list preference shows Bands.
    private var viewMode: BrowserViewMode { BrowserViewMode(saved: viewModeRaw) }

    /// The size control edits the Bands' own text size on font pages shown as Bands.
    private var sizeBinding: Binding<Double> {
        viewMode == .bands && (isFontBrowser || scope == .google) ? $bandsSize : $previewSize
    }

    private var sort: Binding<SortDescriptor> {
        Binding(get: {
            SortDescriptor(key: SortKey(rawValue: sortKeyRaw) ?? .name, ascending: sortAscending, randomSeed: randomSeed)
        }, set: { newValue in
            sortKeyRaw = newValue.key.rawValue
            sortAscending = newValue.ascending
            randomSeed = newValue.randomSeed
        })
    }

    /// A key that changes whenever anything affecting the results changes.
    private var queryKey: Int {
        var hasher = Hasher()
        hasher.combine(state.sidebarSelection)
        hasher.combine(debouncedSearch)
        hasher.combine(state.searchAllSources)
        hasher.combine(state.filters)
        hasher.combine(sort.wrappedValue)
        hasher.combine(model.catalog.snapshot.version)
        hasher.combine(model.organization.revision)
        hasher.combine(model.libraries.revision)
        hasher.combine(model.folders.revision)
        hasher.combine(model.activation.revision)
        return hasher.finalize()
    }

    var body: some View {
        @Bindable var model = model
        @Bindable var jobs = model.jobs
        @Bindable var integrations = model.integrations
        // Bands (owner decision, 12 Nov 2026): the fonts run edge to edge. A thin strip along the
        // top sits over the first band, beside the window buttons; the bottom bar holds the
        // scrubber, position, play and search. Go to (⌘L) covers the content with the places
        // and collections.
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                ZStack(alignment: .top) {
                    VStack(spacing: 0) {
                        // Glass surfaces never fade with opacity: each sits in a container
                        // that stays put, and the glass materializes out of the backdrop as
                        // it is inserted and dissolves back as it is removed.
                        GlassEffectContainer {
                            if state.isSearchOpen && supportsSearch {
                                SearchBand(state: state)
                                    .glassEffectTransition(.materialize)
                            }
                        }
                        BrowserView(state: state, sort: sort, viewMode: viewMode, previewText: previewText, previewSize: previewSize, bandsSize: bandsSize, topInset: state.isSearchOpen && supportsSearch ? 0 : BandsChromeMetrics.stripHeight, expandFamilies: expandFamilies, paper: .automatic)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    GlassEffectContainer {
                        if state.showCollections {
                            GoToView(state: state)
                                .padding(.top, BandsChromeMetrics.stripHeight)
                                .glassEffectTransition(.materialize)
                        }
                    }
                }
            }
            // The places, Collections and search, on every page; the scrubber on font lists.
            // Liquid Glass (owner, 21 Nov 2026): a native safe-area bar, so the content scrolls
            // under it and the system draws its soft scroll-edge effect beneath the glass.
            .safeAreaBar(edge: .bottom) {
                BandsBottomBar(state: state, layout: showsScrubber ? state.bandLayout(catalog: model.catalog, expandFamilies: expandFamilies) : nil, supportsSearch: supportsSearch)
            }
            BandsTopStrip(state: state, scope: scope, isFontBrowser: isFontBrowser && !state.showCollections, showsPreviewControls: showsPreviewControls && !state.showCollections, previewText: $previewText, size: sizeBinding, sort: sort, expandFamilies: $expandFamilies)
                // Floating over the font lists and the Overview; on the container elsewhere.
                .background(alignment: .top) {
                    if BandsChromeMetrics.stripHasBar(scope: scope, showsGoTo: state.showCollections, isSearchOpen: state.isSearchOpen) {
                        Palette.container
                    } else {
                        ScrollEdgeFade(edge: .top, height: BandsChromeMetrics.stripHeight + 12)
                    }
                }
        }
        // Floating panels (filters, activity) hang from the strip's trailing edge.
        .overlay(alignment: .topTrailing) {
            // The animation sits outside the panels' `if`, so closing animates as well as
            // opening, and switching between Filters and Activity crossfades.
            floatingPanels
                .animation(Motion.gated(Motion.panel, reduceMotion: reduceMotion), value: state.showFilterPanel)
                .animation(Motion.gated(Motion.panel, reduceMotion: reduceMotion), value: state.showActivity)
        }
        // Go to and the search band. Reduce Motion: a short crossfade, with no sliding.
        .animation(Motion.gated(Motion.panel, reduceMotion: reduceMotion), value: state.showCollections)
        .animation(Motion.gated(Motion.panel, reduceMotion: reduceMotion), value: state.isSearchOpen)
        .task(id: state.isPlaying) {
            // Play: open the next band every two seconds until paused or the end.
            while state.isPlaying {
                try? await Task.sleep(for: .seconds(2))
                guard state.isPlaying, !Task.isCancelled else { break }
                let layout = state.bandLayout(catalog: model.catalog, expandFamilies: expandFamilies)
                let current = state.openItem.flatMap { layout.positions[$0] } ?? -1
                guard current + 1 < layout.ordered.count else { state.isPlaying = false; break }
                state.jump(to: layout.ordered[current + 1])
            }
        }
        // Liquid Glass window profile (owner, 21 Nov 2026): the content in a rounded container.
        // No `.ignoresSafeArea()` inside it: that pulled the content up under the title strip.
        .glassWindowContainer()
        .frame(minWidth: Metrics.cardMinimumWidth + 32 + GlassChromeMetrics.windowButtonsInset - GlassChromeMetrics.barInset, minHeight: 640)
        .onChange(of: state.sidebarSelection) { _, _ in
            // Picking a collection closes the card.
            if state.showCollections { state.showCollections = false }
        }
        .navigationTitle(navigationTitle)
        .onChange(of: state.searchText) { _, newValue in
            // Searching from the Overview shows the results in All Fonts.
            if !newValue.isEmpty, state.sidebarSelection == .overview { state.sidebarSelection = .allFonts }
            Task {
                try? await Task.sleep(for: .milliseconds(120))
                if state.searchText == newValue { debouncedSearch = newValue }
            }
        }
        .task(id: queryKey) {
            let query = BrowserQuery(scope: state.sidebarSelection ?? .allFonts, search: SearchQuery(debouncedSearch), searchAllSources: state.searchAllSources, filters: state.filters, sort: sort.wrappedValue)
            await state.runQuery(query, context: model.queryContext(), key: queryKey)
        }
        .focusedSceneValue(\.workspace, state)
        .task {
            // Start with the browser focused (arrow keys, Space, ⌘R), not the search field.
            try? await Task.sleep(for: .milliseconds(300))
            if state.searchText.isEmpty {
                state.focusBrowserRequest += 1
            }
        }
        // Escape works wherever focus is (or isn't): plays, search, panels, Go to, selection.
        .background {
            Button("Close") { _ = state.handleEscape() }
                .keyboardShortcut(.cancelAction)
                // An open Fontwell sheet or dialog takes Escape first.
                .disabled(overlays?.isPresenting == true)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .fontwellFocusSearch)) { _ in
            // ⌘F opens the search band (from the Overview, in All Fonts).
            if !supportsSearch { state.sidebarSelection = .allFonts }
            state.isSearchOpen = true
        }
        .onChange(of: model.pendingReveal) { _, name in
            guard let name else { return }
            reveal(postScriptName: name)
            model.pendingReveal = nil
        }
        // Fontwell sheets: cards over the dimmed window, drawn at the window's root (they get
        // the app model and settings there; anything else is passed in).
        .fwSheet(item: $model.pendingImport) { request in
            ImportSheet(request: request)
        }
        .fwSheet(item: $jobs.presentedResult) { result in
            BatchResultSheet(result: result)
        }
        .fwSheet(item: $integrations.session) { session in
            MissingFontsSheet(session: session)
        }
        .fwSheet(item: $state.editingSmartFilter) { filter in
            SmartFilterEditor(filter: filter) { saved in
                model.organization.saveSmartFilter(saved)
                state.sidebarSelection = .smartFilter(saved.id)
            }
        }
        .fwSheet(isPresented: $state.newLibraryPrompt) {
            NewLibrarySheet { id in state.sidebarSelection = .library(id) }
        }
        .fwSheet(isPresented: $state.presentingPresetEditor) {
            PresetEditorSheet()
        }
        .fwSheet(isPresented: Binding(get: { state.presentingConflicts != nil }, set: { if !$0 { state.presentingConflicts = nil } })) {
            if let id = state.presentingConflicts { ConflictResolverSheet(libraryID: id) }
        }
        .fwSheet(isPresented: Binding(get: { state.presentingTrash != nil }, set: { if !$0 { state.presentingTrash = nil } })) {
            if let id = state.presentingTrash { LibraryTrashSheet(libraryID: id) }
        }
        .onChange(of: model.showOnboarding, initial: true) { _, show in
            guard show else { return }
            model.showOnboarding = false
            FontwellOnboarding.show(model: model)
        }
        .removalConfirmation(state: state)
        .modifier(DebugHooks(state: state))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workspace")
    }

    private var navigationTitle: String {
        "Fontwell"
    }

    private func reveal(postScriptName: String) {
        guard let face = model.catalog.faces.values.first(where: { $0.postScriptName == postScriptName }) else {
            model.jobs.showToast(String(localized: "“\(postScriptName)” isn't in your fonts."), symbol: "questionmark.circle", warning: true)
            return
        }
        state.sidebarSelection = .allFonts
        state.searchText = ""
        state.selection = [.family(face.familyKey)]
        state.focusedFaceID = face.id
        state.scrollToFamily = face.familyKey
    }

    // MARK: Top bar

    private var scope: SidebarItem { state.sidebarSelection ?? .allFonts }

    /// Pages that show fonts in the grid/list (not Google Fonts, Icon Fonts or Smart Filters).
    private var isFontBrowser: Bool {
        switch scope {
        case .overview, .google, .icons, .smartFilters, .appSets: false
        default: true
        }
    }

    /// Pages with a search: font pages, Google Fonts and Icon Fonts.
    private var supportsSearch: Bool {
        isFontBrowser || scope == .google || scope == .icons
    }

    /// The scrubber and position bar: font pages shown as Bands.
    private var showsScrubber: Bool {
        isFontBrowser && viewMode == .bands && !state.showCollections && !state.result.families.isEmpty
    }

    private var showsPreviewControls: Bool {
        switch scope {
        case .overview, .icons, .smartFilters, .appSets: false
        default: true
        }
    }

    /// The filter panel and the activity list, drawn as Fontwell panels (not system popovers).
    /// Clicking anywhere outside closes them; so does Esc.
    private var floatingPanels: some View {
        let isOpen = state.showFilterPanel || state.showActivity
        // The container and stack stay in place; only the catcher and the panel come and go,
        // so the panel's glass materializes (no opacity fade) and closing animates too.
        return GlassEffectContainer {
            ZStack(alignment: .topTrailing) {
                if isOpen {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            state.showFilterPanel = false
                            state.showActivity = false
                        }
                        .accessibilityHidden(true)
                }
                if isOpen {
                    // One glass surface for both panels: switching between Filters and
                    // Activity crossfades the content inside it while the glass changes size.
                    Group {
                        if state.showFilterPanel {
                            FilterPanel(state: state)
                        } else {
                            ActivityPopover()
                        }
                    }
                    .indexPanel()
                    .padding(.top, BandsChromeMetrics.stripHeight + 4)
                    .padding(.trailing, 16)
                    .glassEffectTransition(.materialize)
                }
            }
        }
    }
}

// MARK: - Top bar controls

struct AddMenu: View {
    var state: WorkspaceState
    /// Drawn as a "+" pill in the Bands strip.
    var inStrip = false
    @Environment(AppModel.self) private var model

    var body: some View {
        FWMenu(minWidth: 260) {
            FWMenuItem(String(localized: "Import Fonts…"), glyph: "square.and.arrow.down") {
                let urls = FilePanels.chooseFontsOrFolders()
                if !urls.isEmpty { model.pendingImport = .init(urls: urls, destinationLibrary: currentLibrary) }
            }
            FWMenuItem(String(localized: "Add Folder…"), glyph: "folder.badge.plus") {
                if let url = FilePanels.chooseFolder(message: String(localized: "Choose a folder of fonts. Fontwell indexes it in place and never copies, moves or deletes its files."), prompt: String(localized: "Add Folder")) {
                    Task { if let id = await model.folders.addFolder(url) { state.sidebarSelection = .folder(id, subpath: nil) } }
                }
            }
            FWMenuDivider()
            FWMenuItem(String(localized: "New Library…"), glyph: "books.vertical") { state.newLibraryPrompt = true }
            FWMenuItem(String(localized: "Open Library…"), glyph: "folder") {
                if let url = FilePanels.chooseLibrary() { Task { if let id = await model.libraries.open(url: url) { state.sidebarSelection = .library(id) } } }
            }
            FWMenuItem(String(localized: "New Set…"), glyph: "rectangle.stack.badge.plus", enabled: !model.libraries.writableLibraries.isEmpty) { newSet() }
            FWMenuItem(String(localized: "New Tag…"), glyph: "tag") {
                if let name = TextPrompt.run(title: String(localized: "New Tag"), message: String(localized: "Use “/” to nest tags."), placeholder: String(localized: "Tag name")), let tag = model.organization.ensureTag(path: name) {
                    state.sidebarSelection = .tag(tag.id)
                }
            }
            FWMenuItem(String(localized: "New Smart Filter…"), glyph: "line.3.horizontal.decrease.circle") {
                state.editingSmartFilter = SmartFilter(name: String(localized: "New Smart Filter"), root: FilterGroup(match: .all, children: [.rule(FilterRule(field: .family))]))
            }
            FWMenuItem(String(localized: "New App Set…"), glyph: "app.badge") { newAppSet(model: model, state: state) }
            FWMenuDivider()
            FWMenuItem(String(localized: "Check Document for Missing Fonts…"), glyph: "doc.text.magnifyingglass") {
                if let url = FilePanels.chooseDocument() { Task { await model.integrations.checkDocument(url) } }
            }
            FWMenuItem(String(localized: "Migration Assistant…"), glyph: "shippingbox") {
                if let url = FilePanels.chooseFolder(message: String(localized: "Choose a folder of fonts or a Suitcase Fusion .fontvault to migrate. Files are copied; the original stays untouched."), prompt: String(localized: "Migrate")) {
                    model.pendingImport = .init(urls: [url], isMigration: true)
                }
            }
        } label: {
            if inStrip {
                IndexGlyph("plus", size: 11)
            } else {
                Label("Add", glyph: "plus")
            }
        }
        .modifier(AddMenuStyle(inStrip: inStrip))
        .fwHelp("Import fonts, add folders, create libraries and more")
        .accessibilityLabel("Add")
        .accessibilityIdentifier("add-menu")
    }

    private var currentLibrary: UUID? {
        switch state.sidebarSelection {
        case .library(let id): id
        case .set(let id): model.libraries.set(id)?.libraryID
        default: nil
        }
    }

    private func newSet() {
        guard let library = currentLibrary ?? model.libraries.writableLibraries.first?.id else { return }
        guard let name = TextPrompt.run(title: String(localized: "New Set"), message: nil, placeholder: String(localized: "Set name")) else { return }
        var parent: UUID?
        if case .set(let id) = state.sidebarSelection { parent = id }
        let members = state.selectedFaces(in: model.catalog).map(FaceReference.init)
        Task {
            if let set = await model.libraries.createSet(name: name, in: library, parent: parent, members: members) {
                state.sidebarSelection = .set(set.id)
            }
        }
    }
}

private struct AddMenuStyle: ViewModifier {
    var inStrip: Bool
    func body(content: Content) -> some View {
        if inStrip {
            content.buttonStyle(StripPillStyle()).fixedSize()
        } else {
            content.buttonStyle(BarButtonStyle()).labelStyle(.iconOnly).fixedSize()
        }
    }
}

/// Subtle activity indicator with a popover listing jobs and actionable issues.
struct ActivityButton: View {
    @Bindable var state: WorkspaceState
    /// Drawn as a strip pill (Bands).
    var inStrip = false
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.jobs.isBusy || !model.jobs.issues.isEmpty {
            if inStrip {
                button.buttonStyle(StripPillStyle(isOn: state.showActivity))
            } else {
                BarGroup { button.buttonStyle(BarButtonStyle(isOn: state.showActivity)) }
            }
        }
    }

    private var button: some View {
        Button {
            state.showFilterPanel = false
            state.showActivity.toggle()
        } label: {
            HStack(spacing: 4) {
                if model.jobs.isBusy {
                    FWSpinner(size: 12)
                } else {
                    IndexGlyph(model.jobs.issues.isEmpty ? "tray" : "exclamationmark.bubble")
                        .glyphSize(14)
                }
                if !model.jobs.issues.isEmpty {
                    Text(model.jobs.issues.count.formatted()).font(.fw(.caption, .semibold)).monospacedDigit()
                        .contentTransition(.numericText())
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Activity")
        }
        .fwHelp(model.jobs.isBusy ? "Working…" : (model.jobs.issues.isEmpty ? "Activity" : "\(model.jobs.issues.count) messages"))
        .accessibilityIdentifier("activity-button")
    }
}

struct ActivityPopover: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Activity").font(.fw(.title3, .semibold))
            if model.jobs.jobs.isEmpty && model.jobs.issues.isEmpty {
                Text("Everything is up to date.").foregroundStyle(Palette.ink2)
            }
            ForEach(model.jobs.jobs) { job in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(job.title).font(.fw(.body))
                        Spacer()
                        if job.isCancellable {
                            Button("Cancel") { model.jobs.cancel(job.id) }
                                .buttonStyle(IndexButtonStyle(kind: .secondary, height: 26))
                        }
                    }
                    if job.total > 0 {
                        FWProgressBar(fraction: job.fraction)
                        Text("\(job.completed) of \(job.total)").font(.fw(.caption)).foregroundStyle(Palette.ink2).monospacedDigit()
                    } else {
                        FWSpinner()
                    }
                }
            }
            if !model.jobs.issues.isEmpty {
                Rectangle().fill(Palette.ink.opacity(0.1)).frame(height: 1)
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(model.jobs.issues) { issue in
                            IssueRow(issue: issue)
                        }
                    }
                }
                .frame(maxHeight: 320)
                Button("Clear All") { model.jobs.clearIssues() }
                    .buttonStyle(IndexButtonStyle(kind: .secondary, height: 26))
            }
        }
        .padding(16)
        .frame(width: 380)
    }
}

struct IssueRow: View {
    var issue: ActionableIssue
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            IndexGlyph(issue.severity == .error ? "xmark.octagon.fill" : (issue.severity == .warning ? "exclamationmark.triangle.fill" : "info.circle.fill"))
                .foregroundStyle(issue.severity == .error ? Palette.critical : (issue.severity == .warning ? Palette.warning : Theme.accent))
            VStack(alignment: .leading, spacing: 2) {
                Text(issue.title).font(.fw(.body, .semibold))
                Text(issue.detail).font(.fw(.caption))
                if !issue.affected.isEmpty {
                    Text(issue.affected.prefix(5).joined(separator: "\n") + (issue.affected.count > 5 ? "\n…" : "")).font(.fw(.caption)).foregroundStyle(Palette.ink2)
                }
                if let did = issue.whatFontwellDid { Text(did).font(.fw(.caption)).foregroundStyle(Palette.ink2) }
                if let next = issue.nextAction { Text(next).font(.fw(.caption, .medium)) }
            }
            Spacer()
            Button {
                model.jobs.dismiss(issue)
            } label: {
                IndexGlyph("xmark", size: 10)
            }
            .buttonStyle(IndexIconButtonStyle(size: 24))
            .accessibilityLabel("Dismiss")
        }
    }
}

// MARK: - Removal confirmation

extension View {
    func removalConfirmation(state: WorkspaceState) -> some View {
        modifier(RemovalConfirmation(state: state))
    }
}

struct RemovalConfirmation: ViewModifier {
    @Bindable var state: WorkspaceState
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        let request = state.removal
        content.fwDialog(title,
                         isPresented: Binding(get: { state.removal != nil }, set: { if !$0 { state.removal = nil } }),
                         message: request.map(message),
                         actions: request.map(actions) ?? [])
    }

    /// Cancel, then the action; removals are red. Notices have only OK.
    private func actions(_ request: RemovalRequest) -> [FWDialogAction] {
        let model = model
        switch request.kind {
        case .fromSet(let id):
            return [.cancel(), .destructive(String(localized: "Remove from Set")) { Task { await model.libraries.remove(request.faces, fromSet: id) } }]
        case .fromTag(let id):
            return [.cancel(), .destructive(String(localized: "Remove Tag")) { model.organization.setTag(id, on: request.faces.map(\.metadataKey), assigned: false) }]
        case .fromAppSet(let id):
            return [.cancel(), .destructive(String(localized: "Remove from App Set")) {
                model.organization.removeMembers(Set(request.faces.map(FaceReference.init)), fromAppSet: id)
                Task { await model.activation.reconcileAppSets() }
            }]
        case .fromLibrary(let id):
            return [.cancel(), .destructive(String(localized: "Move to Library Trash")) { Task { await model.libraries.moveToTrash(request.faces, in: id) } }]
        case .referencedFolderFonts, .notRemovable:
            return [.primary(String(localized: "OK")) {}]
        }
    }

    private var title: String {
        guard let request = state.removal else { return "" }
        let count = request.faces.count
        switch request.kind {
        case .fromSet: return String(localized: "Remove \(count) fonts from this set?")
        case .fromTag: return String(localized: "Remove this tag from \(count) fonts?")
        case .fromAppSet: return String(localized: "Remove \(count) fonts from this App Set?")
        case .fromLibrary: return String(localized: "Delete \(count) fonts from the library?")
        case .referencedFolderFonts: return String(localized: "These fonts live in a referenced folder")
        case .notRemovable: return String(localized: "Nothing to remove here")
        }
    }

    private func message(_ request: RemovalRequest) -> String {
        switch request.kind {
        case .fromSet: String(localized: "The fonts stay in the library; only their membership in this set is removed.")
        case .fromTag: String(localized: "The fonts aren't changed.")
        case .fromAppSet: String(localized: "The fonts aren't changed. They won't be activated for this app any more.")
        case .fromLibrary: String(localized: "The font files move to the library's trash, where you can restore them until you empty it. Anyone sharing this library will see the change.")
        case .referencedFolderFonts: String(localized: "Fontwell never deletes files in referenced folders. Remove them in Finder, or remove the folder from Fontwell.")
        case .notRemovable(let reason): reason
        }
    }
}

extension Notification.Name {
    static let fontwellFocusSearch = Notification.Name("app.fontwell.focusSearch")
    static let fontwellEditPreview = Notification.Name("app.fontwell.editPreview")
}

/// Registers the window's state with the DEBUG automation hook (no-op in Release).
struct DebugHooks: ViewModifier {
    var state: WorkspaceState
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        #if DEBUG
        content
            .onAppear { DebugAutomation.workspace = state }
            .onChange(of: DebugOpenWindow.shared.request) { _, id in
                if let id { openWindow(id: "detail", value: id) }
                DebugOpenWindow.shared.request = nil
            }
            .onChange(of: DebugOpenWindow.shared.windowID) { _, id in
                if let id { openWindow(id: id) }
                DebugOpenWindow.shared.windowID = nil
            }
        #else
        content
        #endif
    }
}
