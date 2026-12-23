import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Browses icon collections: user-downloaded open-source sets and symbol fonts in the catalog.
/// It matches the font pages (owner, 25 Nov 2026): the collections are a stack of rounded bands in
/// their own colours (the selected one lifted), the collection's name sits on its band above a
/// grid of rounded glyph tiles, and the selected glyph's inspector floats on glass with native
/// glass buttons. Glyphs can be dragged into design apps as SVG/PDF.
struct IconFontsBrowser: View {
    var state: WorkspaceState
    @Environment(AppModel.self) private var model
    @State private var selectedCollectionID: String?
    @State private var selectedGlyph: IconGlyph?
    @AppStorage("icons.size") private var iconSize: Double = 32

    private var collections: [IconCollection] { model.icons.collections }
    private var collection: IconCollection? {
        collections.first { $0.id == selectedCollectionID } ?? collections.first
    }
    private var available: [DownloadableIconCollection] {
        DownloadableIconCollection.all.filter { available in !model.icons.downloadedCollections.contains { $0.id == available.id } }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            IconCollectionsCard(collections: collections, available: available, selectedID: collection?.id) { id in
                selectedCollectionID = id
            }
            .frame(width: 300)
            if let collection {
                glyphArea(collection)
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                IconInspector(collection: collection, glyph: selectedGlyph)
                    .frame(width: 300)
            } else {
                IndexEmptyState("No Icon Fonts", systemImage: "square.grid.3x3", message: "Download an open-source collection on the left, or import an icon font.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: Glyph area

    @ViewBuilder
    private func glyphArea(_ collection: IconCollection) -> some View {
        let glyphs = model.icons.glyphs[collection.id]
        let query = SearchQuery.normalize(state.searchText.trimmingCharacters(in: .whitespaces))
        let filtered = (glyphs ?? []).filter { query.isEmpty || $0.searchText.contains(query) }
        let matchCount = glyphs == nil ? nil : filtered.count
        VStack(spacing: 0) {
            // The collection's band: its name set large, the count and the size.
            // The size control sits beside the name, or below it when the column is narrow.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: 16) {
                    collectionTitle(collection, glyphs: glyphs, filtered: filtered, query: query)
                        .fixedSize()
                    Spacer(minLength: 8)
                    sizeControl
                }
                VStack(alignment: .leading, spacing: 12) {
                    collectionTitle(collection, glyphs: glyphs, filtered: filtered, query: query)
                    sizeControl
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            // The collection's band, in the same colour as its row on the left.
            .background(StackedBandBackground(fill: Palette.bandColour(for: collection.name, alternate: false)))
            .clipShape(GlassChromeMetrics.bandShape)
            .padding(.horizontal, 12)
            .padding(.top, 4)

            if glyphs == nil {
                ProgressView("Indexing glyphs…")
                    .font(.fw(.body))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filtered.isEmpty {
                IndexEmptyState("No Icons Found", systemImage: "magnifyingglass", message: "Try another name or a code point such as U+E001.")
            } else {
                ScrollView {
                    // Rounded tiles, a little apart.
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: max(88, iconSize + 56)), spacing: 8)], spacing: 8) {
                        ForEach(filtered) { glyph in
                            IconGlyphCell(collection: collection, glyph: glyph, size: iconSize, isSelected: selectedGlyph == glyph)
                                .onTapGesture { selectedGlyph = glyph }
                                .accessibilityAction { selectedGlyph = glyph }
                        }
                    }
                    .padding(12)
                }
                .scrollIndicators(.automatic)
            }
        }
        .task(id: collection.id) {
            selectedGlyph = nil
            await model.icons.loadGlyphs(collection)
            if selectedGlyph == nil { selectedGlyph = model.icons.glyphs[collection.id]?.first }
        }
        .onChange(of: matchCount, initial: true) { _, count in state.iconMatchCount = count }
    }

    private func collectionTitle(_ collection: IconCollection, glyphs: [IconGlyph]?, filtered: [IconGlyph], query: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text.tight(collection.name, kerning: -2.4)
                .font(.fw(size: 56, .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let glyphs {
                    Text((query.isEmpty ? glyphs.count : filtered.count).formatted())
                        .font(.fw(.title3, .semibold))
                        .monospacedDigit()
                    Text(query.isEmpty ? "glyphs" : "matching “\(state.searchText)”")
                        .font(.fw(.body))
                        .foregroundStyle(Palette.ink2)
                }
                if case .downloaded = collection.origin {
                    Text(verbatim: "·").foregroundStyle(Palette.ink3)
                    Text(collection.license).font(.fw(.body)).foregroundStyle(Palette.ink2)
                }
            }
            .lineLimit(1)
        }
    }

    /// The icon size: a native slider and its value on a glass capsule, like the strip's controls.
    private var sizeControl: some View {
        HStack(spacing: 10) {
            IndexSlider(value: $iconSize, range: 16...72, step: 4, width: 110)
                .accessibilityLabel("Icon size")
            Text(verbatim: "\(Int(iconSize)) pt")
                .font(.fw(.body, .semibold))
                .monospacedDigit()
                .frame(width: 44, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .frame(height: GlassChromeMetrics.control)
        .chromeGlass(in: Capsule())
        .fwHelp("Icon size")
    }
}

// MARK: - Collections card

/// The collections card: each installed collection as a row with a strip of its own icons, its
/// name and its glyph count, the selected one in its pastel; then collections to download.
private struct IconCollectionsCard: View {
    var collections: [IconCollection]
    var available: [DownloadableIconCollection]
    var selectedID: String?
    var onSelect: (String) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            // The collections stack like the font bands: each overlaps the one above by 32 pt.
            VStack(alignment: .leading, spacing: GlassChromeMetrics.bandSpacing) {
                ForEach(collections) { collection in
                    IconCollectionRow(collection: collection, isSelected: collection.id == selectedID) { onSelect(collection.id) }
                        .contextMenu {
                            if case .downloaded(let id) = collection.origin {
                                Button("Remove Collection", role: .destructive) { Task { await model.icons.remove(id) } }
                            }
                        }
                }
            }
            if !available.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Get More").font(.fw(.small, .semibold)).foregroundStyle(Palette.ink2)
                        .padding(.horizontal, 8)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(available) { item in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name).font(.fw(.body, .semibold)).lineLimit(1)
                                Text("\(item.license) · \(item.approximateSize)").font(.fw(.small)).foregroundStyle(Palette.ink2).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if model.icons.downloading.contains(item.id) {
                                FWSpinner()
                            } else {
                                Button("Get") { Task { await model.icons.download(item) } }
                                    .buttonStyle(IndexButtonStyle(kind: .primary, height: 28))
                                    .fwHelp("Download \(item.name) from its official, version-pinned source")
                                    .accessibilityLabel("Download \(item.name)")
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .glassEffect(.regular, in: GlassChromeMetrics.bandShape)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 16)
                .padding(.bottom, 12)
            }
        }
        .scrollIndicators(.never)
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Icon collections")
    }
}

private struct IconCollectionRow: View {
    var collection: IconCollection
    var isSelected: Bool
    var onSelect: () -> Void

    /// Five glyphs that show what the collection looks like: real icons (private-use code points
    /// or named glyphs) rather than the digits and letters many icon fonts start with.
    static func sample(_ glyphs: [IconGlyph]) -> [IconGlyph] {
        let icons = glyphs.filter { glyph in
            if let scalar = glyph.scalar, scalar >= 0xE000 { return true }
            return glyph.name.count > 3 && glyph.name.first?.isLetter == true
        }
        let pool = icons.count >= 5 ? icons : glyphs
        guard pool.count > 5 else { return pool }
        // Spread the picks across the set, not just its first few.
        let step = pool.count / 5
        return (0..<5).map { pool[$0 * step] }
    }
    @Environment(AppModel.self) private var model
    @State private var isHovered = false

    var body: some View {
        let glyphs = model.icons.glyphs[collection.id]
        Button(action: onSelect) {
          VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(collection.name)
                        .font(.fw(.title3, .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    if let glyphs {
                        Text(glyphs.count.formatted())
                            .font(.fw(.small, .semibold))
                            .monospacedDigit()
                    }
                }
            }
                // A strip of the collection's icons, so you see what's inside.
                HStack(spacing: 8) {
                    if let glyphs {
                        ForEach(Self.sample(glyphs)) { glyph in
                            GlyphShapeView(face: nil, fileURL: collection.fileURL, faceIndex: collection.faceIndex, glyph: glyph.glyph, size: 18, color: Palette.ink)
                                .frame(width: 22, height: 22)
                        }
                    } else {
                        Color.clear.frame(height: 22)
                    }
                }
                .accessibilityHidden(true)
          }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            // The row below covers the bottom 32 pt.
            .padding(.bottom, 14 + GlassChromeMetrics.bandOverlap)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(Palette.ink)
            .clipShape(GlassChromeMetrics.bandShape)
            .background(StackedBandBackground(fill: Palette.bandColour(for: collection.name, alternate: false), isLifted: isSelected))
            .overlay {
                if isHovered && !isSelected { GlassChromeMetrics.bandShape.fill(Palette.ink.opacity(0.05)).allowsHitTesting(false) }
            }
            // The selected collection: an ink rule on its leading edge, as a selected font band has.
            .overlay(alignment: .topLeading) {
                if isSelected {
                    Capsule().fill(Palette.ink).frame(width: 5, height: 48).padding(.top, 14).padding(.leading, 6).allowsHitTesting(false)
                }
            }
            .animation(Motion.hover, value: isHovered)
            .contentShape(GlassChromeMetrics.bandShape)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .task(id: collection.id) { await model.icons.loadGlyphs(collection) }
        .accessibilityLabel(collection.name)
        .accessibilityValue(glyphs.map { Text("\($0.count) glyphs") } ?? Text(""))
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}

// MARK: - Glyph tile

struct IconGlyphCell: View {
    var collection: IconCollection
    var glyph: IconGlyph
    var size: Double
    var isSelected: Bool
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(spacing: 6) {
            GlyphShapeView(face: nil, fileURL: collection.fileURL, faceIndex: collection.faceIndex, glyph: glyph.glyph, size: size)
                .frame(width: size + 16, height: size + 12)
            Text(glyph.name)
                .font(.fw(.caption))
                .foregroundStyle(Palette.ink2)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(shape.fill(isSelected ? Color.accentColor.opacity(0.14) : Palette.surface))
        // Selection uses the system accent, as everywhere else in the window.
        .overlay(shape.strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 2))
        .overlay { if isHovered && !isSelected { shape.fill(Palette.ink.opacity(0.05)).allowsHitTesting(false) } }
        .animation(Motion.hover, value: isHovered)
        .contentShape(shape)
        .onHover { isHovered = $0 }
        .onDrag { IconPasteboard.itemProvider(collection: collection, glyph: glyph) }
        .fwHelp("\(glyph.name) \(glyph.codePointLabel ?? "")")
        .accessibilityElement()
        .accessibilityLabel(glyph.name)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}

// MARK: - Inspector

/// The selected glyph, large on its collection's pastel, with its name, code point and actions.
private struct IconInspector: View {
    var collection: IconCollection
    var glyph: IconGlyph?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let glyph {
                GlyphShapeView(face: nil, fileURL: collection.fileURL, faceIndex: collection.faceIndex, glyph: glyph.glyph, size: 96)
                    .frame(maxWidth: .infinity)
                    .frame(height: 170)
                    .background(Palette.bandColour(for: collection.name, alternate: false), in: GlassChromeMetrics.bandShape)
                    .onDrag { IconPasteboard.itemProvider(collection: collection, glyph: glyph) }
                    .fwHelp("Drag into Figma, Sketch or Keynote as a vector")
                VStack(alignment: .leading, spacing: 3) {
                    Text(glyph.name)
                        .font(.fw(.title, .semibold))
                        .kerning(-0.4)
                        .lineLimit(2)
                        .textSelection(.enabled)
                    HStack(spacing: 6) {
                        if let code = glyph.codePointLabel {
                            Text(verbatim: code).font(.fwCode(.small))
                        }
                        Text("Glyph \(glyph.glyph)").font(.fw(.small)).foregroundStyle(Palette.ink2)
                    }
                    .textSelection(.enabled)
                }
                // The app's own buttons (as on the Overview): the one prominent action in the accent colour.
                VStack(spacing: 8) {
                    Button { IconPasteboard.copySVG(collection: collection, glyph: glyph) } label: {
                        Text("Copy SVG").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(IndexButtonStyle(kind: .primary, height: 36))
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    Button { IconPasteboard.exportSVG(collection: collection, glyph: glyph) } label: {
                        Text("Export SVG…").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(IndexButtonStyle(height: 32))
                    if let character = glyph.character {
                        Button { IconPasteboard.copyString(character) } label: { Text("Copy Character").frame(maxWidth: .infinity) }
                            .buttonStyle(IndexButtonStyle(height: 32))
                    }
                    if let code = glyph.codePointLabel {
                        Button { IconPasteboard.copyString(code) } label: { Text("Copy \(code)").frame(maxWidth: .infinity) }
                            .buttonStyle(IndexButtonStyle(height: 32))
                    }
                }
                Spacer(minLength: 0)
                HStack(alignment: .top, spacing: 8) {
                    IndexGlyph("square.and.arrow.up", size: 14)
                        .foregroundStyle(Palette.ink2)
                    Text("Drag any icon into Figma, Sketch or Keynote to drop it in as a vector.")
                        .font(.fw(.small))
                        .foregroundStyle(Palette.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(collection.attribution)
                    .font(.fw(.caption))
                    .foregroundStyle(Palette.ink3)
                    .lineLimit(2)
            } else {
                Spacer()
                Text("Pick an icon to see it large and copy it.")
                    .font(.fw(.body))
                    .foregroundStyle(Palette.ink2)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                Spacer()
            }
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
        // A floating glass panel, like the Filters panel and Go to.
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: GlassChromeMetrics.bandRadius + 4, style: .continuous))
        .padding(.top, 4)
        .padding(.trailing, 12)
        .padding(.bottom, 12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Selected icon")
    }
}

/// Pasteboard and drag representations for icon glyphs. SVG is offered as `public.svg-image`,
/// PDF as vector fallback, and the character as plain text.
@MainActor
enum IconPasteboard {
    static func svg(collection: IconCollection, glyph: IconGlyph) -> String? {
        guard let font = FontRenderCache.shared.font(fileURL: collection.fileURL, faceIndex: collection.faceIndex, size: 96) else { return nil }
        return GlyphRenderer.svgDocument(font: font, glyph: glyph.glyph, title: glyph.name)
    }

    static func pdf(collection: IconCollection, glyph: IconGlyph) -> Data? {
        guard let font = FontRenderCache.shared.font(fileURL: collection.fileURL, faceIndex: collection.faceIndex, size: 96) else { return nil }
        return GlyphRenderer.pdfData(font: font, glyph: glyph.glyph)
    }

    static func itemProvider(collection: IconCollection, glyph: IconGlyph) -> NSItemProvider {
        let provider = NSItemProvider()
        if let svg = svg(collection: collection, glyph: glyph) {
            let data = Data(svg.utf8)
            provider.registerDataRepresentation(forTypeIdentifier: UTType.svg.identifier, visibility: .all) { completion in
                completion(data, nil)
                return nil
            }
            // A file promise lets Finder and apps that accept files receive a real .svg file.
            provider.suggestedName = glyph.name + ".svg"
        }
        if let pdf = pdf(collection: collection, glyph: glyph) {
            provider.registerDataRepresentation(forTypeIdentifier: UTType.pdf.identifier, visibility: .all) { completion in
                completion(pdf, nil)
                return nil
            }
        }
        if let character = glyph.character {
            provider.registerObject(character as NSString, visibility: .all)
        }
        return provider
    }

    static func copySVG(collection: IconCollection, glyph: IconGlyph) {
        guard let svg = svg(collection: collection, glyph: glyph) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(Data(svg.utf8), forType: NSPasteboard.PasteboardType(UTType.svg.identifier))
        if let pdf = pdf(collection: collection, glyph: glyph) { pasteboard.setData(pdf, forType: .pdf) }
        pasteboard.setString(svg, forType: .string)
    }

    static func copyString(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    static func exportSVG(collection: IconCollection, glyph: IconGlyph) {
        guard let svg = svg(collection: collection, glyph: glyph) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.svg]
        panel.nameFieldStringValue = glyph.name + ".svg"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? svg.write(to: url, atomically: true, encoding: .utf8)
    }
}
