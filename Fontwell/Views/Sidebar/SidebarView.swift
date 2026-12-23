import AppKit
import SwiftUI

/// The collections column of Go to (⌘L): libraries and their sets, folders, tags, smart filters
/// and App Sets, drawn as Fontwell rows (owner, 12 Nov 2026: nothing inside Fontwell looks
/// native). Sections fold open and closed, nested items are indented with Fontwell chevrons, the
/// selected collection is an ink row, and rows keep their right-click menus, drag and drop and
/// inline rename. With the list focused, Up and Down move, Right and Left open and close, and
/// Return (or Space) chooses.
struct SidebarView: View {
    @Bindable var state: WorkspaceState
    /// Kept for the call site; the column only ever shows collections now.
    var collectionsOnly = true
    @Environment(AppModel.self) private var model
    @Environment(\.fwOverlays) private var overlays
    @AppStorage(SettingsKey.hiddenBuiltInSources) private var hiddenSourcesRaw = ""
    @AppStorage(SettingsKey.hiddenSections) private var hiddenSectionsRaw = ""
    /// Sections that are open. Libraries, Folders, Tags and App Sets start collapsed.
    @AppStorage(SettingsKey.expandedSidebarSections) private var expandedSectionsRaw = ""
    /// Nested rows whose open state differs from their default (libraries and Smart Filters
    /// start open, everything else closed).
    @State private var flipped: Set<String> = []
    /// The keyboard cursor: the row Return chooses.
    @State private var cursor: String?
    @FocusState private var isFocused: Bool

    // MARK: Rows

    fileprivate struct Row: Identifiable {
        enum Kind {
            case header(SidebarSection)
            case add(SidebarSection)
            case library(FontLibrary)
            case set(FontSet)
            case folder(ReferencedFolder)
            case folderNode(folderID: UUID, node: FolderNode)
            case tag(Tag)
            case smartFilters
            case smartFilter(SmartFilter)
            case appSet(AppSet)
        }

        var id: String
        var kind: Kind
        var depth = 0
        /// nil when the row has nothing to open.
        var isOpen: Bool?
    }

    private var hiddenSources: Set<String> { Set(hiddenSourcesRaw.split(separator: ",").map(String.init)) }
    private var hiddenSections: Set<String> { Set(hiddenSectionsRaw.split(separator: ",").map(String.init)) }

    private var sections: [SidebarSection] {
        [SidebarSection.libraries, .folders, .tags, .tools, .appSets].filter { !hiddenSections.contains($0.rawValue) }
    }

    private func sectionIsOpen(_ section: SidebarSection) -> Bool {
        expandedSectionsRaw.split(separator: ",").contains { $0 == section.rawValue }
    }

    private func setSection(_ section: SidebarSection, open: Bool) {
        var set = Set(expandedSectionsRaw.split(separator: ",").map(String.init))
        if open { set.insert(section.rawValue) } else { set.remove(section.rawValue) }
        expandedSectionsRaw = set.sorted().joined(separator: ",")
    }

    private func isOpen(_ key: String, default open: Bool) -> Bool {
        open != flipped.contains(key)
    }

    /// Every visible row, in order, with nested rows indented under their parents.
    private var rows: [Row] {
        var result: [Row] = []
        for section in sections {
            switch section {
            case .libraries:
                let open = sectionIsOpen(.libraries)
                result.append(Row(id: "header:libraries", kind: .header(.libraries), isOpen: open))
                guard open else { continue }
                for library in model.libraries.libraries {
                    let key = "library:\(library.id)"
                    let hasSets = !model.libraries.sets(in: library.id, parent: nil).isEmpty
                    let libraryOpen = isOpen(key, default: true)
                    result.append(Row(id: key, kind: .library(library), isOpen: hasSets ? libraryOpen : nil))
                    if hasSets && libraryOpen { appendSets(in: library.id, parent: nil, depth: 1, to: &result) }
                }
                if model.libraries.libraries.isEmpty { result.append(Row(id: "add:libraries", kind: .add(.libraries))) }
            case .folders:
                let open = sectionIsOpen(.folders)
                result.append(Row(id: "header:folders", kind: .header(.folders), isOpen: open))
                guard open else { continue }
                for folder in model.folders.folders {
                    let key = "folder:\(folder.id)"
                    let nodes = model.folders.trees[folder.id] ?? []
                    let folderOpen = isOpen(key, default: false)
                    result.append(Row(id: key, kind: .folder(folder), isOpen: nodes.isEmpty ? nil : folderOpen))
                    if !nodes.isEmpty && folderOpen { appendNodes(nodes, folderID: folder.id, depth: 1, to: &result) }
                }
                if model.folders.folders.isEmpty { result.append(Row(id: "add:folders", kind: .add(.folders))) }
            case .tags:
                let open = sectionIsOpen(.tags)
                result.append(Row(id: "header:tags", kind: .header(.tags), isOpen: open))
                guard open else { continue }
                appendTags(parent: nil, depth: 0, to: &result)
                if model.organization.tags.isEmpty { result.append(Row(id: "add:tags", kind: .add(.tags))) }
            case .tools:
                // Only Smart Filters live here; the other tools are places in Go to.
                guard !hiddenSources.contains(BuiltInSource.smartFilters.rawValue) else { continue }
                let open = isOpen("smartFilters", default: true)
                let filters = model.organization.smartFilters
                result.append(Row(id: "smartFilters", kind: .smartFilters, isOpen: filters.isEmpty ? nil : open))
                if open {
                    for filter in filters {
                        result.append(Row(id: "smartFilter:\(filter.id)", kind: .smartFilter(filter), depth: 1))
                    }
                }
            case .appSets:
                let open = sectionIsOpen(.appSets)
                result.append(Row(id: "header:appSets", kind: .header(.appSets), isOpen: open))
                guard open else { continue }
                for appSet in model.organization.appSets {
                    result.append(Row(id: "appSet:\(appSet.id)", kind: .appSet(appSet)))
                }
                if model.organization.appSets.isEmpty { result.append(Row(id: "add:appSets", kind: .add(.appSets))) }
            case .overview, .cloud:
                continue
            }
        }
        return result
    }

    private func appendSets(in libraryID: UUID, parent: UUID?, depth: Int, to result: inout [Row]) {
        for set in model.libraries.sets(in: libraryID, parent: parent) {
            let key = "set:\(set.id)"
            let hasChildren = !model.libraries.sets(in: libraryID, parent: set.id).isEmpty
            let open = isOpen(key, default: false)
            result.append(Row(id: key, kind: .set(set), depth: depth, isOpen: hasChildren ? open : nil))
            if hasChildren && open { appendSets(in: libraryID, parent: set.id, depth: depth + 1, to: &result) }
        }
    }

    private func appendNodes(_ nodes: [FolderNode], folderID: UUID, depth: Int, to result: inout [Row]) {
        for node in nodes {
            let key = "node:\(folderID):\(node.path)"
            let open = isOpen(key, default: false)
            result.append(Row(id: key, kind: .folderNode(folderID: folderID, node: node), depth: depth, isOpen: node.children.isEmpty ? nil : open))
            if !node.children.isEmpty && open { appendNodes(node.children, folderID: folderID, depth: depth + 1, to: &result) }
        }
    }

    private func appendTags(parent: UUID?, depth: Int, to result: inout [Row]) {
        for tag in model.organization.children(ofTag: parent) {
            let key = "tag:\(tag.id)"
            let hasChildren = !model.organization.children(ofTag: tag.id).isEmpty
            let open = isOpen(key, default: false)
            result.append(Row(id: key, kind: .tag(tag), depth: depth, isOpen: hasChildren ? open : nil))
            if hasChildren && open { appendTags(parent: tag.id, depth: depth + 1, to: &result) }
        }
    }

    /// The place a row opens, if it is one.
    private func item(for row: Row) -> SidebarItem? {
        switch row.kind {
        case .library(let library): .library(library.id)
        case .set(let set): .set(set.id)
        case .folder(let folder): .folder(folder.id, subpath: nil)
        case .folderNode(let folderID, let node): .folder(folderID, subpath: node.path)
        case .tag(let tag): .tag(tag.id)
        case .smartFilters: .smartFilters
        case .smartFilter(let filter): .smartFilter(filter.id)
        case .appSet(let appSet): .appSet(appSet.id)
        case .header, .add: nil
        }
    }

    /// Opens or closes a row (a section header or a nested collection).
    private func setOpen(_ row: Row, _ open: Bool) {
        guard let current = row.isOpen, current != open else { return }
        Motion.withGated(Motion.reveal) {
            if case .header(let section) = row.kind {
                setSection(section, open: open)
            } else {
                flipped.formSymmetricDifference([row.id])
            }
        }
    }

    /// What a click, Return or VoiceOver's default action does on a row.
    private func activate(_ row: Row) {
        cursor = row.id
        if let item = item(for: row) {
            state.sidebarSelection = item
        } else if case .header = row.kind, let open = row.isOpen {
            setOpen(row, !open)
        } else if case .add(let section) = row.kind {
            addAction(for: section)()
        }
    }

    // MARK: Body

    var body: some View {
        let allRows = rows
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(allRows) { row in
                            rowView(row)
                                .id(row.id)
                                .overlay {
                                    if isFocused && cursor == row.id {
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(Palette.guide, lineWidth: 2)
                                            .padding(.horizontal, 4)
                                            .allowsHitTesting(false)
                                    }
                                }
                        }
                    }
                    .padding(.top, 6)
                    .padding(.bottom, 12)
                }
                .onChange(of: cursor) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
            SidebarActivityFooter()
        }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onChange(of: isFocused) { _, focused in
            guard focused, cursor == nil || !allRows.contains(where: { $0.id == cursor }) else { return }
            cursor = allRows.first { item(for: $0) == state.sidebarSelection && item(for: $0) != nil }?.id ?? allRows.first?.id
        }
        .onMoveCommand { direction in
            guard let index = allRows.firstIndex(where: { $0.id == cursor }) else {
                cursor = allRows.first?.id
                return
            }
            switch direction {
            case .up: cursor = allRows[max(0, index - 1)].id
            case .down: cursor = allRows[min(allRows.count - 1, index + 1)].id
            case .right: setOpen(allRows[index], true)
            case .left: setOpen(allRows[index], false)
            @unknown default: break
            }
        }
        .onKeyPress(keys: [.return, .space]) { _ in
            guard state.renaming == nil, let row = allRows.first(where: { $0.id == cursor }) else { return .ignored }
            activate(row)
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Collections")
        .accessibilityIdentifier("collections-list")
        .onChange(of: state.sidebarSelection) { _, item in
            // Reveal whatever gets selected (for example a library you just created).
            if let section = section(containing: item), !sectionIsOpen(section) { setSection(section, open: true) }
        }
    }

    /// The collapsible section that holds a collection, if any.
    private func section(containing item: SidebarItem?) -> SidebarSection? {
        switch item {
        case .library, .set: .libraries
        case .folder: .folders
        case .tag: .tags
        case .appSet: .appSets
        default: nil
        }
    }

    // MARK: Row views

    @ViewBuilder
    private func rowView(_ row: Row) -> some View {
        switch row.kind {
        case .header(let section):
            CollectionsHeader(title: section.title, isOpen: row.isOpen ?? false, toggle: { activate(row) }) {
                addMenuEntries(for: section)
            }
            .contextMenu { addContextMenu(for: section) }
            .modifier(FolderDrop(isActive: section == .folders, model: model))
        case .add(let section):
            CollectionAddRow(title: addTitle(for: section), help: addHelp(for: section), depth: row.depth, action: { activate(row) })
        case .library(let library):
            libraryRow(row, library)
        case .set(let set):
            setRow(row, set)
        case .folder(let folder):
            folderRow(row, folder)
        case .folderNode(let folderID, let node):
            collectionRow(row, title: node.name, glyph: "folder", count: node.fontCount)
                .fwHelp(node.path)
                .contextMenu {
                    Button("Reveal in Finder") { model.folders.reveal(folderID) }
                }
        case .tag(let tag):
            tagRow(row, tag)
        case .smartFilters:
            collectionRow(row, title: SidebarItem.smartFilters.defaultTitle, glyph: SidebarItem.smartFilters.symbolName)
                .accessibilityIdentifier("sidebar-smartFilters")
        case .smartFilter(let filter):
            smartFilterRow(row, filter)
        case .appSet(let appSet):
            appSetRow(row, appSet)
        }
    }

    /// The shared row: indent, chevron, glyph, the title (or the rename field), status and count.
    private func collectionRow<Trailing: View>(_ row: Row, title: String, glyph: String, count: Int? = nil,
                                               onRename: ((String) -> Void)? = nil,
                                               @ViewBuilder trailing: () -> Trailing = { EmptyView() }) -> some View {
        let item = item(for: row)
        let isSelected = item != nil && state.sidebarSelection == item
        let isRenaming = item != nil && state.renaming == item
        return CollectionRowView(
            title: title,
            glyph: glyph,
            depth: row.depth,
            isOpen: row.isOpen,
            isSelected: isSelected,
            count: count,
            isRenaming: isRenaming && onRename != nil,
            onToggle: { setOpen(row, !(row.isOpen ?? false)) },
            onSelect: {
                activate(row)
                isFocused = true
            },
            onRename: { name in
                if let name, name != title { onRename?(name) }
                if state.renaming == item { state.renaming = nil }
            },
            trailing: trailing()
        )
    }

    private func libraryRow(_ row: Row, _ library: FontLibrary) -> some View {
        collectionRow(row, title: library.name, glyph: "books.vertical", count: library.fontCount, onRename: { name in
            Task { await model.libraries.rename(library.id, to: name) }
        }) {
            if library.status != .ready {
                StatusGlyph(name: library.status.symbolName, label: library.status.title, isSelected: state.sidebarSelection == .library(library.id))
            } else if library.isShared {
                StatusGlyph(name: "person.2", label: String(localized: "Shared via \(library.syncProvider ?? String(localized: "a sync folder"))"),
                            isSelected: state.sidebarSelection == .library(library.id))
            }
        }
        .contextMenu {
            Button("New Set…") { newSet(in: library.id, parent: nil) }
            Button("Import Fonts into “\(library.name)”…") {
                let urls = FilePanels.chooseFontsOrFolders()
                if !urls.isEmpty { model.pendingImport = .init(urls: urls, destinationLibrary: library.id) }
            }
            Button("Rename…") { state.renaming = .library(library.id) }
            Divider()
            Button("Reveal in Finder") { model.libraries.reveal(library.id) }
            Button("Move Library…") {
                if let url = FilePanels.chooseFolder(message: String(localized: "Choose where to move this library, for example a Dropbox or iCloud Drive folder to share it."), prompt: String(localized: "Move Here")) {
                    Task { await model.libraries.move(library.id, to: url) }
                }
            }
            if library.conflictCount > 0 {
                Button("Resolve Sync Conflicts…") { state.presentingConflicts = library.id }
            }
            Button("Library Trash…") { state.presentingTrash = library.id }
            Button("Activate All Fonts in Library") {
                let faces = model.catalog.faces.values.filter { $0.location == .library(library.id) }
                Task { await model.activation.activate(Array(faces)) }
            }
            Button("Deactivate All Fonts in Library") {
                let faces = model.catalog.faces.values.filter { $0.location == .library(library.id) }
                Task { await model.activation.deactivate(Array(faces)) }
            }
            Divider()
            Button("Close Library") { Task { await model.libraries.close(library.id) } }
        }
        .rowDrop(URL.self) { urls in
            let fonts = urls.filter { $0.pathExtension != LibraryFormat.packageExtension }
            guard !fonts.isEmpty else { return false }
            model.pendingImport = .init(urls: fonts, destinationLibrary: library.id)
            return true
        }
        .accessibilityIdentifier("sidebar-library-\(library.name)")
    }

    private func setRow(_ row: Row, _ set: FontSet) -> some View {
        collectionRow(row, title: set.name, glyph: "rectangle.stack", count: set.members.count, onRename: { name in
            Task { await model.libraries.renameSet(set.id, to: name) }
        })
        .draggable(set.id.uuidString)
        .rowDrop(FaceDragPayload.self) { items in
            let faces = model.catalog.faces(withIDs: items.flatMap(\.faceIDs))
            guard !faces.isEmpty else { return false }
            Task { await model.libraries.add(faces, toSet: set.id) }
            return true
        }
        .rowDrop(String.self) { ids in
            guard let id = ids.first.flatMap(UUID.init(uuidString:)), id != set.id, model.libraries.set(id)?.libraryID == set.libraryID else { return false }
            Task { await model.libraries.moveSet(id, toParent: set.id) }
            return true
        }
        .contextMenu {
            Button("New Nested Set…") { newSet(in: set.libraryID, parent: set.id) }
            Button("Rename…") { state.renaming = .set(set.id) }
            Button("Move to Top Level") { Task { await model.libraries.moveSet(set.id, toParent: nil) } }
                .disabled(set.parentID == nil)
            Divider()
            Button("Activate Set") { Task { await model.activation.activate(model.resolve(set.members)) } }
            Button("Deactivate Set") { Task { await model.activation.deactivate(model.resolve(set.members)) } }
            Divider()
            Button("Delete Set…", role: .destructive) {
                overlays?.alert(
                    title: String(localized: "Delete the set “\(set.name)”?"),
                    message: String(localized: "Nested sets are deleted too. The fonts themselves stay in the library."),
                    actions: [
                        .cancel(),
                        .destructive(String(localized: "Delete Set")) { Task { await model.libraries.deleteSet(set.id) } },
                    ])
            }
        }
    }

    private func folderRow(_ row: Row, _ folder: ReferencedFolder) -> some View {
        collectionRow(row, title: folder.name, glyph: "folder", onRename: { name in
            model.folders.rename(folder.id, to: name)
        }) {
            if folder.status != .ready {
                StatusGlyph(name: folder.status.symbolName, label: folder.status.title, isSelected: state.sidebarSelection == .folder(folder.id, subpath: nil))
            }
        }
        .fwHelp(folder.path)
        .modifier(FolderDrop(isActive: true, model: model))
        .contextMenu {
            Button("Rescan") { Task { await model.folders.rescan(folder.id) } }
            Button("Reveal in Finder") { model.folders.reveal(folder.id) }
            Button("Rename…") { state.renaming = .folder(folder.id, subpath: nil) }
            if folder.status == .permissionDenied || folder.status == .missing {
                Button("Locate Folder…") {
                    if let url = FilePanels.chooseFolder(message: String(localized: "Choose “\(folder.name)” again so Fontwell can read it."), prompt: String(localized: "Choose")) {
                        Task { await model.folders.reauthorize(folder.id, url: url) }
                    }
                }
            }
            Divider()
            Button("Activate All Fonts in Folder") {
                Task { await model.activation.activate(Array(model.catalog.faces.values.filter { $0.location == .folder(folder.id) })) }
            }
            Button("Deactivate All Fonts in Folder") {
                Task { await model.activation.deactivate(Array(model.catalog.faces.values.filter { $0.location == .folder(folder.id) })) }
            }
            Divider()
            Button("Remove Folder from Fontwell") { Task { await model.folders.removeFolder(folder.id) } }
        }
    }

    private func tagRow(_ row: Row, _ tag: Tag) -> some View {
        collectionRow(row, title: tag.name, glyph: "tag", count: model.organization.keys(taggedWith: tag.id).count, onRename: { name in
            model.organization.renameTag(tag.id, to: name)
        })
        .draggable("tag:" + tag.id.uuidString)
        .rowDrop(FaceDragPayload.self) { items in
            let faces = model.catalog.faces(withIDs: items.flatMap(\.faceIDs))
            guard !faces.isEmpty else { return false }
            model.organization.setTag(tag.id, on: faces.map(\.metadataKey), assigned: true)
            return true
        }
        .rowDrop(String.self) { ids in
            guard let raw = ids.first, raw.hasPrefix("tag:"), let id = UUID(uuidString: String(raw.dropFirst(4))), id != tag.id else { return false }
            model.organization.moveTag(id, toParent: tag.id)
            return true
        }
        .contextMenu {
            Button("New Nested Tag…") {
                askForName(title: String(localized: "New Tag"), message: nil, placeholder: String(localized: "Tag name")) { name in
                    model.organization.createTag(name: name, parent: tag.id)
                }
            }
            Button("Rename…") { state.renaming = .tag(tag.id) }
            Button("Move to Top Level") { model.organization.moveTag(tag.id, toParent: nil) }
                .disabled(tag.parentID == nil)
            Divider()
            Button("Delete Tag", role: .destructive) { model.organization.deleteTag(tag.id) }
        }
    }

    private func smartFilterRow(_ row: Row, _ filter: SmartFilter) -> some View {
        collectionRow(row, title: filter.name, glyph: filter.symbolName, onRename: { name in
            var updated = filter
            updated.name = name
            model.organization.saveSmartFilter(updated)
        })
        // Drag a smart filter onto another to reorder them.
        .draggable("smartFilter:" + filter.id.uuidString)
        .rowDrop(String.self) { ids in
            let filters = model.organization.smartFilters
            guard let raw = ids.first, raw.hasPrefix("smartFilter:"),
                  let id = UUID(uuidString: String(raw.dropFirst("smartFilter:".count))), id != filter.id,
                  let from = filters.firstIndex(where: { $0.id == id }),
                  let to = filters.firstIndex(where: { $0.id == filter.id }) else { return false }
            model.organization.moveSmartFilters(from: IndexSet(integer: from), to: from < to ? to + 1 : to)
            return true
        }
        .contextMenu {
            Button("Edit Smart Filter…") { state.editingSmartFilter = filter }
            Button("Duplicate") { _ = model.organization.duplicateSmartFilter(filter.id) }
            Button("Rename…") { state.renaming = .smartFilter(filter.id) }
            Divider()
            Button("Delete", role: .destructive) { model.organization.deleteSmartFilter(filter.id) }
        }
    }

    private func appSetRow(_ row: Row, _ appSet: AppSet) -> some View {
        let runtime = model.activation.appSetRuntime[appSet.id]
        let isSelected = state.sidebarSelection == .appSet(appSet.id)
        return collectionRow(row, title: appSet.name, glyph: "app", count: appSet.members.count, onRename: { name in
            var updated = appSet
            updated.name = name
            model.organization.saveAppSet(updated)
        }) {
            if runtime?.isClaimed == true {
                StatusGlyph(name: "bolt.fill", label: String(localized: "Active while \(appSet.appName) runs"), isSelected: isSelected)
            } else if !appSet.isEnabled {
                StatusGlyph(name: "pause.circle", label: String(localized: "Paused"), isSelected: isSelected)
            }
        }
        .rowDrop(FaceDragPayload.self) { items in
            let faces = model.catalog.faces(withIDs: items.flatMap(\.faceIDs))
            guard !faces.isEmpty else { return false }
            model.organization.addMembers(faces.map(FaceReference.init), toAppSet: appSet.id)
            Task { await model.activation.reconcileAppSets() }
            return true
        }
        .contextMenu {
            Button(appSet.isEnabled ? "Pause App Set" : "Resume App Set") {
                var updated = appSet
                updated.isEnabled.toggle()
                model.organization.saveAppSet(updated)
                Task { await model.activation.reconcileAppSets() }
            }
            Button("Rename…") { state.renaming = .appSet(appSet.id) }
            Divider()
            Button("Delete App Set", role: .destructive) {
                model.organization.deleteAppSet(appSet.id)
                Task { await model.activation.reconcileAppSets() }
            }
        }
    }

    // MARK: Adding

    @FWMenuBuilder
    private func addMenuEntries(for section: SidebarSection) -> [FWMenuEntry] {
        switch section {
        case .libraries:
            FWMenuItem(String(localized: "New Library…")) { state.newLibraryPrompt = true }
            FWMenuItem(String(localized: "Open Library…")) { openLibrary() }
        case .folders:
            FWMenuItem(String(localized: "Add Folder…")) { addFolder() }
        case .tags:
            FWMenuItem(String(localized: "New Tag…")) { newTag() }
        case .appSets:
            FWMenuItem(String(localized: "New App Set…")) { newAppSet(model: model, state: state) }
        default:
            []
        }
    }

    @ViewBuilder
    private func addContextMenu(for section: SidebarSection) -> some View {
        switch section {
        case .libraries:
            Button("New Library…") { state.newLibraryPrompt = true }
            Button("Open Library…") { openLibrary() }
        case .folders:
            Button("Add Folder…") { addFolder() }
        case .tags:
            Button("New Tag…") { newTag() }
        case .appSets:
            Button("New App Set…") { newAppSet(model: model, state: state) }
        default:
            EmptyView()
        }
    }

    private func addAction(for section: SidebarSection) -> () -> Void {
        switch section {
        case .libraries: { state.newLibraryPrompt = true }
        case .folders: { addFolder() }
        case .tags: { newTag() }
        case .appSets: { newAppSet(model: model, state: state) }
        default: {}
        }
    }

    private func addTitle(for section: SidebarSection) -> String {
        switch section {
        case .libraries: String(localized: "New Library…")
        case .folders: String(localized: "Add Folder…")
        case .tags: String(localized: "New Tag…")
        case .appSets: String(localized: "New App Set…")
        default: ""
        }
    }

    private func addHelp(for section: SidebarSection) -> String {
        switch section {
        case .libraries: String(localized: "A portable library you can keep in Dropbox, Google Drive or iCloud Drive")
        case .folders: String(localized: "Index a folder of fonts in place. Fontwell watches it and never copies its files.")
        case .tags: String(localized: "Tag fonts by dragging them onto a tag")
        case .appSets: String(localized: "Activate fonts automatically while an app is open")
        default: ""
        }
    }

    private func addFolder() {
        guard let url = FilePanels.chooseFolder(message: String(localized: "Choose a folder of fonts. Fontwell indexes it in place and never copies, moves or deletes its files."), prompt: String(localized: "Add Folder")) else { return }
        Task {
            if let id = await model.folders.addFolder(url) { state.sidebarSelection = .folder(id, subpath: nil) }
        }
    }

    private func openLibrary() {
        guard let url = FilePanels.chooseLibrary() else { return }
        Task {
            if let id = await model.libraries.open(url: url) { state.sidebarSelection = .library(id) }
        }
    }

    private func newTag() {
        askForName(title: String(localized: "New Tag"), message: String(localized: "Use “/” to nest tags, for example Brand/Headlines."), placeholder: String(localized: "Tag name")) { name in
            if let tag = model.organization.ensureTag(path: name) { state.sidebarSelection = .tag(tag.id) }
        }
    }

    private func newSet(in libraryID: UUID, parent: UUID?) {
        askForName(title: String(localized: "New Set"), message: nil, placeholder: String(localized: "Set name")) { name in
            Task {
                if let set = await model.libraries.createSet(name: name, in: libraryID, parent: parent) {
                    state.sidebarSelection = .set(set.id)
                }
            }
        }
    }

    /// Asks for a name in a Fontwell dialog over the window.
    private func askForName(title: String, message: String?, placeholder: String, completion: @escaping @MainActor (String) -> Void) {
        guard let overlays else { return }
        let id = UUID()
        let close: @MainActor () -> Void = { overlays.remove(id: id) }
        overlays.present(id: id, dismissible: true, onDismiss: close, content: AnyView(
            NamePromptCard(title: title, message: message, placeholder: placeholder, onCancel: close) { name in
                close()
                completion(name)
            }
        ))
    }
}

@MainActor
func newAppSet(model: AppModel, state: WorkspaceState) {
    guard let url = FilePanels.chooseApplication(), let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier else { return }
    let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    let appSet = AppSet(name: name, bundleIdentifier: bundleID, appName: name, appPath: url.path, members: state.selectedFaces(in: model.catalog).map(FaceReference.init))
    model.organization.saveAppSet(appSet)
    state.sidebarSelection = .appSet(appSet.id)
    Task { await model.activation.reconcileAppSets() }
}

// MARK: - Row pieces

/// A collection row: Fontwell's row (ink when selected), indented by depth, with a chevron for
/// rows that open, a glyph, the title (an inline field while renaming), status and a count.
private struct CollectionRowView<Trailing: View>: View {
    var title: String
    var glyph: String
    var depth: Int
    var isOpen: Bool?
    var isSelected: Bool
    var count: Int?
    var isRenaming: Bool
    var onToggle: () -> Void
    var onSelect: () -> Void
    /// The new name, or nil when renaming was cancelled.
    var onRename: (String?) -> Void
    var trailing: Trailing

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if let isOpen {
                    Button(action: onToggle) {
                        IndexGlyph(isOpen ? "chevron.down" : "chevron.right", size: 9)
                            .frame(width: 14, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isOpen ? Text("Collapse \(title)") : Text("Expand \(title)"))
                } else {
                    Color.clear.frame(width: 14, height: 1)
                }
            }
            .foregroundStyle(isSelected ? Palette.onInk.opacity(0.8) : Palette.ink2)
            IndexGlyph(glyph)
                .glyphSize(13)
                .foregroundStyle(isSelected ? Palette.onInk : Palette.ink2)
                .frame(width: 18)
                .accessibilityHidden(true)
            if isRenaming {
                RenameField(title: title, onDone: onRename)
            } else {
                Text(title)
                    .font(.fw(.body, isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            trailing
            if let count {
                Text(count.formatted())
                    .font(.fw(.caption, .medium))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? Palette.onInk.opacity(0.8) : Palette.ink3)
                    .lineLimit(1)
                    .accessibilityLabel(Text("\(count) fonts"))
            }
        }
        .padding(.leading, CGFloat(depth) * 16)
        .fwRow(isSelected: isSelected, height: 30, rule: false)
        .onTapGesture(perform: onSelect)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(.default, onSelect)
    }
}

/// The inline rename field: a Fontwell field; Return saves, Escape or clicking away cancels or
/// saves as macOS does.
private struct RenameField: View {
    var title: String
    var onDone: (String?) -> Void
    @State private var draft = ""
    @State private var finished = false
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Name", text: $draft)
            .textFieldStyle(.plain)
            .font(.fw(.body, .medium))
            .foregroundStyle(Palette.ink)
            .focused($focused)
            .fwField(isFocused: focused, height: 24)
            .onAppear { draft = title }
            .task {
                // The field isn't in the window yet in onAppear; try a few times.
                for delay in [0, 50, 150] {
                    if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                    focused = true
                    if focused { return }
                }
            }
            .onSubmit { finish(save: true) }
            .onExitCommand { finish(save: false) }
            .onChange(of: focused) { _, isFocused in if !isFocused { finish(save: true) } }
            .accessibilityLabel("Name")
    }

    private func finish(save: Bool) {
        guard !finished else { return }
        finished = true
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        onDone(save && !name.isEmpty ? name : nil)
    }
}

/// A small status mark at a row's trailing edge, with its meaning as a tooltip and for VoiceOver.
private struct StatusGlyph: View {
    var name: String
    var label: String
    var isSelected: Bool

    var body: some View {
        IndexGlyph(name)
            .glyphSize(12)
            .foregroundStyle(isSelected ? Palette.onInk : Palette.ink2)
            .fwHelp(label)
            .accessibilityLabel(label)
    }
}

/// A section heading ("Libraries"): a chevron and the name in small semibold ink3; the add menu
/// appears on hover (and stays reachable with VoiceOver and the right-click menu).
private struct CollectionsHeader: View {
    var title: String
    var isOpen: Bool
    var toggle: () -> Void
    @FWMenuBuilder var entries: () -> [FWMenuEntry]
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            Button(action: toggle) {
                HStack(spacing: 6) {
                    IndexGlyph(isOpen ? "chevron.down" : "chevron.right", size: 9)
                        .frame(width: 14)
                    Text(title)
                        .font(.fw(.small, .semibold))
                    Spacer(minLength: 4)
                }
                .foregroundStyle(Palette.ink3)
                .frame(height: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(isOpen ? Text("Expanded") : Text("Collapsed"))
            .accessibilityAddTraits(.isHeader)
            FWMenu(minWidth: 180, entries: entries) {
                IndexGlyph("plus", size: 10)
            }
            .buttonStyle(IndexIconButtonStyle(size: 22))
            .fixedSize()
            .opacity(isHovered ? 1 : 0)
            .accessibilityLabel(Text("Add to \(title)"))
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }
}

/// The single "New …" row shown in an empty section.
private struct CollectionAddRow: View {
    var title: String
    var help: String
    var depth: Int
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Color.clear.frame(width: 14, height: 1)
                IndexGlyph("plus").glyphSize(12).frame(width: 18)
                Text(title).font(.fw(.body, .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(Palette.ink2)
            .padding(.leading, CGFloat(depth) * 16)
            .fwRow(height: 30, rule: false)
        }
        .buttonStyle(.plain)
        .fwHelp(help)
    }
}

/// Folders dropped on the Folders heading or a folder are added to Fontwell.
private struct FolderDrop: ViewModifier {
    var isActive: Bool
    var model: AppModel

    @ViewBuilder
    func body(content: Content) -> some View {
        if isActive {
            content.rowDrop(URL.self) { urls in
                let folders = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
                Task { for folder in folders { await model.folders.addFolder(folder) } }
                return !folders.isEmpty
            }
        } else {
            content
        }
    }
}

/// A drop target that outlines the row in the focus blue while something is dragged over it.
private struct RowDrop<Payload: Transferable>: ViewModifier {
    var action: ([Payload]) -> Bool
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .dropDestination(for: Payload.self) { items, _ in action(items) } isTargeted: { isTargeted = $0 }
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Palette.guide, lineWidth: 2)
                        .padding(.horizontal, 4)
                        .allowsHitTesting(false)
                }
            }
    }
}

private extension View {
    func rowDrop<Payload: Transferable>(_ type: Payload.Type, action: @escaping ([Payload]) -> Bool) -> some View {
        modifier(RowDrop(action: action))
    }
}

/// Asks for a name (a new tag or set): a Fontwell dialog with a field. Return saves, Escape
/// cancels.
private struct NamePromptCard: View {
    var title: String
    var message: String?
    var placeholder: String
    var onCancel: @MainActor () -> Void
    var onSave: @MainActor (String) -> Void
    @State private var name = ""
    @FocusState private var focused: Bool

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.fw(size: 17, .semibold))
                .accessibilityAddTraits(.isHeader)
            if let message {
                Text(message)
                    .font(.fw(.body))
                    .foregroundStyle(Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextField(placeholder, text: $name)
                .textFieldStyle(.plain)
                .focused($focused)
                .fwField(isFocused: focused)
                .onSubmit(save)
                .padding(.top, 4)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Cancel", action: onCancel)
                    .buttonStyle(IndexButtonStyle(kind: .secondary))
                Button("OK", action: save)
                    .buttonStyle(IndexButtonStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty)
            }
            .padding(.top, 8)
        }
        .padding(22)
        .frame(width: 380, alignment: .leading)
        .fwCard(radius: 20)
        .task {
            for delay in [0, 50, 150, 400] {
                if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                focused = true
                if focused { return }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("name-prompt")
    }

    private func save() {
        guard !trimmed.isEmpty else { return }
        onSave(trimmed)
    }
}

/// Background activity under the collections: the current job with its progress and Cancel.
struct SidebarActivityFooter: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let job = model.jobs.jobs.first {
            HStack(spacing: 10) {
                if job.total > 0 {
                    FWProgressBar(fraction: job.fraction).frame(width: 36)
                } else {
                    FWSpinner()
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(job.title).font(.fw(.body, .medium)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    if job.total > 0 {
                        Text("\(job.completed) of \(job.total)").font(.fw(.caption)).foregroundStyle(Palette.ink2).monospacedDigit()
                    }
                }
                Spacer(minLength: 4)
                if job.isCancellable {
                    Button {
                        model.jobs.cancel(job.id)
                    } label: {
                        IndexGlyph("xmark", size: 9)
                    }
                    .buttonStyle(IndexIconButtonStyle(size: 22))
                    .fwHelp("Cancel")
                    .accessibilityLabel("Cancel \(job.title)")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.softFill))
            .padding(8)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("activity-footer")
        }
    }
}

// MARK: - Native outline restyling (used by the font list and onboarding)

/// Restyles the native outline the List or Table it sits behind is drawn with: switches off
/// macOS's selection highlight (drawn as glass) when asked, and replaces the disclosure triangles
/// with Fontwell's square chevrons. Keyboard navigation, VoiceOver, expanding and drag and drop
/// stay native.
struct ListHighlightRemover: NSViewRepresentable {
    /// Only tables within this width range are changed, so the sidebar and the font list never
    /// restyle each other.
    var maxWidth: CGFloat = .infinity
    var minWidth: CGFloat = 0
    var removesHighlight = true

    final class Coordinator {
        var observers: [NSObjectProtocol] = []
        weak var table: NSTableView?
        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { apply(from: view, coordinator: context.coordinator) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { apply(from: view, coordinator: context.coordinator) }
    }

    private func apply(from view: NSView, coordinator: Coordinator) {
        var ancestor = view.superview
        while let current = ancestor {
            if let table = Self.table(in: current, minWidth: minWidth, maxWidth: maxWidth) {
                if removesHighlight {
                    if table.selectionHighlightStyle != .none { table.selectionHighlightStyle = .none }
                    table.backgroundColor = .clear
                }
                Self.restyleDisclosures(in: table)
                if coordinator.table !== table {
                    coordinator.table = table
                    coordinator.observers.forEach(NotificationCenter.default.removeObserver)
                    coordinator.observers = []
                    // Rows are created as they scroll into view or expand; restyle them then.
                    let names: [Notification.Name] = [NSView.boundsDidChangeNotification, NSOutlineView.itemDidExpandNotification, NSOutlineView.itemDidCollapseNotification, NSTableView.selectionDidChangeNotification]
                    for name in names {
                        let object: AnyObject? = name == NSView.boundsDidChangeNotification ? table.enclosingScrollView?.contentView : table
                        table.enclosingScrollView?.contentView.postsBoundsChangedNotifications = true
                        coordinator.observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak table] _ in
                            MainActor.assumeIsolated {
                                if let table { Self.restyleDisclosures(in: table) }
                            }
                        })
                    }
                }
                return
            }
            ancestor = current.superview
        }
    }

    private static func table(in view: NSView, minWidth: CGFloat, maxWidth: CGFloat) -> NSTableView? {
        if let table = view as? NSTableView {
            let width = table.enclosingScrollView?.frame.width ?? 0
            if width <= maxWidth && width >= minWidth { return table }
        }
        for subview in view.subviews {
            if let found = table(in: subview, minWidth: minWidth, maxWidth: maxWidth) { return found }
        }
        return nil
    }

    private static func restyleDisclosures(in table: NSTableView) {
        DispatchQueue.main.async {
            table.enumerateAvailableRowViews { rowView, _ in restyle(rowView) }
            // Section headers in a sidebar are floating group rows outside the row enumeration.
            if let clip = table.enclosingScrollView?.contentView { restyle(clip) }
        }
    }

    private static func restyle(_ view: NSView) {
        for subview in view.subviews {
            if let button = subview as? NSButton, isDisclosure(button) {
                if button.image !== SquareChevron.closed {
                    button.image = SquareChevron.closed
                    button.alternateImage = SquareChevron.open
                    button.imageScaling = .scaleNone
                    button.contentTintColor = .fontwellInk2
                }
            } else {
                restyle(subview)
            }
        }
    }

    private static func isDisclosure(_ button: NSButton) -> Bool {
        let identifier = button.identifier?.rawValue ?? ""
        return identifier == NSOutlineView.disclosureButtonIdentifier.rawValue
            || identifier == NSOutlineView.showHideButtonIdentifier.rawValue
            || identifier.localizedCaseInsensitiveContains("disclosure")
            || button.bezelStyle == .disclosure
    }
}

/// Fontwell's square chevrons as template images for native disclosure buttons.
enum SquareChevron {
    static let closed = image(points: [CGPoint(x: 3.5, y: 2), CGPoint(x: 7, y: 5.5), CGPoint(x: 3.5, y: 9)])
    static let open = image(points: [CGPoint(x: 2, y: 3.5), CGPoint(x: 5.5, y: 7), CGPoint(x: 9, y: 3.5)])

    private static func image(points: [CGPoint]) -> NSImage {
        let image = NSImage(size: NSSize(width: 11, height: 11), flipped: true) { _ in
            let path = NSBezierPath()
            path.move(to: points[0])
            for point in points.dropFirst() { path.line(to: point) }
            path.lineWidth = 1.3
            path.lineCapStyle = .square
            path.lineJoinStyle = .miter
            NSColor.black.setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}
