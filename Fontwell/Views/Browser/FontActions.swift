import AppKit
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Internal drag type carrying face identifiers between the browser and the sidebar.
    static let fontwellFaces = UTType(exportedAs: "app.fontwell.faces")
}

/// Drag payload: face IDs for in-app drops (sets, tags, App Sets), plus a file URL for Finder.
struct FaceDragPayload: Codable, Transferable {
    var faceIDs: [UUID]
    var fileURL: URL

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .fontwellFaces)
        ProxyRepresentation(exporting: \.fileURL)
    }
}

/// Runs the user-facing font actions. Shared by context menus, toolbar buttons and menu commands
/// so behaviour and wording stay identical everywhere.
@MainActor
struct FontActionRunner {
    var model: AppModel
    var state: WorkspaceState?

    func activate(_ faces: [FontFace], temporary: Bool = false) {
        guard !faces.isEmpty else { return }
        Task { await model.activation.activate(faces, temporary: temporary) }
    }

    func deactivate(_ faces: [FontFace]) {
        guard !faces.isEmpty else { return }
        Task { await model.activation.deactivate(faces) }
    }

    func toggleFavorite(_ faces: [FontFace]) {
        model.organization.toggleFavorite(faces.map(\.metadataKey))
    }

    func apply(_ face: FontFace) {
        Task { await model.integrations.applyFont(face) }
    }

    func exportFonts(_ faces: [FontFace]) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Export Here")
        panel.message = String(localized: "Choose a folder for copies of the selected font files. The originals aren't changed.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            let result = await model.export(faces, to: url)
            if result.isCompleteSuccess {
                model.jobs.showToast(String(localized: "Exported \(result.succeeded.count) font files"), symbol: "square.and.arrow.up")
            } else {
                model.jobs.presentedResult = result
            }
        }
    }

    func requestRemoval(_ faces: [FontFace]) {
        guard let state, let request = state.removalRequest(for: faces) else { return }
        state.removal = request
    }
}

/// The context menu for fonts in the browser. A right-click menu, so it stays macOS's (as do
/// the Tags, Add to Set, Add to App Set and Category submenus below, which only appear in it).
struct FontContextMenu: View {
    var faces: [FontFace]
    var state: WorkspaceState
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let runner = FontActionRunner(model: model, state: state)
        let activatable = faces.filter { $0.format.canActivate }
        Button("Activate", glyph: "checkmark.circle") { runner.activate(faces) }
            .disabled(activatable.isEmpty)
        Button("Activate Temporarily", glyph: "clock") { runner.activate(faces, temporary: true) }
            .disabled(activatable.isEmpty)
        Button("Deactivate", glyph: "circle.slash") { runner.deactivate(faces) }
        if let face = faces.first, faces.count == 1 {
            Divider()
            Button(applyTitle, glyph: "character.cursor.ibeam") { runner.apply(face) }
                .disabled(!face.format.canActivate)
            Button("Show Details", glyph: "info.circle") { openWindow(id: "detail", value: face.id) }
        }
        Divider()
        let allFavorite = faces.allSatisfy { model.organization.isFavorite($0.metadataKey) }
        Button(allFavorite ? "Remove Star" : "Star", glyph: allFavorite ? "star.slash" : "star") { runner.toggleFavorite(faces) }
        TagMenu(faces: faces)
        SetMenu(faces: faces)
        AppSetMenu(faces: faces)
        CategoryMenu(faces: faces)
        Divider()
        Button("Reveal in Finder", glyph: "folder") { model.reveal(faces) }
        Button("Copy PostScript Name", glyph: "doc.on.doc") { model.copyNames(faces) }
        Button("Copy Path", glyph: "link") { model.copyPaths(faces) }
        Button("Export Copies…", glyph: "square.and.arrow.up") { runner.exportFonts(faces) }
        Divider()
        Button(removeTitle, glyph: "minus.circle", role: .destructive) { runner.requestRemoval(faces) }
    }

    private var applyTitle: String {
        if let descriptor = model.integrations.applyTargetDescriptor { return String(localized: "Apply to Selection in \(descriptor.name)") }
        return String(localized: "Apply Font…")
    }

    private var removeTitle: String {
        switch state.sidebarSelection {
        case .set: String(localized: "Remove from Set")
        case .tag: String(localized: "Remove Tag")
        case .appSet: String(localized: "Remove from App Set")
        case .library: String(localized: "Delete from Library…")
        default: String(localized: "Remove…")
        }
    }
}

struct TagMenu: View {
    var faces: [FontFace]
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu("Tags", glyph: "tag") {
            let keys = faces.map(\.metadataKey)
            ForEach(flattenedTags, id: \.tag.id) { entry in
                let assigned = keys.allSatisfy { model.organization.tagAssignments[$0]?.contains(entry.tag.id) == true }
                Toggle(isOn: Binding(get: { assigned }, set: { model.organization.setTag(entry.tag.id, on: keys, assigned: $0) })) {
                    Text(String(repeating: "   ", count: entry.depth) + entry.tag.name)
                }
            }
            if !model.organization.tags.isEmpty { Divider() }
            Button("New Tag…") { promptNewTag(keys: keys) }
        }
    }

    private var flattenedTags: [(tag: Tag, depth: Int)] {
        var result: [(Tag, Int)] = []
        func walk(_ parent: UUID?, _ depth: Int) {
            for tag in model.organization.children(ofTag: parent) {
                result.append((tag, depth))
                walk(tag.id, depth + 1)
            }
        }
        walk(nil, 0)
        return result
    }

    private func promptNewTag(keys: [FaceKey]) {
        guard let name = TextPrompt.run(title: String(localized: "New Tag"), message: String(localized: "Use “/” to nest tags, for example Brand/Headlines."), placeholder: String(localized: "Tag name")) else { return }
        if let tag = model.organization.ensureTag(path: name) {
            model.organization.setTag(tag.id, on: keys, assigned: true)
        }
    }
}

struct SetMenu: View {
    var faces: [FontFace]
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu("Add to Set", glyph: "rectangle.stack.badge.plus") {
            ForEach(model.libraries.writableLibraries) { library in
                Section(library.name) {
                    ForEach(flattenedSets(library.id), id: \.set.id) { entry in
                        Button(String(repeating: "   ", count: entry.depth) + entry.set.name) {
                            Task { await model.libraries.add(faces, toSet: entry.set.id) }
                        }
                    }
                    Button("New Set in \(library.name)…") {
                        guard let name = TextPrompt.run(title: String(localized: "New Set"), message: nil, placeholder: String(localized: "Set name")) else { return }
                        Task { await model.libraries.createSet(name: name, in: library.id, members: faces.map(FaceReference.init)) }
                    }
                }
            }
            if model.libraries.writableLibraries.isEmpty {
                Button("Create a Library First…") {
                    Task { _ = await model.libraries.ensureDefaultLibrary() }
                }
            }
        }
    }

    private func flattenedSets(_ libraryID: UUID) -> [(set: FontSet, depth: Int)] {
        var result: [(FontSet, Int)] = []
        func walk(_ parent: UUID?, _ depth: Int) {
            for set in model.libraries.sets(in: libraryID, parent: parent) {
                result.append((set, depth))
                walk(set.id, depth + 1)
            }
        }
        walk(nil, 0)
        return result
    }
}

struct AppSetMenu: View {
    var faces: [FontFace]
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu("Add to App Set", glyph: "app.badge") {
            ForEach(model.organization.appSets) { appSet in
                Button(appSet.name) { model.organization.addMembers(faces.map(FaceReference.init), toAppSet: appSet.id) }
            }
            if model.organization.appSets.isEmpty {
                Text("No App Sets yet")
            }
        }
    }
}

struct CategoryMenu: View {
    var faces: [FontFace]
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu("Category", glyph: "square.grid.3x1.below.line.grid.1x2") {
            ForEach(FontCategory.allCases) { category in
                Button(category.displayName) { model.organization.setCategory(category, for: faces.map(\.metadataKey)) }
            }
            Divider()
            Button("Use Detected Category") { model.organization.setCategory(nil, for: faces.map(\.metadataKey)) }
        }
    }
}

/// A small modal text prompt used for quick naming (tags, sets, libraries), drawn as a Fontwell
/// dialog card over the dimmed window (no macOS alert). It runs modally, so callers get the name
/// back directly: Return or OK confirms, Escape or Cancel returns nil.
@MainActor
enum TextPrompt {
    static func run(title: String, message: String?, placeholder: String, initial: String = "") -> String? {
        let parent = NSApp.keyWindow ?? NSApp.mainWindow
        let box = TextPromptBox(text: initial)
        let panel = FWPopupPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.acceptsKey = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .modalPanel
        panel.isReleasedWhenClosed = false
        panel.appearance = parent?.effectiveAppearance
        let view = TextPromptView(title: title, message: message, placeholder: placeholder, box: box, dimsBackground: parent != nil) { confirmed in
            box.confirmed = confirmed
            NSApp.stopModal()
        }
        panel.contentView = NSHostingView(rootView: view.fontwellDesign().defaultAppStorage(.fontwell))
        if let parent {
            // Cover the window, so the card sits over it dimmed like Fontwell's other dialogs.
            panel.setFrame(parent.frame, display: false)
            parent.addChildWindow(panel, ordered: .above)
        } else {
            let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 600)
            panel.setFrame(NSRect(x: screen.midX - 230, y: screen.midY - 150, width: 460, height: 300), display: false)
        }
        panel.makeKeyAndOrderFront(nil)
        NSApp.runModal(for: panel)
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        parent?.makeKeyAndOrderFront(nil)
        guard box.confirmed else { return nil }
        let value = box.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

@MainActor
private final class TextPromptBox {
    var text: String
    var confirmed = false
    init(text: String) { self.text = text }
}

/// The prompt's card: title, message, a Fontwell field, Cancel and OK.
private struct TextPromptView: View {
    var title: String
    var message: String?
    var placeholder: String
    let box: TextPromptBox
    var dimsBackground: Bool
    var finish: (Bool) -> Void

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            if dimsBackground {
                Color.black.opacity(0.32)
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.fw(size: 17, .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let message, !message.isEmpty {
                    Text(message)
                        .font(.fw(.body))
                        .foregroundStyle(Palette.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                TextField(placeholder, text: $text, prompt: Text(placeholder).foregroundStyle(Palette.ink3))
                    .textFieldStyle(.plain)
                    .font(.fw(.body))
                    .focused($focused)
                    .onSubmit { finish(true) }
                    .fwField(isFocused: focused)
                    .onChange(of: text) { _, value in box.text = value }
                    .accessibilityLabel(placeholder)
                    .accessibilityIdentifier("text-prompt-field")
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    Button("Cancel") { finish(false) }
                        .buttonStyle(IndexButtonStyle(kind: .secondary))
                        .keyboardShortcut(.cancelAction)
                    Button("OK") { finish(true) }
                        .buttonStyle(IndexButtonStyle(kind: .primary))
                        .keyboardShortcut(.defaultAction)
                }
                .padding(.top, 8)
            }
            .foregroundStyle(Palette.ink)
            .padding(22)
            .frame(width: 380, alignment: .leading)
            .fwCard(radius: 20)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityIdentifier("text-prompt")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { text = box.text }
        .task {
            // Focus the field once it is in the panel (onAppear is too early on macOS).
            for delay in [0, 50, 150, 400] {
                if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                focused = true
                try? await Task.sleep(for: .milliseconds(30))
                if focused { return }
            }
        }
    }
}

/// File panels used across the app.
@MainActor
enum FilePanels {
    static func chooseFontsOrFolders() -> [URL] {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.font, .folder, UTType(filenameExtension: "woff") ?? .font, UTType(filenameExtension: "woff2") ?? .font, UTType(filenameExtension: "dfont") ?? .font]
        panel.prompt = String(localized: "Import")
        panel.message = String(localized: "Choose font files or folders to import into a library.")
        return panel.runModal() == .OK ? panel.urls : []
    }

    static func chooseFolder(message: String, prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = prompt
        panel.message = message
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func chooseLibrary() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.treatsFilePackagesAsDirectories = false
        panel.allowedContentTypes = [UTType(exportedAs: "app.fontwell.library")]
        panel.prompt = String(localized: "Open Library")
        panel.message = String(localized: "Choose a Fontwell library. It can live in Dropbox, Google Drive, Box, iCloud Drive, a network share or an external drive.")
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func chooseDocument() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowedContentTypes = DocumentFontParser.supportedExtensions.compactMap { UTType(filenameExtension: $0) }
        panel.prompt = String(localized: "Check")
        panel.message = String(localized: "Choose a saved document. Fontwell lists the fonts it uses that aren't active.")
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func chooseApplication() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = String(localized: "Choose App")
        panel.message = String(localized: "Choose the app whose fonts should be activated while it's open.")
        return panel.runModal() == .OK ? panel.url : nil
    }
}
