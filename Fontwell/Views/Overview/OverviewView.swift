import SwiftUI

/// The Overview as bands (owner decision, 12 Nov 2026): the library's size, what it's made of
/// (a band split into the category colours), what's active, what was added lately and a font of
/// the day, with the styles by weight along the bottom. Every number comes from the catalog,
/// activation and organization stores; nothing is invented.
struct OverviewView: View {
    @Bindable var state: WorkspaceState
    /// Opens Go to (wired by the window).
    var onOpenCollections: () -> Void = {}

    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let data = OverviewData(model: model)
        ScrollView {
            VStack(spacing: GlassChromeMetrics.bandSpacing) {
                sizeBand(data)
                makeupBand(data)
                activeBand(data)
                addedBand(data)
                if let attention = data.attention { attentionBand(attention) }
                if let spotlight = data.spotlight { spotlightBand(spotlight) }
                weightsBand(data)
            }
            // Rounded bands stacked edge to edge (owner, 22 Nov 2026).
            .padding(.bottom, GlassChromeMetrics.bandGap + GlassChromeMetrics.bandOverlap)
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(Palette.ink)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Overview")
        .accessibilityIdentifier("overview")
    }

    // MARK: Bands

    /// A band's two parts: the big statement on the left, facts and actions in the column on the right.
    private func band<Left: View, Right: View>(height: CGFloat, fill: Color, ink: Color = Palette.ink, extraTop: CGFloat = 0, @ViewBuilder left: () -> Left, @ViewBuilder right: () -> Right) -> some View {
        HStack(alignment: .top, spacing: 0) {
            left()
                // Gentler than the font bands: the statements fill their bands.
                .bandParallax(0.015, limit: 5)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.leading, 24)
                .padding(.bottom, 16)
            Rectangle().fill(ink.opacity(0.18)).frame(width: 1).padding(.vertical, 10)
            VStack(alignment: .leading, spacing: 4) { right() }
                .frame(width: 400, alignment: .topLeading)
                .frame(maxHeight: .infinity, alignment: .topLeading)
                .padding(.leading, 16)
                .padding(.vertical, 14)
        }
        // The band below covers the bottom 32 pt (stacked bands, 21 Nov 2026).
        .padding(.bottom, GlassChromeMetrics.bandOverlap)
        .frame(height: height + GlassChromeMetrics.bandOverlap)
        .foregroundStyle(ink)
        .clipShape(GlassChromeMetrics.bandShape)
        // One background per band: a second one under it would show its top edge as a faint line.
        .background(StackedBandBackground(fill: fill, extraTop: extraTop))
    }

    private func sizeBand(_ data: OverviewData) -> some View {
        // The band's white runs up under the window's floating strip to the top edge, as the
        // first font band's colour does (owner, 14 Nov 2026).
        band(height: 150, fill: Palette.surface, extraTop: Self.firstBandReach) {
            HStack(alignment: .lastTextBaseline, spacing: 16) {
                Text.tight(data.familyCount.formatted(), kerning: -7).font(.fw(size: 128))
                Text(data.familyCount == 1 ? "family" : "families").font(.fw(size: 30, .semibold)).kerning(-1)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
        } right: {
            Text(data.styleCount == 1 ? "1 style" : "\(data.styleCount.formatted()) styles").font(.fw(.small, .semibold))
            Text(data.sourceCount == 1 ? "From 1 source" : "From \(data.sourceCount) sources").font(.fw(.small))
            Spacer(minLength: 8)
            Button("Show All Fonts") { state.sidebarSelection = .allFonts }
                .buttonStyle(IndexButtonStyle(kind: .primary, height: 30))
        }
    }

    /// How far the first band's white reaches above it: the strip's height, and enough more
    /// that it still reaches the window's top edge while the page bounces at the top.
    static let firstBandReach: CGFloat = BandsChromeMetrics.stripHeight + 240

    private func makeupBand(_ data: OverviewData) -> some View {
        var entries: [(category: FontCategory?, name: String, count: Int)] = data.categoryCounts.map { ($0.category, $0.category.displayName, $0.count) }
        if data.unclassifiedCount > 0 { entries.append((nil, String(localized: "Other"), data.unclassifiedCount)) }
        let total = max(1, entries.reduce(0) { $0 + $1.count })
        return GeometryReader { proxy in
            let widths = Self.segmentWidths(entries.map(\.count), in: proxy.size.width, minimum: 84)
            HStack(spacing: 0) {
                ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                    let share = Self.percent(entry.count, of: total)
                    let fill = Palette.band(for: entry.category ?? .other, alternate: false)
                    if let category = entry.category {
                        Button { showCategory(category) } label: {
                            segment(name: entry.name, count: entry.count, share: share, width: widths[index])
                                .background(fill)
                        }
                        .buttonStyle(.plain)
                        .fwHelp("Show \(entry.name) fonts (\(share))")
                        .accessibilityLabel("\(entry.name), \(entry.count) families, \(share)")
                    } else {
                        segment(name: entry.name, count: entry.count, share: share, width: widths[index])
                            .background(fill)
                            .fwHelp("Not classified (\(share))")
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Not classified, \(entry.count) families, \(share)")
                    }
                }
            }
        }
        // The colours run to the band's bottom edge, under the next band (stacked like the
        // font lists); only the text keeps clear of the overlap.
        .frame(height: 140 + GlassChromeMetrics.bandOverlap)
        .clipShape(GlassChromeMetrics.bandShape)
        .background(StackedBandBackground(fill: Palette.surface))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Library make-up by category")
    }

    /// Splits `width` in proportion to `counts`, but never narrower than `minimum`, so a small
    /// category still has room for its name and count. The larger segments give up the room.
    static func segmentWidths(_ counts: [Int], in width: CGFloat, minimum: CGFloat) -> [CGFloat] {
        guard !counts.isEmpty, width > 0 else { return counts.map { _ in 0 } }
        let floor = min(minimum, width / CGFloat(counts.count))
        var fixed = Set<Int>()
        while true {
            let free = width - floor * CGFloat(fixed.count)
            let freeTotal = counts.indices.filter { !fixed.contains($0) }.reduce(0) { $0 + counts[$1] }
            let widths = counts.indices.map { index -> CGFloat in
                fixed.contains(index) ? floor : free * CGFloat(counts[index]) / CGFloat(max(1, freeTotal))
            }
            let tooNarrow = counts.indices.filter { !fixed.contains($0) && widths[$0] < floor }
            if tooNarrow.isEmpty { return widths }
            fixed.formUnion(tooNarrow)
        }
    }

    private func segment(name: String, count: Int, share: String, width: CGFloat) -> some View {
        let wide = width > 200
        return VStack(alignment: .leading, spacing: 0) {
            Text(wide ? "\(name) · \(share)" : name)
                .font(.fw(.small, .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Spacer(minLength: 0)
            Text.tight(count.formatted(), kerning: wide ? -4 : -1.5)
                .font(.fw(size: wide ? 72 : (width > 120 ? 44 : 30)))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
        .padding(.horizontal, width > 100 ? 16 : 10)
        .padding(.top, 12)
        .padding(.bottom, 14 + GlassChromeMetrics.bandOverlap)
        .frame(width: max(0, width), alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(Palette.ink)
        .contentShape(Rectangle())
        .clipped()
    }

    private func activeBand(_ data: OverviewData) -> some View {
        band(height: 120, fill: Palette.ink, ink: Palette.onInk) {
            HStack(alignment: .lastTextBaseline, spacing: 16) {
                Text.tight(data.activeCount.formatted(), kerning: -5).font(.fw(size: 96))
                Text(data.activeCount == 1 ? "style active right now" : "styles active right now").font(.fw(size: 26, .semibold)).kerning(-0.8)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
        } right: {
            Text(data.temporaryFaceCount == 0 ? "Nothing until quit" : "\(data.temporaryFaceCount) until you quit").font(.fw(.small, .semibold))
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Button("Show Active") { state.sidebarSelection = .active }
                    .buttonStyle(InkOnInkButtonStyle(filled: true))
                if data.temporaryFaceCount > 0 {
                    Button("Turn Off Temporary") {
                        FontActionRunner(model: model, state: state).deactivate(data.temporaryFamilies.flatMap(\.faces))
                    }
                    .buttonStyle(InkOnInkButtonStyle(filled: false))
                }
            }
        }
    }

    private func addedBand(_ data: OverviewData) -> some View {
        band(height: 110, fill: Palette.field) {
            HStack(alignment: .bottom, spacing: 16) {
                Text.tight("+\(data.addedLast30.formatted())", kerning: -4).font(.fw(size: 72)).lineLimit(1)
                Text(data.addedLast30 == 1 ? "style added in the last 30 days" : "styles added in the last 30 days")
                    .font(.fw(size: 22, .semibold)).kerning(-0.6).lineLimit(1).minimumScaleFactor(0.6)
                    .padding(.bottom, 8)
                Spacer(minLength: 12)
                let peak = max(1, data.addedByWeek.max() ?? 1)
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(Array(data.addedByWeek.enumerated()), id: \.offset) { index, value in
                        Rectangle()
                            .fill(index >= 4 ? Palette.ink : Palette.ink.opacity(0.4))
                            .frame(width: 16, height: max(3, 52 * CGFloat(value) / CGFloat(peak)))
                    }
                }
                .padding(.trailing, 24)
                .padding(.bottom, 6)
                .accessibilityElement()
                .accessibilityLabel("Styles added per week over 8 weeks")
                .accessibilityValue(data.addedByWeek.map(String.init).joined(separator: ", "))
            }
        } right: {
            Text("8 weeks").font(.fw(.small, .semibold))
            if !data.recents.isEmpty {
                Text("Recently used: \(data.recents.map(\.familyName).joined(separator: ", "))").font(.fw(.small)).lineLimit(2)
            }
            Spacer(minLength: 6)
            Button("Show Recents") { state.sidebarSelection = .recents }
                .buttonStyle(IndexButtonStyle(kind: .primary, height: 30))
        }
    }

    private func attentionBand(_ attention: OverviewData.Attention) -> some View {
        band(height: 96, fill: Palette.surface) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Needs attention").font(.fw(.small, .semibold))
                Text("\(attention.subject) \(attention.message)").font(.fw(size: 22, .semibold)).kerning(-0.6).lineLimit(2)
            }
        } right: {
            Text(attention.count == 1 ? "1 thing" : "\(attention.count) things").font(.fw(.small, .semibold))
            Spacer(minLength: 6)
            Button(attention.primaryTitle) { open(attention) }
                .buttonStyle(IndexButtonStyle(kind: .primary, height: 30))
        }
        .overlay(alignment: .leading) { Rectangle().fill(Palette.warning).frame(width: 5) }
    }

    private func spotlightBand(_ spotlight: OverviewData.Spotlight) -> some View {
        // The font's own band colour (second tone), as in the library.
        let fill = Palette.bandColour(for: spotlight.face.familyName, alternate: true)
        return band(height: 130, fill: fill) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Font of the day").font(.fw(.small, .semibold))
                    .padding(.horizontal, 12)
                    .frame(height: 26)
                    .background(Capsule().fill(Palette.onPastel))
                Spacer(minLength: 0)
                FontPreviewText(face: spotlight.face, text: spotlight.name, size: 78)
                    .lineLimit(1)
            }
            .padding(.top, 12)
            .frame(maxHeight: .infinity, alignment: .topLeading)
        } right: {
            Text(spotlight.facts).font(.fw(.small, .semibold)).lineLimit(2)
            Spacer(minLength: 6)
            HStack(spacing: 6) {
                if spotlight.canTry {
                    Button("Try Until Quit") { FontActionRunner(model: model, state: state).activate(spotlight.faces, temporary: true) }
                        .buttonStyle(IndexButtonStyle(kind: .primary, height: 30))
                }
                Button("Show") { openWindow(id: "detail", value: spotlight.face.id) }
                    .buttonStyle(BandOutlineButtonStyle())
            }
        }
        .environment(\.cardFill, fill)
    }

    /// Styles by weight, with the most common weight large: the last band.
    private func weightsBand(_ data: OverviewData) -> some View {
        let peak = max(1, data.weightCounts.max() ?? 1)
        let common = (data.weightCounts.firstIndex(of: peak) ?? 3) + 1
        return band(height: 150, fill: Palette.paper) {
            HStack(alignment: .lastTextBaseline, spacing: 12) {
                Text.tight("\(common * 100)", kerning: -5).font(.fw(size: 96))
                Text("most common weight").font(.fw(size: 22, .semibold)).kerning(-0.6)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
        } right: {
            Text("Styles by weight").font(.fw(.small, .semibold))
            Spacer(minLength: 6)
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(0..<9, id: \.self) { index in
                    VStack(spacing: 4) {
                        Rectangle()
                            .fill(index + 1 == common ? Palette.ink : Palette.ink.opacity(0.22))
                            .frame(height: max(3, 52 * CGFloat(data.weightCounts[index]) / CGFloat(peak)))
                        Text(verbatim: "\((index + 1) * 100)")
                            .font(.fw(.caption, .semibold))
                            .foregroundStyle(index + 1 == common ? Palette.ink : Palette.ink2)
                            .fixedSize()
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Weight \((index + 1) * 100): \(data.weightCounts[index]) styles")
                }
            }
            .padding(.trailing, 20)
        }
    }

    /// "25%", or "<1%" for a small share that would round to nothing.
    static func percent(_ count: Int, of total: Int) -> String {
        let value = Double(count) / Double(max(1, total)) * 100
        return value > 0 && value < 1 ? "<1%" : "\(Int(value.rounded()))%"
    }

    private func showCategory(_ category: FontCategory) {
        state.filters.categories = [category]
        state.sidebarSelection = .allFonts
    }

    private func open(_ attention: OverviewData.Attention) {
        switch attention.kind {
        case .issues: state.showActivity = true
        case .place(let item): state.sidebarSelection = item
        }
    }
}

/// A pill on an ink band: paper-filled, or outlined in paper.
struct InkOnInkButtonStyle: ButtonStyle {
    var filled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.fw(.small, .semibold))
            .padding(.horizontal, 14)
            .frame(height: 30)
            .foregroundStyle(filled ? Palette.ink : Palette.onInk)
            .background {
                if filled { Capsule().fill(Palette.onInk) } else { Capsule().strokeBorder(Palette.onInk.opacity(0.8), lineWidth: 1.5) }
            }
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule())
    }
}

// MARK: - Data

/// Everything the Overview shows, computed from the stores in one pass.
@MainActor
private struct OverviewData {
    struct TemporaryFamily: Identifiable {
        var id: String { name }
        var name: String
        var faces: [FontFace]
    }

    struct Recent: Identifiable {
        var id: String { familyName }
        var familyName: String
        var face: FontFace
        var lastUsed: Date
    }

    struct Collection: Identifiable {
        var id: String { "\(kind)-\(name)" }
        var name: String
        var kind: String
        var count: Int
        var item: SidebarItem
    }

    struct Attention {
        enum Kind: Equatable { case issues, place(SidebarItem) }
        var kind: Kind
        var count: Int
        var subject: String
        var message: String
        var primaryTitle: LocalizedStringKey
    }

    var activeCount = 0
    var temporaryFaceCount = 0
    var temporaryFamilies: [TemporaryFamily] = []
    var familyCount = 0
    var styleCount = 0
    var sourceCount = 0
    var recents: [Recent] = []
    var topTags: [Tag] = []
    var collections: [Collection] = []
    var attention: Attention?
    /// Families per category, largest first.
    var categoryCounts: [(category: FontCategory, count: Int)] = []
    var unclassifiedCount = 0
    /// Styles per weight, 100 to 900.
    var weightCounts: [Int] = Array(repeating: 0, count: 9)
    var addedLast30 = 0
    /// Styles added in each of the last eight weeks, oldest first.
    var addedByWeek: [Int] = Array(repeating: 0, count: 8)
    struct Spotlight {
        var name: String
        var face: FontFace
        var faces: [FontFace]
        var facts: String
        var canTry: Bool
    }
    /// One family a day from the library, the same all day.
    var spotlight: Spotlight?

    init(model: AppModel) {
        let catalog = model.catalog
        let activation = model.activation
        let organization = model.organization

        var families = Set<String>()
        var sources = Set<SourceKind>()
        var temporary: [String: [FontFace]] = [:]
        var byKey: [FaceKey: FontFace] = [:]
        var folderCounts: [UUID: Int] = [:]
        var familyCategory: [String: FontCategory] = [:]
        var familyFaces: [String: [FontFace]] = [:]
        let now = Date()
        for face in catalog.faces.values {
            if case .iconCollection = face.location { continue }
            styleCount += 1
            familyCategory[face.familyKey] = familyCategory[face.familyKey] ?? face.category
            if face.location != .system { familyFaces[face.familyKey, default: []].append(face) }
            weightCounts[min(8, max(0, Int((Double(face.weightClass) / 100).rounded()) - 1))] += 1
            let age = now.timeIntervalSince(face.dateAdded)
            if age >= 0 {
                if age < 30 * 86_400 { addedLast30 += 1 }
                let week = Int(age / (7 * 86_400))
                if week < 8 { addedByWeek[7 - week] += 1 }
            }
            families.insert(face.familyKey)
            sources.insert(SourceKind(face.location))
            byKey[face.metadataKey] = face
            if case .folder(let id) = face.location { folderCounts[id, default: 0] += 1 }
            let state = activation.state(for: face)
            // Same rule as the Active view: active, and not a macOS system font.
            if face.location != .system && state.isActive { activeCount += 1 }
            if state == .activeTemporarily { temporary[face.familyName, default: []].append(face) }
        }
        familyCount = families.count
        sourceCount = sources.count
        var perCategory: [FontCategory: Int] = [:]
        for category in familyCategory.values { perCategory[category == .slabSerif ? .serif : category, default: 0] += 1 }
        // Families Fontwell couldn't classify are counted apart, not drawn as a category.
        unclassifiedCount = perCategory.removeValue(forKey: .other) ?? 0
        categoryCounts = perCategory.map { (category: $0.key, count: $0.value) }.sorted { $0.count > $1.count }
        // Font of the day: the same family all day, a different one tomorrow.
        let keys = familyFaces.keys.sorted()
        if !keys.isEmpty {
            let day = Calendar.current.ordinality(of: .day, in: .era, for: now) ?? 0
            let faces = (familyFaces[keys[day % keys.count]] ?? []).sorted(by: QueryEngine.faceOrder)
            if let face = faces.first(where: { !$0.isItalic && $0.weightClass == 400 }) ?? faces.first {
                let states = faces.map { activation.state(for: $0) }
                let styles = faces.count == 1 ? String(localized: "1 style") : String(localized: "\(faces.count) styles")
                let state = states.allSatisfy(\.isActive) ? String(localized: "active") : String(localized: "not active")
                let facts = [face.designer, styles, state].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                let canTry = faces.contains { $0.format.canActivate && $0.location != .adobe } && states.contains { $0 == .inactive }
                spotlight = Spotlight(name: face.familyName, face: face, faces: faces, facts: facts, canTry: canTry)
            }
        }
        temporaryFaceCount = temporary.values.reduce(0) { $0 + $1.count }
        var groups: [TemporaryFamily] = []
        for (name, faces) in temporary {
            groups.append(TemporaryFamily(name: name, faces: faces.sorted { $0.displayStyle < $1.displayStyle }))
        }
        groups.sort { (a: TemporaryFamily, b: TemporaryFamily) -> Bool in
            if a.faces.count != b.faces.count { return a.faces.count > b.faces.count }
            return a.name < b.name
        }
        temporaryFamilies = groups

        // Recently used: the newest use per family.
        var seenFamilies = Set<String>()
        for (key, usage) in organization.usage.sorted(by: { $0.value.lastUsed > $1.value.lastUsed }) {
            guard let face = byKey[key], seenFamilies.insert(face.familyKey).inserted else { continue }
            recents.append(Recent(familyName: face.familyName, face: face, lastUsed: usage.lastUsed))
            if recents.count == 3 { break }
        }

        // Tags by how many fonts carry them.
        var tagCounts: [(tag: Tag, count: Int)] = []
        for tag in organization.tags {
            let count = organization.keys(taggedWith: tag.id).count
            if count > 0 { tagCounts.append((tag: tag, count: count)) }
        }
        tagCounts.sort { (a: (tag: Tag, count: Int), b: (tag: Tag, count: Int)) -> Bool in
            if a.count != b.count { return a.count > b.count }
            return a.tag.name < b.tag.name
        }
        topTags = tagCounts.prefix(3).map { $0.tag }

        // Collections: libraries, folders, then the busiest tags.
        for library in model.libraries.libraries {
            collections.append(Collection(name: library.name, kind: String(localized: "library"), count: library.fontCount, item: .library(library.id)))
        }
        for folder in model.folders.folders {
            collections.append(Collection(name: folder.name, kind: String(localized: "folder"), count: folderCounts[folder.id] ?? 0, item: .folder(folder.id, subpath: nil)))
        }
        for entry in tagCounts.prefix(2) {
            collections.append(Collection(name: organization.tagPath(entry.tag.id), kind: String(localized: "tag"), count: entry.count, item: .tag(entry.tag.id)))
        }

        // Needs attention: messages first, then libraries and folders Fontwell can't reach.
        let issues = model.jobs.issues
        let unreachableLibraries = model.libraries.libraries.filter { [.offline, .missing, .damaged].contains($0.status) }
        let unreachableFolders = model.folders.folders.filter { [.offline, .missing, .permissionDenied].contains($0.status) }
        let total = issues.count + unreachableLibraries.count + unreachableFolders.count
        if let issue = issues.first {
            attention = Attention(kind: .issues, count: total, subject: issue.title, message: issue.detail, primaryTitle: "Review")
        } else if let library = unreachableLibraries.first {
            attention = Attention(kind: .place(.library(library.id)), count: total, subject: library.name, message: String(localized: "is \(library.status.title.lowercased()). Its fonts can't be activated."), primaryTitle: "Open Library")
        } else if let folder = unreachableFolders.first {
            attention = Attention(kind: .place(.folder(folder.id, subpath: nil)), count: total, subject: folder.name, message: String(localized: "can't be read right now: \(folder.status.title.lowercased())."), primaryTitle: "Open Folder")
        }
    }

    static func greeting(now: Date = Date()) -> LocalizedStringKey {
        switch Calendar.current.component(.hour, from: now) {
        case 5..<12: "Good morning."
        case 12..<18: "Good afternoon."
        default: "Good evening."
        }
    }
}
