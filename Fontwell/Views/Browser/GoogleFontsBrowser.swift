import SwiftUI

/// Browses the official Google Fonts catalog. Previews use small subset files fetched on demand
/// (disclosed in Settings › Sources); full families download only on an explicit action.
struct GoogleFontsBrowser: View {
    var previewText: String
    var previewSize: Double
    var state: WorkspaceState

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Room at the top for the window's strip; the first band's colour runs up under it.
    var topInset: CGFloat = 0
    @State private var detail: GoogleFamily?
    @State private var width: CGFloat = 800
    @State private var listCache = GoogleListCache()

    enum SortOrder: String, CaseIterable, Identifiable {
        case popularity, name, newest, updated
        var id: String { rawValue }
        var title: String {
            switch self {
            case .popularity: String(localized: "Popularity")
            case .name: String(localized: "Name")
            case .newest: String(localized: "Newest")
            case .updated: String(localized: "Recently Updated")
            }
        }
    }

    /// Filtered and sorted once per change of catalog, search, category, sort or downloads, not
    /// on every redraw; search text is matched against names normalised once per catalog.
    private var families: [GoogleFamily] {
        let all = model.google.families
        let query = SearchQuery.normalize(state.searchText.trimmingCharacters(in: .whitespaces))
        let downloaded = model.google.downloaded
        let category = state.googleCategory, sortOrder = state.googleSort, showDownloadedOnly = state.googleDownloadedOnly
        let key = GoogleListCache.Key(catalogCount: all.count, fetchedAt: model.google.fetchedAt, query: query, category: category,
                                      sort: sortOrder.rawValue, downloadedOnly: showDownloadedOnly, downloaded: downloaded.hashValue)
        return listCache.list(for: key) {
            let normalized = listCache.normalizedNames(all, fetchedAt: model.google.fetchedAt)
            var list = all.filter { family in
                if category != "All", family.category != category { return false }
                if showDownloadedOnly, !model.google.isDownloaded(family.family) { return false }
                guard !query.isEmpty else { return true }
                return normalized[family.family]?.contains(query) == true || family.subsets.contains { $0.contains(query) }
            }
            switch sortOrder {
            case .popularity: list.sort { $0.popularity < $1.popularity }
            case .name: list.sort { $0.family.localizedStandardCompare($1.family) == .orderedAscending }
            case .newest: list.sort { ($0.dateAdded ?? "") > ($1.dateAdded ?? "") }
            case .updated: list.sort { ($0.lastModified ?? "") > ($1.lastModified ?? "") }
            }
            return list
        }
    }

    @State private var openFamily: String?

    var body: some View {
        VStack(spacing: 0) {
            // The page's choices (categories, sort, Downloaded, Sync) are in the window's strip,
            // like every other page (owner, 25 Nov 2026): `GoogleStripChips`, `GoogleStripControls`.
            if let error = model.google.lastError {
                Label(error, glyph: "wifi.exclamationmark")
                    .font(.fw(.body))
                    .foregroundStyle(Palette.warning)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.pagePadding)
                    .padding(.top, topInset + 8)
                    .padding(.bottom, 8)
            }
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: families.count, initial: true) { _, count in state.googleMatchCount = count }
        .fwSheet(item: $detail) { family in
            GoogleFamilyDetail(family: family)
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.google.families.isEmpty {
            if model.google.isRefreshing {
                ProgressView("Downloading the Google Fonts catalog…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, topInset)
            } else {
                IndexEmptyState("Browse Google Fonts", systemImage: "globe", message: "Download the free Google Fonts catalog (about 3 MB) to browse, preview and download families. Nothing is downloaded until you choose Sync Catalog.") {
                    Button("Sync Catalog") { model.google.refresh() }
                        .buttonStyle(IndexButtonStyle(kind: .primary, height: Ink.barControlHeight))
                }
            }
        } else {
            let list = families
            if list.isEmpty {
                IndexEmptyState("No Matching Families", systemImage: "magnifyingglass", message: "Try another search or category.")
            } else {
                // Bands, like the library: one per family in its own colour (from its name, so
                // a family downloaded from here has the same colour in the library).
                let metrics = BandMetrics(size: previewSize)
                let sample = previewText.isEmpty ? PreviewPreset.sentence.text : previewText
                let tones = Palette.bandTones(names: list.map(\.family))
                ScrollView {
                    LazyVStack(spacing: GlassChromeMetrics.bandSpacing) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { position, family in
                            let category = GoogleBand.category(family)
                            GoogleBand(family: family, position: position + 1, sample: sample, metrics: metrics,
                                       extraTop: position == 0 && model.google.lastError == nil ? topInset : 0,
                                       fill: Palette.band(tones[position]), category: category,
                                       isOpen: openFamily == family.family, showsFacts: width >= 760, showsGlyph: width >= 1080,
                                       onClick: { openFamily = openFamily == family.family ? nil : family.family },
                                       showDetail: { detail = family })
                        }
                    }
                    .padding(.bottom, GlassChromeMetrics.bandGap + GlassChromeMetrics.bandOverlap)
                    .animation(Motion.gated(Motion.band, reduceMotion: reduceMotion, fallback: nil), value: openFamily)
                }
                // Bands scroll up under the strip; the first band's colour reaches its top.
                .safeAreaPadding(.top, model.google.lastError == nil ? topInset : 0)
                .frame(minWidth: 0, maxWidth: .infinity)
            }
        }
    }

    private var gridWidth: CGFloat { max(160, width - Theme.pagePadding * 2) }

    private var columnCount: Int {
        let minimum = min(Theme.cardMinimumWidth(previewSize: previewSize), gridWidth)
        return max(1, Int((gridWidth + Theme.gridSpacing) / (minimum + Theme.gridSpacing)))
    }

}

/// Remembers the filtered list and the normalised search text (name and designers) per family.
/// Not observed, so filling it never triggers a redraw.
final class GoogleListCache {
    struct Key: Equatable {
        var catalogCount: Int
        var fetchedAt: Date?
        var query: String
        var category: String
        var sort: String
        var downloadedOnly: Bool
        var downloaded: Int
    }

    private var key: Key?
    private var value: [GoogleFamily] = []
    private var namesStamp: (Int, Date?)?
    private var names: [String: String] = [:]

    func list(for key: Key, build: () -> [GoogleFamily]) -> [GoogleFamily] {
        if self.key == key { return value }
        value = build()
        self.key = key
        return value
    }

    func normalizedNames(_ families: [GoogleFamily], fetchedAt: Date?) -> [String: String] {
        if let stamp = namesStamp, stamp.0 == families.count, stamp.1 == fetchedAt { return names }
        names = Dictionary(families.map { ($0.family, SearchQuery.normalize(([$0.family] + $0.designers).joined(separator: " "))) }, uniquingKeysWith: { first, _ in first })
        namesStamp = (families.count, fetchedAt)
        return names
    }
}

/// A Google Fonts family as a band: the name and sample in the family's preview file, its
/// own band colour, and Download on the open band.
struct GoogleBand: View {
    var family: GoogleFamily
    var position: Int
    var sample: String
    var metrics: BandMetrics
    /// How far the band's colour reaches up above it (the first band, under the window's strip).
    var extraTop: CGFloat = 0
    var fill: Color
    var category: FontCategory?
    var isOpen: Bool
    var showsFacts: Bool
    var showsGlyph: Bool
    var onClick: () -> Void
    var showDetail: () -> Void

    @Environment(AppModel.self) private var model
    @State private var previewURL: URL?
    @State private var isHovered = false

    static func category(_ family: GoogleFamily) -> FontCategory? {
        switch family.category {
        case "Serif": .serif
        case "Sans Serif": .sansSerif
        case "Display": .display
        case "Handwriting": .script
        case "Monospace": .monospace
        default: nil
        }
    }

    var body: some View {
        let isDownloaded = model.google.isDownloaded(family.family)
        let isDownloading = model.google.downloading.contains(family.family)
        HStack(alignment: .top, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 12) {
                    Text(position.formatted())
                        .font(.fw(.small, .semibold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(Palette.ink.opacity(0.1)))
                        .accessibilityHidden(true)
                    if isOpen {
                        Button(action: showDetail) {
                            IndexGlyph("arrow.up.right", size: 15)
                                .foregroundStyle(Palette.onInk)
                                .frame(width: 40, height: 40)
                                .background(Circle().fill(Palette.ink))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .fwHelp("Details")
                        .accessibilityLabel("Details")
                    }
                }
                .padding(.top, 10)
                BandSpecimen(title: family.family, sample: sample, native: family.nativeSample, lineHeight: metrics.lineHeight) { text, _ in
                    FileFontText(url: previewURL, text: text, size: metrics.size)
                }
                .bandParallax()
                .padding(.top, metrics.topPadding)
            }
            .padding(.leading, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
            if showsFacts {
                Rectangle().fill(Palette.ink.opacity(0.22)).frame(width: 1).padding(.top, 10).accessibilityHidden(true)
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(category?.displayName ?? family.category) · \(family.styles.count == 1 ? String(localized: "1 style") : String(localized: "\(family.styles.count) styles"))")
                            .font(.fw(.small, .semibold)).lineLimit(1)
                        HStack(spacing: 6) {
                            Circle().fill(isDownloaded ? Palette.ink : .clear)
                                .overlay(Circle().strokeBorder(Palette.ink, lineWidth: 1.5))
                                .frame(width: 8, height: 8)
                            Text(isDownloading ? "Downloading…" : isDownloaded ? "Downloaded" : "Not downloaded")
                        }
                        .font(.fw(.small, .semibold))
                        if let designer = family.designers.first {
                            Text(designer).font(.fw(.small)).lineLimit(1).padding(.top, 6)
                        }
                        Spacer(minLength: 8)
                        if isOpen {
                            HStack(spacing: 6) {
                                if !isDownloaded {
                                    Button("Download") { Task { await model.google.download(family) } }
                                        .buttonStyle(IndexButtonStyle(kind: .primary, height: 30))
                                        .disabled(isDownloading)
                                    Button("Download & Activate") { Task { await model.google.download(family, activate: true) } }
                                        .buttonStyle(BandOutlineButtonStyle())
                                        .disabled(isDownloading)
                                } else {
                                    Button("Details") { showDetail() }
                                        .buttonStyle(BandOutlineButtonStyle())
                                }
                            }
                            .fixedSize()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if showsGlyph, let url = previewURL, let letter = family.nativeSample?.letter ?? family.family.first(where: \.isLetter),
                       let font = FontRenderCache.shared.font(fileURL: url, faceIndex: 0, size: 104),
                       let path = GlyphPathCache.shared.path(font: font, key: url.path, character: letter, size: 104) {
                        Group {
                            if category == .script { Path(path).fill(Palette.ink) } else { Path(path).stroke(Palette.ink, style: StrokeStyle(lineWidth: 1.6, lineJoin: .round)) }
                        }
                        .frame(width: 104, height: 104)
                        .accessibilityHidden(true)
                    }
                }
                .padding(.leading, 16).padding(.trailing, 20).padding(.top, 12).padding(.bottom, 16 + GlassChromeMetrics.bandOverlap)
                .frame(width: showsGlyph ? 420 : 300, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: isOpen ? metrics.openHeight : metrics.closedHeight, alignment: .top)
        .clipShape(GlassChromeMetrics.bandShape)
        .foregroundStyle(Palette.ink)
        .environment(\.cardFill, fill)
        // Rounded bands (owner, 21 Nov 2026).
        .background(StackedBandBackground(fill: fill, extraTop: extraTop, isLifted: isOpen))
        .overlay { if isHovered && !isOpen { GlassChromeMetrics.bandShape.fill(Palette.ink.opacity(0.05)).allowsHitTesting(false) } }
        .animation(Motion.hover, value: isHovered)
        .contentShape(GlassChromeMetrics.bandShape)
        .onHover { isHovered = $0 }
        .onTapGesture { onClick() }
        .simultaneousGesture(TapGesture(count: 2).onEnded { showDetail() })
        .task(id: family.family) { previewURL = await model.google.previewURL(for: family) }
        .contextMenu {
            if !isDownloaded {
                Button("Download") { Task { await model.google.download(family) } }
                Button("Download & Activate") { Task { await model.google.download(family, activate: true) } }
                Divider()
            }
            Button("Details…") { showDetail() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(family.family), \(family.category), \(isDownloaded ? "downloaded" : "not downloaded")")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onClick() }
        .accessibilityAction(named: "Download") { Task { await model.google.download(family) } }
        .accessibilityAction(named: "Show Details") { showDetail() }
    }
}

/// A Google Fonts family, drawn like the font cards in All Fonts: a pastel card with the name at
/// the top (double-click for details), a large preview, and the category with Download (or the
/// downloaded state) at the bottom.
struct GoogleFamilyCard: View {
    var family: GoogleFamily
    var previewText: String
    var previewSize: Double
    var fill: Color
    var showDetail: () -> Void

    @Environment(AppModel.self) private var model
    @State private var previewURL: URL?

    /// Google's category names mapped to Fontwell's, so the tag is set in the category's style.
    private var category: FontCategory? {
        switch family.category {
        case "Serif": .serif
        case "Sans Serif": .sansSerif
        case "Display": .display
        case "Handwriting": .script
        case "Monospace": .monospace
        default: nil
        }
    }

    var body: some View {
        let isDownloaded = model.google.isDownloaded(family.family)
        let isDownloading = model.google.downloading.contains(family.family)
        VStack(alignment: .leading, spacing: 0) {
            header
            SpecimenLine(height: Theme.previewLineHeight(previewSize)) {
                FileFontText(url: previewURL, text: previewText.isEmpty ? family.family : family.nativeSample?.text(for: previewText) ?? previewText, size: previewSize)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .task(id: family.family) {
                previewURL = await model.google.previewURL(for: family)
            }
            Spacer(minLength: 0)
            footer(isDownloaded: isDownloaded, isDownloading: isDownloading)
        }
        .modifier(HoverTileSurface(isSelected: false, fill: fill))
        // Double-click (like a font card) or the context menu shows the details.
        .onTapGesture(count: 2) { showDetail() }
        .accessibilityAction(named: "Show Details") { showDetail() }
        .contextMenu {
            if !isDownloaded {
                Button("Download") { Task { await model.google.download(family) } }
                Button("Download & Activate") { Task { await model.google.download(family, activate: true) } }
                Divider()
            }
            Button("Details…") { showDetail() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(family.family), \(family.category), \(isDownloaded ? "downloaded" : "not downloaded")")
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(family.family)
                    .font(.fw(.title3, .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(meta)
                    .font(.fw(.small))
                    .foregroundStyle(Palette.ink2)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
        }
        .padding(.leading, 18)
        .padding(.trailing, 14)
        .padding(.top, 16)
    }

    private var meta: String {
        let styles = family.styles.count == 1 ? String(localized: "1 style") : String(localized: "\(family.styles.count) styles")
        return [styles, family.designers.first].compactMap { $0 }.joined(separator: " · ")
    }

    private func tags(showsVariable: Bool) -> some View {
        HStack(spacing: 6) {
            if let category {
                TileChip(text: category.displayName, font: .category(category, size: 11.5)).fwHelp("Category")
            }
            if showsVariable && family.isVariable { TileChip(text: String(localized: "Variable")).fwHelp("Variable font") }
        }
        .fixedSize()
    }

    private func footer(isDownloaded: Bool, isDownloading: Bool) -> some View {
        HStack(spacing: 8) {
            // Tags drop out when the card is narrow, so Download always fits in full.
            ViewThatFits(in: .horizontal) {
                tags(showsVariable: true)
                tags(showsVariable: false)
                Color.clear.frame(width: 0, height: 0)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            if isDownloading {
                HStack(spacing: 6) {
                    FWSpinner()
                    Text("Downloading").font(.fw(.small, .medium))
                }
                .fixedSize()
            } else if isDownloaded {
                HStack(spacing: 6) {
                    Circle().fill(Palette.success).frame(width: 8, height: 8)
                    Text("Downloaded").font(.fw(.small, .medium))
                }
                .fixedSize()
                .accessibilityElement(children: .combine)
            } else {
                HStack(spacing: 4) {
                    Button("Download") { Task { await model.google.download(family) } }
                        .buttonStyle(IndexButtonStyle(kind: .primary, height: 28))
                        .fixedSize()
                    FWMenu {
                        FWMenuItem(String(localized: "Download & Activate")) { Task { await model.google.download(family, activate: true) } }
                        FWMenuDivider()
                        FWMenuItem(String(localized: "Details…")) { showDetail() }
                    } label: {
                        IndexGlyph("chevron.down").glyphSize(9)
                    }
                    .buttonStyle(IndexIconButtonStyle(size: 28))
                    .fixedSize()
                    .accessibilityLabel("More download options")
                }
                .layoutPriority(2)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
    }
}

struct FormatBadgeLabel: View {
    var text: String
    var body: some View {
        TileChip(text: text)
    }
}

/// A Google family's details, as a Fontwell sheet.
struct GoogleFamilyDetail: View {
    var family: GoogleFamily
    @Environment(AppModel.self) private var model
    @Environment(\.fwDismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var previewURL: URL?

    var body: some View {
        let isDownloaded = model.google.isDownloaded(family.family)
        FWSheetCard(title: family.family, width: 520) {
            VStack(alignment: .leading, spacing: 12) {
                FileFontText(url: previewURL, text: family.nativeSample?.sentence ?? "The quick brown fox jumps over the lazy dog", size: 30, lineLimit: 2)
                FactTable(rows: factRows)
                if let url = family.sourceURL {
                    Button("Open on fonts.google.com") { openURL(url) }
                        .buttonStyle(IndexButtonStyle(kind: .quiet))
                        .accessibilityAddTraits(.isLink)
                }
                HStack(spacing: 8) {
                    if isDownloaded {
                        Button("Remove Download", role: .destructive) {
                            Task { await model.google.remove(family.family) }
                            dismiss()
                        }
                        .buttonStyle(IndexButtonStyle(kind: .destructive))
                        Button("Activate") {
                            let faces = model.catalog.faces.values.filter { $0.location == .google && $0.familyName == family.family }
                            Task { await model.activation.activate(Array(faces)) }
                        }
                        .buttonStyle(IndexButtonStyle(kind: .primary))
                    } else {
                        Button("Download") { Task { await model.google.download(family) } }
                            .buttonStyle(IndexButtonStyle(kind: .secondary))
                        Button("Download & Activate") { Task { await model.google.download(family, activate: true) } }
                            .buttonStyle(IndexButtonStyle(kind: .primary))
                    }
                    Spacer()
                    Button("Done") { dismiss() }
                        .buttonStyle(IndexButtonStyle(kind: .secondary))
                        .keyboardShortcut(.defaultAction)
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 24)
            .padding(.top, 6)
            .padding(.bottom, 22)
        }
        .foregroundStyle(Palette.ink)
        .task(id: family.family) { previewURL = await model.google.previewURL(for: family) }
    }

    private var factRows: [(label: LocalizedStringKey, value: String)] {
        var rows: [(label: LocalizedStringKey, value: String)] = [
            ("Category", family.category),
            ("Designers", family.designers.joined(separator: ", ")),
            ("Styles", family.styles.joined(separator: ", ")),
        ]
        if !family.axes.isEmpty {
            rows.append(("Axes", family.axes.map { "\($0.tag) \(Int($0.min))–\(Int($0.max))" }.joined(separator: ", ")))
        }
        rows.append(("Subsets", family.subsets.filter { $0 != "menu" }.joined(separator: ", ")))
        rows.append(("Added", family.dateAdded ?? ""))
        rows.append(("Updated", family.lastModified ?? ""))
        rows.append(("License", String(localized: "Open source (SIL OFL or Apache, included with the download)")))
        return rows
    }
}
