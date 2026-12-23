import AppKit
import SwiftUI

/// The center column: a context header, active filter tokens, and the grid/list or a special
/// page (Google Fonts, Icon Fonts, Smart Filters, App Sets).
struct BrowserView: View {
    @Bindable var state: WorkspaceState
    @Binding var sort: SortDescriptor
    var viewMode: BrowserViewMode
    var previewText: String
    var previewSize: Double
    /// The Bands view's own text size.
    var bandsSize: Double = 72
    /// Room at the top for the window's strip (the first band runs up under it).
    var topInset: CGFloat = 0
    var expandFamilies: Bool
    var paper: SpecimenPaper = .automatic

    @Environment(AppModel.self) private var model
    @State private var isDropTargeted = false

    var body: some View {
        let scope = state.sidebarSelection ?? .allFonts
        Group {
            switch scope {
            case .overview:
                OverviewView(state: state, onOpenCollections: { state.showCollections = true })
                    .safeAreaPadding(.top, topInset)
            case .google:
                GoogleFontsBrowser(previewText: previewText, previewSize: viewMode == .bands ? bandsSize : previewSize, state: state, topInset: topInset)
                    .specimenPaper(paper)
            case .icons:
                IconFontsBrowser(state: state)
                    .safeAreaPadding(.top, topInset)
            case .smartFilters:
                SmartFiltersManager(state: state)
                    .safeAreaPadding(.top, topInset)
            default:
                fontBrowser(scope)
            }
        }
        .overlay(alignment: .bottom) { ToastOverlay() }
    }

    @ViewBuilder
    private func fontBrowser(_ scope: SidebarItem) -> some View {
        VStack(spacing: 8) {
            if !state.filters.isEmpty {
                FilterTokenBar(state: state)
                    .padding(.top, topInset)
                    .padding(.horizontal, 16)
            }
            content(scope, topInset: state.filters.isEmpty ? topInset : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .dropDestination(for: URL.self) { urls, _ in
            let accepted = urls.filter { url in
                var isDirectory: ObjCBool = false
                FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
                return isDirectory.boolValue || FontDiscovery.isFontFile(url) || url.pathExtension == LibraryFormat.packageExtension
            }
            guard !accepted.isEmpty else { return false }
            var library: UUID?
            var set: UUID?
            if case .library(let id) = scope { library = id }
            if case .set(let id) = scope { set = id; library = model.libraries.set(id)?.libraryID }
            let packages = accepted.filter { $0.pathExtension == LibraryFormat.packageExtension }
            for package in packages { Task { await model.libraries.open(url: package) } }
            let fonts = accepted.filter { $0.pathExtension != LibraryFormat.packageExtension }
            if !fonts.isEmpty { model.pendingImport = .init(urls: fonts, destinationLibrary: library, destinationSet: set) }
            return true
        } isTargeted: { isDropTargeted = $0 }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: Ink.radius, style: .continuous)
                    .strokeBorder(Palette.ink, style: StrokeStyle(lineWidth: Ink.emphasis, dash: [8, 6]))
                    .padding(8)
                    .overlay {
                        Label("Drop to import", glyph: "square.and.arrow.down")
                            .font(.fw(.title3, .semibold))
                            .foregroundStyle(Palette.ink)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .indexPanel()
                    }
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private func content(_ scope: SidebarItem, topInset: CGFloat) -> some View {
        if !model.catalog.hasLoadedCache {
            ProgressView("Loading fonts…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if state.result.families.isEmpty {
            emptyState(scope)
                .safeAreaPadding(.top, topInset)
        } else {
            switch viewMode {
            case .bands:
                FontBandsView(state: state, expandFamilies: expandFamilies, previewText: previewText, size: bandsSize, topInset: topInset)
            case .grid:
                FontGridView(state: state, expandFamilies: expandFamilies, previewText: previewText, previewSize: previewSize)
                    .specimenPaper(paper)
                    .safeAreaPadding(.top, topInset + 8)
                    .padding(.horizontal, 16)
            case .list:
                FontListView(state: state, previewText: previewText, previewSize: previewSize, sort: $sort)
                    .specimenPaper(paper)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous).fill(Palette.surface))
                    .clipShape(RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous))
                    .padding(.bottom, Theme.pagePadding)
            }
        }
    }

    @ViewBuilder
    private func emptyState(_ scope: SidebarItem) -> some View {
        if state.isQuerying || (model.catalog.isIndexing && model.catalog.faceCount == 0) {
            ProgressView("Indexing fonts…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !state.searchText.isEmpty || !state.filters.isEmpty {
            IndexEmptyState("No Results", systemImage: "magnifyingglass", message: "No fonts match your search and filters here.") {
                HStack {
                    if !state.filters.isEmpty { Button("Reset Filters") { state.resetFilters() } }
                    if !state.searchAllSources && !state.searchText.isEmpty { Button("Search All Fonts") { state.searchAllSources = true } }
                }
            }
        } else {
            switch scope {
            case .starred:
                IndexEmptyState("No Starred Fonts", systemImage: "star", message: "Star fonts you reach for often. They'll collect here.")
            case .recents:
                IndexEmptyState("Nothing Recent", systemImage: "clock", message: "Fonts you activate, apply or import appear here.")
            case .active:
                IndexEmptyState("No Activated Fonts", systemImage: "checkmark.circle", message: "Fonts you activate with Fontwell, and fonts installed or activated by other apps, appear here. macOS system fonts are always available.")
            case .adobe:
                IndexEmptyState(LocalizedStringKey(model.adobe.status.title), systemImage: "cloud", message: LocalizedStringKey(model.adobe.status.explanation))
            case .library(let id):
                libraryEmptyState(id)
            case .set:
                IndexEmptyState("Empty Set", systemImage: "rectangle.stack", message: "Drag fonts onto this set in the sidebar, or use Add to Set in a font's menu.")
            case .tag:
                IndexEmptyState("No Fonts Tagged", systemImage: "tag", message: "Drag fonts onto this tag in the sidebar, or use Tags in a font's menu.")
            case .appSet:
                IndexEmptyState("No Fonts in This App Set", systemImage: "app.badge", message: "Drag fonts onto the App Set in the sidebar. They're activated whenever the app is open.")
            case .smartFilter:
                IndexEmptyState("No Matches", systemImage: "line.3.horizontal.decrease.circle", message: "No fonts match this smart filter's rules yet.") {
                    if case .smartFilter(let id) = scope, let filter = model.organization.smartFilters.first(where: { $0.id == id }) {
                        Button("Edit Rules…") { state.editingSmartFilter = filter }
                    }
                }
            case .folder(let id, _):
                folderEmptyState(id)
            default:
                IndexEmptyState("No Fonts", systemImage: "textformat", message: "Import fonts or add a folder to get started.") {
                    Button("Import Fonts…") { importFonts() }
                }
            }
        }
    }

    @ViewBuilder
    private func libraryEmptyState(_ id: UUID) -> some View {
        if let library = model.libraries.library(id), library.status == .offline || library.status == .missing {
            IndexEmptyState(library.status == .offline ? "Library Offline" : "Library Missing", systemImage: library.status.symbolName, message: "Fontwell can't reach this library. Connect its drive or wait for it to sync, then choose Open Library to locate it.") {
                Button("Locate Library…") {
                    if let url = FilePanels.chooseLibrary() { Task { await model.libraries.open(url: url) } }
                }
            }
        } else {
            IndexEmptyState("Empty Library", systemImage: "books.vertical", message: "Drop font files or folders here to copy them into this library.") {
                Button("Import Fonts…") {
                    let urls = FilePanels.chooseFontsOrFolders()
                    if !urls.isEmpty { model.pendingImport = .init(urls: urls, destinationLibrary: id) }
                }
            }
        }
    }

    @ViewBuilder
    private func folderEmptyState(_ id: UUID) -> some View {
        let folder = model.folders.folder(id)
        switch folder?.status {
        case .offline:
            IndexEmptyState("Volume Offline", systemImage: "externaldrive.badge.xmark", message: "Connect the drive that holds this folder. Fontwell rescans it automatically.")
        case .permissionDenied:
            IndexEmptyState("Permission Needed", systemImage: "lock.trianglebadge.exclamationmark", message: "Fontwell can no longer read this folder. Choose it again to restore access.") {
                Button("Locate Folder…") {
                    if let url = FilePanels.chooseFolder(message: String(localized: "Choose the folder again."), prompt: String(localized: "Choose")) {
                        Task { await model.folders.reauthorize(id, url: url) }
                    }
                }
            }
        case .missing:
            IndexEmptyState("Folder Missing", systemImage: "questionmark.folder", message: "The folder was moved or deleted.") {
                Button("Locate Folder…") {
                    if let url = FilePanels.chooseFolder(message: String(localized: "Choose the folder's new location."), prompt: String(localized: "Choose")) {
                        Task { await model.folders.reauthorize(id, url: url) }
                    }
                }
            }
        case .scanning:
            ProgressView("Scanning…").frame(maxWidth: .infinity, maxHeight: .infinity)
        default:
            IndexEmptyState("No Fonts in This Folder", systemImage: "folder", message: "Add font files to the folder in Finder; Fontwell picks them up automatically.")
        }
    }

    private func importFonts() {
        let urls = FilePanels.chooseFontsOrFolders()
        if !urls.isEmpty { model.pendingImport = .init(urls: urls) }
    }
}

// MARK: - Context header

struct ContextHeader: View {
    var scope: SidebarItem
    @Bindable var state: WorkspaceState
    /// False in the Bands strip, which shows the title itself: only the page's own controls.
    var showsTitle = true
    @Environment(AppModel.self) private var model

    /// The page title with its family count in Fraunces, a short line of facts under it, and
    /// the page's own controls (library trash, App Set switch…). Sits in the header card.
    var body: some View {
        if showsTitle { full } else { trailing.fixedSize() }
    }

    private var full: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(title)
                        .font(.fw(.title, .semibold))
                        .kerning(-0.4)
                        .lineLimit(1)
                    if showsCount {
                        Text(state.result.families.count.formatted())
                            .font(.fwSerif(20, italic: true))
                            .foregroundStyle(Palette.coralText)
                            .contentTransition(.numericText())
                    }
                }
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.fw(.small))
                        .foregroundStyle(Palette.ink2)
                        .lineLimit(1)
                }
            }
            .layoutPriority(1)
            if showsSearchScope {
                IndexSegmented(selection: $state.searchAllSources, options: [(false, "This Source"), (true, "All Fonts")])
                    .fwHelp("Search only here, or across all your fonts")
                    .accessibilityLabel("Search In")
            }
            trailing
                .fixedSize()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("context-header")
    }

    /// Pages that list fonts show how many families they hold beside the title.
    private var showsCount: Bool {
        switch scope {
        case .overview, .google, .icons, .smartFilters, .appSets: false
        default: state.result.families.count > 0
        }
    }

    /// While searching inside a single source, offer to widen the search to every font.
    private var showsSearchScope: Bool {
        guard !state.searchText.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        if case .allFonts = scope { return false }
        return true
    }

    private var title: String {
        switch scope {
        case .library(let id): model.libraries.library(id)?.name ?? ""
        case .set(let id): model.libraries.set(id)?.name ?? ""
        case .folder(let id, let subpath): subpath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? model.folders.folder(id)?.name ?? ""
        case .tag(let id): model.organization.tagPath(id)
        case .smartFilter(let id): model.organization.smartFilters.first { $0.id == id }?.name ?? ""
        case .appSet(let id): model.organization.appSets.first { $0.id == id }?.name ?? ""
        default: scope.defaultTitle
        }
    }

    private var subtitle: String {
        if scope == .overview { return Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)) }
        if !showsCount { return "" }
        let families = state.result.families.count
        let faces = state.result.faceCount
        // The family count sits beside the title; this line adds the styles and the selection.
        var parts = families == 0 ? [] : [families == 1 ? String(localized: "1 family") : String(localized: "\(families) families"), faces == 1 ? String(localized: "1 style") : String(localized: "\(faces) styles")]
        if !state.selection.isEmpty { parts.append(String(localized: "\(state.selection.count) selected")) }
        switch scope {
        case .library(let id):
            if let library = model.libraries.library(id) {
                parts.append(library.status.title)
                if let provider = library.syncProvider { parts.append(String(localized: "Shared via \(provider)")) }
            }
        case .folder(let id, _):
            if let folder = model.folders.folder(id) { parts.append(folder.status.title) }
        case .appSet(let id):
            if let appSet = model.organization.appSets.first(where: { $0.id == id }), let result = appSet.lastResult { parts.append(result) }
        case .systemFonts:
            parts.append(String(localized: "Always available, never changed by Fontwell"))
        default:
            break
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var trailing: some View {
        switch scope {
        case .library(let id):
            if let library = model.libraries.library(id) {
                HStack(spacing: 8) {
                    if library.conflictCount > 0 {
                        Button {
                            state.presentingConflicts = id
                        } label: {
                            Label("\(library.conflictCount) Conflicts", glyph: "exclamationmark.arrow.triangle.2.circlepath")
                        }
                        .buttonStyle(IndexButtonStyle(kind: .destructive))
                    }
                    if library.status == .readOnly {
                        Label("Read-only", glyph: "lock").foregroundStyle(Palette.ink2).font(.fwMono(.caption, .medium))
                    }
                    Button("Trash", glyph: "trash") { state.presentingTrash = id }
                        .labelStyle(.iconOnly)
                        .buttonStyle(IndexIconButtonStyle(size: Ink.controlHeight + 2))
                        .indexBox()
                        .fwHelp("Library trash")
                }
            }
        case .appSet(let id):
            if let appSet = model.organization.appSets.first(where: { $0.id == id }) {
                AppSetControls(appSet: appSet)
            }
        case .smartFilter(let id):
            if let filter = model.organization.smartFilters.first(where: { $0.id == id }) {
                Button("Edit Rules…") { state.editingSmartFilter = filter }
            }
        case .folder(let id, _):
            Button("Rescan", glyph: "arrow.clockwise") { Task { await model.folders.rescan(id) } }
                .labelStyle(.iconOnly)
                .buttonStyle(IndexIconButtonStyle(size: Ink.controlHeight + 2))
                .indexBox()
                .fwHelp("Rescan folder")
        default:
            EmptyView()
        }
    }
}

struct AppSetControls: View {
    var appSet: AppSet
    @Environment(AppModel.self) private var model

    var body: some View {
        let runtime = model.activation.appSetRuntime[appSet.id]
        HStack(spacing: 10) {
            if let path = appSet.appPath {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                    .resizable()
                    .frame(width: 22, height: 22)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .trailing, spacing: 0) {
                Text(appSet.appName).font(.fw(.caption, .semibold))
                Text(runtime?.isAppRunning == true ? (runtime?.isClaimed == true ? "Running, fonts active" : "Running") : "Not running")
                    .font(.fwMono(.caption, .medium))
                    .foregroundStyle(Palette.ink2)
            }
            Toggle("Enabled", isOn: Binding(get: { appSet.isEnabled }, set: { value in
                var updated = appSet
                updated.isEnabled = value
                model.organization.saveAppSet(updated)
                Task { await model.activation.reconcileAppSets() }
            }))
            .toggleStyle(IndexSwitchStyle())
            .labelsHidden()
            .fixedSize()
            .fwHelp(appSet.isEnabled ? "Pause this App Set" : "Resume this App Set")
            Button("Change App…") {
                guard let url = FilePanels.chooseApplication(), let bundleID = Bundle(url: url)?.bundleIdentifier else { return }
                var updated = appSet
                updated.bundleIdentifier = bundleID
                updated.appPath = url.path
                updated.appName = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
                model.organization.saveAppSet(updated)
                Task { await model.activation.reconcileAppSets() }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Toasts

struct ToastOverlay: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The toast is glass: it rises a little as its glass materializes, never an opacity
        // fade. Reduce Motion: it materializes in place.
        GlassEffectContainer {
            if let toast = model.jobs.toast {
                HStack(spacing: 8) {
                    IndexGlyph(toast.symbolName)
                        .foregroundStyle(toast.isWarning ? Palette.warning : Palette.ink)
                    Text(toast.message)
                        .lineLimit(2)
                }
                .font(.fw(.body))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .fontwellGlass()
                .padding(.bottom, 16)
                .glassEffectTransition(.materialize)
                .transition(reduceMotion ? .identity : .offset(y: 12))
                .onTapGesture { model.jobs.dismissToast() }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isStaticText)
                .accessibilityIdentifier("toast")
            }
        }
        .animation(Motion.gated(Motion.panel, reduceMotion: reduceMotion), value: model.jobs.toast)
    }
}

// MARK: - Empty states

/// An empty or unavailable page in Fontwell's own style: the symbol in an outlined square, a
/// title, one or two plain sentences and the actions. Replaces `ContentUnavailableView`, which
/// draws its text in the system font.
struct IndexEmptyState<Actions: View>: View {
    var title: LocalizedStringKey
    var systemImage: String
    var message: LocalizedStringKey
    var actions: Actions

    init(_ title: LocalizedStringKey, systemImage: String, message: LocalizedStringKey, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.systemImage = systemImage
        self.message = message
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 14) {
            IndexGlyph(systemImage)
                .glyphSize(20)
                .foregroundStyle(Palette.ink)
                .frame(width: 48, height: 48)
                .indexBox()
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(title)
                    .font(.fw(.title3, .semibold))
                    .foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .font(.fw(.body))
                    .foregroundStyle(Palette.ink2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 380)
            // Next steps as "→" rows, one under the other.
            VStack(spacing: 4) { actions }
                .buttonStyle(IndexButtonStyle(kind: .arrow))
                .frame(maxWidth: 300)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }
}

extension IndexEmptyState where Actions == EmptyView {
    init(_ title: LocalizedStringKey, systemImage: String, message: LocalizedStringKey) {
        self.init(title, systemImage: systemImage, message: message) { EmptyView() }
    }
}
