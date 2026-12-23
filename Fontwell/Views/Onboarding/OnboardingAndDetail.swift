import SwiftUI

/// Create, rename, reorder, edit and delete custom preview presets.
struct PresetEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.fwDismiss) private var dismiss
    @State private var selection: UUID?
    @FocusState private var nameFocused: Bool
    @FocusState private var textFocused: Bool
    @FocusState private var listFocused: Bool

    var body: some View {
        FWSheetCard(width: 640) {
            VStack(alignment: .leading, spacing: 16) {
                SheetTitle(light: "Preview", bold: "presets")
                HStack(alignment: .top, spacing: 12) {
                    presetList
                    detail
                }
                HStack {
                    Button {
                        let preset = model.presets.add(name: String(localized: "New Preset"), text: "Hamburgefontsiv")
                        selection = preset.id
                    } label: {
                        Label("New Preset", glyph: "plus")
                    }
                    .buttonStyle(IndexButtonStyle(kind: .secondary))
                    Spacer()
                    Button("Done") { dismiss() }
                        .buttonStyle(IndexButtonStyle(kind: .primary))
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(22)
        }
        .frame(minHeight: 360, maxHeight: 460)
    }

    // MARK: List

    /// Built-in and custom presets as Fontwell rows. Up and Down move the selection, Delete
    /// removes a custom preset, ⌥⌘Up and ⌥⌘Down (or dragging) reorder custom presets.
    private var presetList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                listHeader("Built-in")
                ForEach(PreviewPreset.builtIns) { preset in
                    presetRow(preset, muted: true)
                }
                listHeader("Custom")
                ForEach(Array(model.presets.customPresets.enumerated()), id: \.element.id) { index, preset in
                    presetRow(preset, muted: false)
                        .draggable(preset.id.uuidString)
                        .dropDestination(for: String.self) { items, _ in
                            guard let item = items.first, let id = UUID(uuidString: item),
                                  let source = model.presets.customPresets.firstIndex(where: { $0.id == id }), source != index else { return false }
                            model.presets.move(from: [source], to: source < index ? index + 1 : index)
                            return true
                        }
                        .contextMenu {
                            Button("Move Up") { moveCustom(preset.id, by: -1) }.disabled(index == 0)
                            Button("Move Down") { moveCustom(preset.id, by: 1) }.disabled(index == model.presets.customPresets.count - 1)
                            Divider()
                            Button("Delete", role: .destructive) { deleteCustom(preset.id) }
                        }
                }
            }
            .padding(.vertical, 6)
        }
        .frame(width: 220)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: Ink.cardRadius, style: .continuous).fill(Palette.paper))
        .clipShape(RoundedRectangle(cornerRadius: Ink.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Ink.cardRadius, style: .continuous).strokeBorder(listFocused ? Palette.guide : .clear, lineWidth: 2))
        .focusable()
        .focusEffectDisabled()
        .focused($listFocused)
        .onKeyPress(keys: [.upArrow, .downArrow, .delete, .deleteForward]) { press in
            handle(press)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Presets")
        .accessibilityIdentifier("preset-list")
    }

    private func listHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.fw(.small, .semibold))
            .foregroundStyle(Palette.ink3)
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func presetRow(_ preset: PreviewPreset, muted: Bool) -> some View {
        let isSelected = selection == preset.id
        return Text(preset.name)
            .font(.fw(.body, isSelected ? .medium : .regular))
            .lineLimit(1)
            .foregroundStyle(isSelected ? Palette.onInk : (muted ? Palette.ink2 : Palette.ink))
            .fwRow(isSelected: isSelected, height: 32, rule: false)
            .onTapGesture {
                selection = preset.id
                listFocused = true
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { selection = preset.id }
    }

    private var orderedIDs: [UUID] {
        PreviewPreset.builtIns.map(\.id) + model.presets.customPresets.map(\.id)
    }

    private func handle(_ press: KeyPress) -> KeyPress.Result {
        switch press.key {
        case .upArrow, .downArrow:
            let step = press.key == .upArrow ? -1 : 1
            if press.modifiers.contains(.command) && press.modifiers.contains(.option) {
                guard let id = selection, model.presets.customPresets.contains(where: { $0.id == id }) else { return .ignored }
                moveCustom(id, by: step)
                return .handled
            }
            let ids = orderedIDs
            guard !ids.isEmpty else { return .ignored }
            if let id = selection, let index = ids.firstIndex(of: id) {
                selection = ids[min(ids.count - 1, max(0, index + step))]
            } else {
                selection = step > 0 ? ids.first : ids.last
            }
            return .handled
        case .delete, .deleteForward:
            guard let id = selection, model.presets.customPresets.contains(where: { $0.id == id }) else { return .ignored }
            deleteCustom(id)
            return .handled
        default:
            return .ignored
        }
    }

    private func moveCustom(_ id: UUID, by step: Int) {
        guard let index = model.presets.customPresets.firstIndex(where: { $0.id == id }) else { return }
        let target = index + step
        guard target >= 0, target < model.presets.customPresets.count else { return }
        model.presets.move(from: [index], to: step > 0 ? target + 1 : target)
    }

    private func deleteCustom(_ id: UUID) {
        model.presets.delete(id)
        if selection == id { selection = nil }
    }

    // MARK: Detail

    private var detail: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let id = selection, let index = model.presets.customPresets.firstIndex(where: { $0.id == id }) {
                let preset = model.presets.customPresets[index]
                IndexLabel("Name")
                TextField("Name", text: Binding(get: { preset.name }, set: { var p = preset; p.name = $0; model.presets.update(p) }))
                    .textFieldStyle(.plain)
                    .focused($nameFocused)
                    .fwField(isFocused: nameFocused)
                IndexLabel("Text")
                let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                TextEditor(text: Binding(get: { preset.text }, set: { var p = preset; p.text = $0; model.presets.update(p) }))
                    .font(.fw(.body))
                    .scrollContentBackground(.hidden)
                    .focused($textFocused)
                    .padding(10)
                    .frame(minHeight: 150)
                    .background(shape.fill(Palette.surface))
                    .overlay(shape.strokeBorder(textFocused ? Palette.ink : Palette.ink.opacity(0.16), lineWidth: textFocused ? 2 : 1))
                    .accessibilityLabel("Text")
                Button("Delete Preset", role: .destructive) { deleteCustom(id) }
                    .buttonStyle(FWDestructiveButtonStyle())
            } else if let id = selection, let preset = PreviewPreset.builtIns.first(where: { $0.id == id }) {
                Text(preset.name).font(.fw(.title3, .semibold))
                Text(preset.text.isEmpty ? String(localized: "Shows each family's own name.") : preset.text)
                    .foregroundStyle(Palette.ink2)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .indexBox(radius: Ink.radius, fill: Palette.field)
                Text("Built-in presets can't be edited. Duplicate one to customize it.").font(.fw(.caption)).foregroundStyle(Palette.ink3)
                Button("Duplicate") {
                    let copy = model.presets.add(name: String(localized: "\(preset.name) Copy"), text: preset.text)
                    selection = copy.id
                }
                .buttonStyle(IndexButtonStyle(kind: .secondary))
            } else {
                Text("Select a preset to edit it.").foregroundStyle(Palette.ink2)
            }
            Spacer()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .indexBox(radius: Ink.cardRadius, fill: Palette.paper)
    }
}

/// A sheet's title in mixed weights: a light lead-in and a semibold word ("Preview presets").
struct SheetTitle: View {
    var light: String
    var bold: String
    var grey: String? = nil

    var body: some View {
        (Text(verbatim: light + " ").font(.fw(.title, .light))
            + Text(verbatim: bold).font(.fw(.title, .semibold))
            + Text(verbatim: grey.map { " " + $0 } ?? "").font(.fw(.title, .light)).foregroundStyle(Palette.ink2))
            .kerning(-0.3)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The last family the details window looked up. Not observed.
final class FamilyFacesCache {
    private var key: String?
    private var value: [FontFace] = []

    func faces(familyKey: String, location: FontLocation, version: Int, build: () -> [FontFace]) -> [FontFace] {
        let newKey = "\(familyKey)|\(location)|\(version)"
        if key == newKey { return value }
        value = build()
        key = newKey
        return value
    }
}

/// Quick-inspect window (Space / double-click) showing the full inspector for one face.
struct FontDetailWindow: View {
    var faceID: UUID?
    @Environment(AppModel.self) private var model
    @State private var currentID: UUID?
    @State private var familyCache = FamilyFacesCache()

    var body: some View {
        let face = (currentID ?? faceID).flatMap { model.catalog.face($0) }
        // Finding the family means walking every face; do it once per family and catalog change.
        let familyFaces = face.map { f in
            familyCache.faces(familyKey: f.familyKey, location: f.location, version: model.catalog.snapshot.version) {
                model.catalog.faces.values.filter { $0.familyKey == f.familyKey && $0.location == f.location }.sorted(by: QueryEngine.faceOrder)
            }
        } ?? []
        FontDetailView(face: face, familyFaces: familyFaces) { currentID = $0 }
            .frame(minWidth: 520, idealWidth: 980, minHeight: 520, idealHeight: 740)
            .navigationTitle(face?.fullName ?? String(localized: "Font Details"))
            .toolbar(removing: .title)
            .onExitCommand { NSApp.keyWindow?.close() }
            .onKeyPress(.space) {
                // Space closes the window (like Quick Look), but never while typing in a field.
                if NSApp.keyWindow?.firstResponder is NSText { return .ignored }
                NSApp.keyWindow?.close()
                return .handled
            }
    }
}

/// Opens Settings from non-view code by invoking the app menu's standard ⌘, item (views use
/// SwiftUI's `openSettings` environment action instead).
@MainActor
enum SettingsOpener {
    static func open() {
        guard let appMenu = NSApp.mainMenu?.items.first?.submenu,
              let item = appMenu.items.first(where: { $0.keyEquivalent == "," && $0.keyEquivalentModifierMask == .command }),
              let action = item.action else { return }
        NSApp.activate()
        NSApp.sendAction(action, to: item.target, from: item)
    }
}
