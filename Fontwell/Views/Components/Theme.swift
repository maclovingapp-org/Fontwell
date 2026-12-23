import CoreText
import SwiftUI

/// Visual constants: soft cards on a light grey window, so the fonts themselves carry the colour.
enum Theme {
    static let cardCornerRadius: CGFloat = Ink.cardRadius
    /// Side panels inside a page (collection lists, detail bars).
    static let panelCornerRadius: CGFloat = Ink.radius + 4
    static let gridSpacing: CGFloat = 12
    /// Horizontal inset shared by page headers and the content below them.
    static let pagePadding: CGFloat = 20
    /// Foreground emphasis (icons, marks). Ink, because the lime accent is only ever a fill.
    static let accent = Palette.ink

    /// The app icon as Finder shows it. (`NSApp.applicationIconImage` can still be the generic
    /// placeholder while the first window is built.)
    @MainActor static var appIcon: NSImage { NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath) }

    static func cardMinimumWidth(previewSize: Double) -> CGFloat {
        CGFloat(min(560, max(220, 120 + previewSize * 4.5)))
    }

    /// Height of a one-line specimen at a preview size (room for ascenders and descenders).
    static func previewLineHeight(_ size: Double) -> CGFloat {
        CGFloat(max(18, size * 1.32))
    }
}

// MARK: - Color roles

/// Colour roles, all drawn from Fontwell's own tokens (see DesignSystem.swift): a light grey
/// window, white cards, ink, and a pastel per font category. They adapt to Light/Dark and
/// Increase Contrast.
enum Palette {
    // Tokens
    static let paper = Color(nsColor: .fontwellPaper)
    static let surface = Color(nsColor: .fontwellSurface)
    static let field = Color(nsColor: .fontwellField)
    static let ink = Color(nsColor: .fontwellInk)
    static let ink2 = Color(nsColor: .fontwellInk2)
    static let ink3 = Color(nsColor: .fontwellInk3)
    static let onInk = Color(nsColor: .fontwellOnInk)
    /// Filled controls and the text on them.
    static let primary = Color(nsColor: .fontwellPrimary)
    static let onPrimary = Color(nsColor: .fontwellOnPrimary)
    /// The icon's coral: the selected state.
    static let coral = Color(nsColor: .fontwellCoral)
    /// Text and icons on a coral fill.
    static let onCoral = Color(nsColor: .fontwellOnCoral)
    /// Coral that reads as text: counts, numbers, alerts.
    static let coralText = Color(nsColor: .fontwellCoralText)
    /// The icon's guide blue: focus and hover.
    static let guide = Color(nsColor: .fontwellGuide)
    static let onPastel = Color(nsColor: .fontwellOnPastel)
    static let hover = Color(nsColor: .fontwellHover)
    static let chipLine = Color(nsColor: .fontwellChipLine)

    // Pastels
    static let beige = Color(nsColor: .fontwellBeige)
    static let sky = Color(nsColor: .fontwellSky)
    static let lilac = Color(nsColor: .fontwellLilac)
    static let pink = Color(nsColor: .fontwellPink)
    static let mint = Color(nsColor: .fontwellMint)
    static let peach = Color(nsColor: .fontwellPeach)
    static let mist = Color(nsColor: .fontwellMist)

    /// The pastel that stands for a font category: serif beige, sans sky, display lilac,
    /// script pink, mono mint, slab peach, everything else mist.
    static func pastel(for category: FontCategory?) -> Color {
        switch category {
        case .serif: beige
        case .sansSerif: sky
        case .display: lilac
        case .script: pink
        case .monospace: mint
        case .slabSerif: peach
        default: mist
        }
    }

    static let cardPastels: [Color] = NSColor.fontwellCardPastels.map { Color(nsColor: $0) }

    /// A stable index into `cardPastels` for a name (FNV-1a, so it is the same on every launch,
    /// unlike Swift's randomised `hashValue`).
    static func cardPastelIndex(for name: String) -> Int {
        Int(stableHash(name) % UInt64(cardPastels.count))
    }

    /// FNV-1a over the name's UTF-8: the same number on every launch and every Mac.
    static func stableHash(_ name: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in name.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }

    /// The pastel for a font family's card and details header.
    static func cardPastel(for name: String) -> Color {
        cardPastels[cardPastelIndex(for: name)]
    }

    /// The dot that names a category in a chart's legend: the category's colour.
    static func dot(for category: FontCategory?) -> Color {
        band(for: category, alternate: false)
    }

    // MARK: Band colours (owner decision, 14 Nov 2026)

    /// One of the ten band colours and whether it is the second (lighter) tone.
    struct BandTone: Hashable, Sendable {
        var index: Int
        var alternate = false
    }

    static let bandColourCount = NSColor.fontwellBandColourTones.count

    /// A family's own band colour: from its name, so it is the same on every launch, in every
    /// list and in the details window. It has nothing to do with the font's category.
    static func bandColourIndex(for name: String) -> Int {
        // Case and accents don't count ("Abitare Sans" and "ABITARE SANS" are one family).
        bandColourIndex(forKey: FontFamily.key(for: name))
    }

    /// The band colour for a family key (`FontFamily.key(for:)`).
    private static func bandColourIndex(forKey key: String) -> Int {
        // The hash is mixed again (MurmurHash3's finalizer) because FNV alone barely moves when
        // only the end of a name changes, which would give "Acme One" and "Acme Two" related colours.
        var hash = stableHash(key)
        hash ^= hash >> 33
        hash = hash &* 0xff51_afd7_ed55_8ccd
        hash ^= hash >> 33
        hash = hash &* 0xc4ce_b9fe_1a85_ec53
        hash ^= hash >> 33
        return Int(hash % UInt64(bandColourCount))
    }

    /// The colour for one band.
    static func band(_ tone: BandTone) -> Color {
        let count = bandColourCount
        return bandToneColors[(((tone.index % count) + count) % count) * 2 + (tone.alternate ? 1 : 0)]
    }

    /// A family's band colour where it stands alone (the details window, the font of the day).
    static func bandColour(for name: String, alternate: Bool = false) -> Color {
        band(BandTone(index: bandColourIndex(for: name), alternate: alternate))
    }

    /// The colours for a list of bands, top to bottom, from each band's family name. Two
    /// neighbours never look the same: a band whose own colour matches the band above moves to
    /// the next colour, and a band of the same family as the one above (Show Every Style) keeps
    /// the family's colour and switches tone.
    static func bandTones(names: [String]) -> [BandTone] {
        var result: [BandTone] = []
        result.reserveCapacity(names.count)
        var previousName: String?
        for name in names.lazy.map(FontFamily.key(for:)) {
            if let previous = result.last, previousName == name {
                result.append(BandTone(index: previous.index, alternate: !previous.alternate))
            } else {
                var index = bandColourIndex(forKey: name)
                if index == result.last?.index { index = (index + 1) % bandColourCount }
                result.append(BandTone(index: index))
            }
            previousName = name
        }
        return result
    }

    /// Made once, so drawing a band never builds a new dynamic colour. Two per colour: tone, second tone.
    private static let bandToneColors: [Color] = (0..<bandColourCount).flatMap { index in
        [Color(nsColor: .fontwellBandColour(index, alternate: false)), Color(nsColor: .fontwellBandColour(index, alternate: true))]
    }

    /// A category's colour, for charts of what the library is made of (the Overview's make-up
    /// band) and the colour well's swatches. Font bands don't use it: see `band(_:)`.
    static func band(for category: FontCategory?, alternate: Bool) -> Color {
        let key = BandKey(category: category, alternate: alternate)
        if let cached = bandColors[key] { return cached }
        return Color(nsColor: .fontwellBand(category, alternate: alternate))
    }

    private struct BandKey: Hashable {
        var category: FontCategory?
        var alternate: Bool
    }

    /// Made once, so drawing a band never builds a new dynamic colour.
    private static let bandColors: [BandKey: Color] = {
        var result: [BandKey: Color] = [:]
        for category in [Optional<FontCategory>.none] + FontCategory.allCases.map(Optional.some) {
            for alternate in [false, true] {
                result[BandKey(category: category, alternate: alternate)] = Color(nsColor: .fontwellBand(category, alternate: alternate))
            }
        }
        return result
    }()

    // Roles
    static let panel = surface
    static let card = surface
    /// A flat, soft fill for a side panel inside a page.
    static let softFill = Color(nsColor: .fontwellWash)
    /// Hairline rules between rows.
    static let border = Color(nsColor: .fontwellRule)
    static let chipBorder = chipLine
    static let selection = Color(nsColor: .fontwellHover)
    static let text = ink
    static let textSecondary = ink2
    /// Hover and pressed washes.
    static let fill = hover
    static let track = Color(nsColor: .fontwellTrack)
    /// The emphasis colour: ink (the primary action is a black pill).
    static let accent = ink
    /// Kept from the previous design: what was lime is now ink, with white on it.
    static let lime = ink
    static let onLime = onInk

    // Status
    static let success = Color(nsColor: .fontwellGreen)
    /// Green on an ink fill: the mark in the status pill of a font that is on.
    static let successOnInk = Color(nsColor: .fontwellGreenOnInk)
    /// The outline of a status pill that is off.
    static let statusLine = Color(nsColor: .fontwellStatusLine)
    static let warning = Color(nsColor: .fontwellOrange)
    static let critical = Color(nsColor: .fontwellRed)
}

// MARK: - Page header

/// The header at the top of every page: a title, a one-line summary and optional controls.
/// Every page uses it so titles, spacing and control placement line up everywhere.
/// The line under the header card on pages with their own controls: the page's facts on the
/// left and its controls on the right. The title is optional, since the header card already
/// names the page.
struct PageHeader<Trailing: View>: View {
    var title: String?
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    init(title: String? = nil, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if let title {
                    Text(title)
                        .font(.fw(.title, .semibold))
                        .kerning(-0.4)
                        .lineLimit(1)
                }
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.fw(.small))
                        .foregroundStyle(Palette.ink2)
                        .lineLimit(1)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 12)
            trailing
                .fixedSize()
        }
        .padding(.horizontal, Theme.pagePadding)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("context-header")
    }
}

// MARK: - One-line specimen

/// A single line of specimen text that runs to the edge and fades out instead of ending in
/// "…" — an ellipsis would misrepresent the letterforms.
struct SpecimenLine<Content: View>: View {
    var height: CGFloat
    /// Names: shrink to fit the width instead of fading, so a family or style name is never
    /// cut off. Sample text keeps the fade.
    var fits = false
    @ViewBuilder var content: Content
    @Environment(\.cardFill) private var cardFill

    var body: some View {
        // Every specimen sits on the same baseline (about three quarters down), whatever the
        // font's line metrics, so rows of cards read evenly.
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .alignmentGuide(.firstTextBaseline) { $0.height * 0.76 }
            .overlay(alignment: Alignment(horizontal: .leading, vertical: .firstTextBaseline)) {
                if fits {
                    content
                        .lineLimit(1)
                        .minimumScaleFactor(0.2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    content
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            // Fade the end of a long line into the card with a plain overlay in the card's
            // colour (a gradient mask would render every card offscreen while scrolling).
            .overlay(alignment: .trailing) {
                if let cardFill, !fits {
                    LinearGradient(colors: [cardFill.opacity(0), cardFill], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 28)
                        .allowsHitTesting(false)
                }
            }
            .clipped()
    }
}

extension EnvironmentValues {
    /// The fill of the card a view sits on, so specimen lines can fade into it.
    @Entry var cardFill: Color? = nil
    /// Whether the pointer is over the card a view sits on (set by `HoverTileSurface`).
    @Entry var cardHovered = false
}

/// A card surface that tracks hover itself, so moving the pointer across cards redraws only the
/// outline, the shadow and whatever reads `cardHovered` (the star), never the card's content.
struct HoverTileSurface: ViewModifier {
    var isSelected: Bool
    var fill: Color
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .environment(\.cardHovered, isHovered)
            .modifier(SpecimenTileSurface(isSelected: isSelected, isHovered: isHovered, fill: fill))
            .onHover { isHovered = $0 }
    }
}

/// Development-only switches that force the accessibility fallbacks on, so the Reduce
/// Transparency / Increase Contrast designs can be reviewed and UI-tested without changing
/// system settings. Ignored in Release builds.
enum DebugAccessibility {
    static let reduceTransparencyKey = "debug.forceReduceTransparency"
    static let increaseContrastKey = "debug.forceIncreaseContrast"
    #if DEBUG
    static let enabled = true
    #else
    static let enabled = false
    #endif
}

extension View {
    /// A floating surface (toasts, drag previews): a white card with a soft shadow. Kept under
    /// its old name so call sites read the same; there is no glass anywhere.
    func fontwellGlass(interactive: Bool = false) -> some View {
        indexPanel(radius: 999)
    }

    func fontwellGlass<S: InsettableShape>(in shape: S, interactive: Bool = false) -> some View {
        indexPanel(radius: Ink.radius)
    }

    /// The window background: solid parchment, the paper of the app icon (deep navy in Dark
    /// Mode). Cards and bars sit on top of it.
    func paperWindowBackground() -> some View {
        modifier(PaperWindowBackground())
    }

    /// A side panel inside a page: a white card.
    func floatingPanel() -> some View {
        indexBox(radius: Theme.panelCornerRadius, fill: Palette.surface)
    }
}

/// The solid parchment under every Fontwell window (navy at night).
struct PaperWindowBackground: ViewModifier {
    func body(content: Content) -> some View {
        // Solid parchment from the app icon (owner decision: no translucency).
        content
            .background { Palette.paper.ignoresSafeArea() }
            .containerBackground(Palette.paper, for: .window)
    }
}

/// A specimen card (Google Fonts, icons): a white rounded card, ringed in ink when selected.
struct SpecimenSurface: ViewModifier {
    var isSelected: Bool
    var isHovered: Bool
    @Environment(\.specimenPaperFill) private var paperFill

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
        content
            .background(shape.fill(paperFill ?? Palette.card))
            .overlay { if isHovered && !isSelected { shape.fill(Palette.hover) } }
            .overlay(shape.strokeBorder(isSelected ? Palette.coral : Color.clear, lineWidth: Ink.emphasis + 0.5))
            .contentShape(shape)
    }
}

// MARK: - Live font preview

/// Renders text in the real font, straight from its file (no installation, no screenshots).
struct FontPreviewText: View {
    var face: FontFace?
    var text: String
    var size: CGFloat
    var lineLimit: Int? = 1
    var features: [String: Int] = [:]
    var variations: [UInt32: Double] = [:]
    var alignment: TextAlignment = .leading
    /// Text to mark (search matches): drawn in ink with the band's colour as the letters.
    var highlight: String = ""
    @Environment(\.cardFill) private var cardFill

    var body: some View {
        // Font files are normally read ahead in the background (`FontRenderCache.prewarm`), so
        // this is a cache hit; a file not read yet is read here so the text never shows blank.
        if let face, let font = FontRenderCache.shared.font(for: face, size: size, features: features, variations: variations) {
            marked
                .font(Font(font))
                .lineLimit(lineLimit)
                .multilineTextAlignment(alignment)
                .accessibilityLabel(Text("\(face.fullName) preview: \(text)"))
        } else {
            HStack(spacing: 6) {
                IndexGlyph("exclamationmark.triangle")
                Text("Preview unavailable")
            }
            .font(.fw(.body))
            .foregroundStyle(Palette.ink2)
        }
    }
}

extension FontPreviewText {
    fileprivate var marked: Text { Text.marking(text, highlight: highlight, cardFill: cardFill) }
}

extension Text {
    /// The text, with the first match of `highlight` marked.
    static func marking(_ text: String, highlight: String, cardFill: Color?) -> Text {
        guard !highlight.isEmpty, let range = text.range(of: highlight, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return Text(verbatim: text)
        }
        var attributed = AttributedString(text)
        if let start = AttributedString.Index(range.lowerBound, within: attributed), let end = AttributedString.Index(range.upperBound, within: attributed) {
            attributed[start..<end].backgroundColor = Palette.ink
            attributed[start..<end].foregroundColor = cardFill ?? Palette.paper
        }
        return Text(attributed)
    }
}

/// The two lines on a font band. Usually the name in the font, then the sample. A font made for
/// another script (Bangla, Arabic, Japanese…) shows that script large, with its name below in the
/// interface font: its Latin letters say little about it, and a closed band cuts off the second line.
struct BandSpecimen<Line: View>: View {
    var title: String
    var sample: String
    var native: NativeSample?
    var lineHeight: CGFloat
    var highlight: String = ""
    /// Draws text in the font; the flag is true for the title.
    @ViewBuilder var line: (_ text: String, _ isTitle: Bool) -> Line
    @Environment(\.cardFill) private var cardFill

    static var nameHeight: CGFloat { 20 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let native {
                let text = native.text(for: sample)
                SpecimenLine(height: lineHeight) { line(text, false) }
                Text.marking(title, highlight: highlight, cardFill: cardFill)
                    .font(.fw(.body, .semibold))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: Self.nameHeight)
                    // Up into the line's descender space, clear of the band below when closed.
                    .padding(.top, -6)
                    // Tall vowel signs on the next line stay out of a closed band.
                    .padding(.bottom, 14)
                SpecimenLine(height: lineHeight) { line(native.companion(to: text), false) }
            } else {
                SpecimenLine(height: lineHeight, fits: true) { line(title, true) }
                SpecimenLine(height: lineHeight) { line(sample, false) }
            }
        }
    }
}

/// Renders text with a font loaded from an arbitrary file (e.g. a Google preview subset).
struct FileFontText: View {
    var url: URL?
    var text: String
    var size: CGFloat
    var lineLimit: Int? = 1

    var body: some View {
        if let url, let font = FontRenderCache.shared.font(fileURL: url, faceIndex: 0, size: size) {
            Text(verbatim: text).font(Font(font)).lineLimit(lineLimit)
        } else {
            // Until the preview file is read: the text in Inter Tight, faint.
            Text(verbatim: text).font(.fw(size: size)).lineLimit(lineLimit).foregroundStyle(Palette.ink.opacity(0.3))
        }
    }
}

// MARK: - Small helpers

struct EmptyStateView: View {
    var title: LocalizedStringKey
    var systemImage: String
    var message: LocalizedStringKey
    var actions: AnyView?

    init(_ title: LocalizedStringKey, systemImage: String, message: LocalizedStringKey, @ViewBuilder actions: () -> some View = { EmptyView() }) {
        self.title = title
        self.systemImage = systemImage
        self.message = message
        let built = actions()
        self.actions = AnyView(built)
    }

    var body: some View {
        // Fontwell's own empty state (ContentUnavailableView draws its text in the system font).
        IndexEmptyState(title, systemImage: systemImage, message: message) { actions }
    }
}

extension Int64 {
    var formattedBytes: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}

extension FontFace {
    var sourceLabel: String {
        switch location {
        case .library, .folder: fileURL.deletingLastPathComponent().lastPathComponent
        default: location.displayName
        }
    }
}

// MARK: - Specimen paper

/// The paper specimens are drawn on, chosen in the preview bar. Automatic follows the window's
/// Light or Dark appearance; the others draw the fonts on a fixed light, dark or accent paper.
enum SpecimenPaper: String, CaseIterable, Identifiable, Sendable {
    case automatic, light, dark, accent

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: String(localized: "Automatic Paper")
        case .light: String(localized: "Light Paper")
        case .dark: String(localized: "Dark Paper")
        case .accent: String(localized: "Accent Color Paper")
        }
    }

    /// The appearance specimens are drawn in on this paper.
    @MainActor func colorScheme(current: ColorScheme) -> ColorScheme {
        switch self {
        case .automatic: current
        case .light: .light
        case .dark: .dark
        case .accent: Self.accentIsLight ? .light : .dark
        }
    }

    /// No paper replaces the cards' own colours any more; paper only sets Light or Dark.
    var fill: Color? { nil }

    /// Light accent colors (yellow, green, orange) take dark type; the others take light type.
    @MainActor static var accentIsLight: Bool {
        guard let color = NSColor.controlAccentColor.usingColorSpace(.sRGB) else { return false }
        let luminance = 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent
        return luminance > 0.6
    }
}

extension EnvironmentValues {
    /// A fill that replaces the card color under specimens (the accent paper), or nil.
    @Entry var specimenPaperFill: Color? = nil
}

extension View {
    /// Draws specimens on the chosen paper: a fixed appearance, and the accent fill if chosen.
    func specimenPaper(_ paper: SpecimenPaper) -> some View {
        modifier(SpecimenPaperModifier(paper: paper))
    }
}

struct SpecimenPaperModifier: ViewModifier {
    var paper: SpecimenPaper
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .environment(\.colorScheme, paper.colorScheme(current: colorScheme))
            .environment(\.specimenPaperFill, paper.fill)
    }
}

// MARK: - Specimen tiles (ruled grid)

/// The two-line monogram a tile shows when there is no preview text: the first two letters of
/// the first two words ("Space Grotesk" → "Sp" over "Gr"), or "Aa" for a one-word name.
enum Monogram {
    static func lines(for name: String) -> [String] {
        let words = name.split { $0 == " " || $0 == "-" }.filter { $0.first?.isLetter == true }
        guard words.count >= 2 else { return ["Aa"] }
        return words.prefix(2).map { String($0.prefix(2)) }
    }

    /// Monogram point size for a preview size: about one and a half times larger, within limits.
    static func size(for previewSize: Double) -> CGFloat {
        CGFloat(min(150, max(30, previewSize * 1.6)))
    }

    /// Height of the monogram area. The same for one and two lines, so tiles line up.
    static func height(for size: CGFloat) -> CGFloat { size * 1.9 }

    /// Where each line's baseline sits, from the top of the area. Lines are placed by baseline,
    /// not by the font's line height, so fonts with very tall or short line metrics still sit
    /// in the same place.
    static func baselines(lineCount: Int, size: CGFloat) -> [CGFloat] {
        lineCount >= 2 ? [size * 0.84, size * 1.68] : [size * 1.3]
    }
}

/// A family's monogram set in one of its own faces, centred in a fixed-height area.
struct MonogramView: View {
    var face: FontFace?
    var familyName: String
    var size: CGFloat

    var body: some View {
        let lines = face?.nativeSample.map { [String($0.letter)] } ?? Monogram.lines(for: familyName)
        let baselines = Monogram.baselines(lineCount: lines.count, size: size)
        ZStack(alignment: .top) {
            ForEach(lines.indices, id: \.self) { index in
                // A clear box whose bottom edge is the baseline; the text hangs its baseline there.
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: baselines[index])
                    .alignmentGuide(.lastTextBaseline) { $0.height }
                    .overlay(alignment: Alignment(horizontal: .center, vertical: .lastTextBaseline)) {
                        FontPreviewText(face: face, text: lines[index], size: size, alignment: .center)
                            .fixedSize()
                    }
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .frame(height: Monogram.height(for: size), alignment: .top)
        .clipped()
        .accessibilityHidden(true)
    }
}

/// A single-pixel rule between the bands of a tile and between tiles in the ruled grid.
struct Hairline: View {
    var axis: Axis = .horizontal
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let width = 1 / max(displayScale, 1)
        Rectangle()
            .fill(Palette.border)
            .frame(width: axis == .vertical ? width : nil, height: axis == .horizontal ? width : nil)
            .accessibilityHidden(true)
    }
}

/// A small pill tag on a card ("Serif", "Variable", "OFL"), a white wash over the card's pastel.
struct TileChip: View {
    var text: String
    /// A font for the tag, e.g. the category name set in its own style.
    var font: Font? = nil

    var body: some View {
        Text(verbatim: text)
            .font(font ?? .fw(.caption, .medium))
            .lineLimit(1)
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(Palette.onPastel))
            .fixedSize()
    }
}

extension FontFace {
    /// A short tag for an open licence ("OFL", "APACHE"), or nil for vendor and commercial ones.
    var openLicenseTag: String? {
        switch licenseSummary {
        case "SIL OFL": "OFL"
        case "Apache": "Apache"
        case "Ubuntu Font License": "UFL"
        case "GPL": "GPL"
        case "MIT": "MIT"
        case "Creative Commons": "CC"
        case "Public Domain": "PD"
        default: nil
        }
    }
}

/// The tags in a tile's footer: the family's category, then Variable, Color and Web when they
/// apply. Drops tags from the end when the tile is too narrow, rather than truncating them.
struct TileTags: View {
    var category: FontCategory?
    var faces: [FontFace]

    var body: some View {
        let tags = tagList
        ViewThatFits(in: .horizontal) {
            row(tags)
            row(Array(tags.prefix(2)))
            row(Array(tags.prefix(1)))
            Color.clear.frame(width: 0, height: 0)
        }
    }

    private var tagList: [(String, LocalizedStringKey)] {
        var tags: [(String, LocalizedStringKey)] = []
        if let category, category != .other { tags.append((category.displayName, "Category")) }
        // (The category tag, first, is set in its own style: see `row`.)
        if faces.contains(where: \.isVariable) { tags.append((String(localized: "Variable"), "Variable font")) }
        if faces.contains(where: \.isColor) { tags.append((String(localized: "Color"), "Color font")) }
        if faces.contains(where: { $0.format.isWebFont }) { tags.append((String(localized: "Web"), "Web font, preview only")) }
        if let license = faces.lazy.compactMap(\.openLicenseTag).first { tags.append((license, "Open licence")) }
        return tags
    }

    private func row(_ tags: [(String, LocalizedStringKey)]) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(tags.enumerated()), id: \.element.0) { index, tag in
                let isCategory = index == 0 && category != nil && category != .other
                TileChip(text: tag.0, font: isCategory ? .category(category, size: 11.5) : nil).fwHelp(tag.1)
            }
        }
    }
}

/// A font card's surface: its category's pastel, large rounded corners, an ink ring when selected
/// and a slight lift on hover.
struct SpecimenTileSurface: ViewModifier {
    var isSelected: Bool
    var isHovered: Bool
    var fill: Color = Palette.mist
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
        // The hover shadow sits on the background shape only, so the card's content is never
        // rendered offscreen. Hover state lives in `HoverTileSurface`, so only this card redraws.
        content
            .environment(\.cardFill, fill)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                shape.fill(fill)
                    .shadow(color: .black.opacity(isHovered && !isSelected ? 0.08 : 0), radius: 12, y: 6)
            }
            .overlay(shape.strokeBorder(isSelected ? Palette.coral : (isHovered ? Palette.guide.opacity(0.6) : Color.clear), lineWidth: isSelected ? Ink.emphasis + 0.5 : 1.5))
            .scaleEffect(isHovered && !reduceMotion && !isSelected ? 1.006 : 1)
            .animation(reduceMotion ? nil : Motion.reveal, value: isHovered)
            .contentShape(shape)
    }
}

// MARK: - Chips (top of the browser)

/// A pill toggle for the category chips and filter chips: grey when off, black when on, with an
/// optional category dot.
struct ChipButtonStyle: ButtonStyle {
    var isOn: Bool
    var dot: Color? = nil
    /// A font for the label, e.g. a category name set in its own style (`Font.category`).
    var labelFont: Font? = nil

    func makeBody(configuration: Configuration) -> some View {
        ChipBody(configuration: configuration, isOn: isOn, dot: dot, labelFont: labelFont)
    }
}

private struct ChipBody: View {
    var configuration: ButtonStyleConfiguration
    var isOn: Bool
    var dot: Color?
    var labelFont: Font?
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 7) {
            if let dot {
                Circle().fill(isOn ? Palette.onCoral : dot).frame(width: 9, height: 9).accessibilityHidden(true)
            }
            configuration.label
                .font(labelFont ?? .fw(.body, .medium))
                .lineLimit(1)
        }
        .padding(.leading, dot == nil ? 13 : 10)
        .padding(.trailing, 13)
        .frame(height: 30)
        .foregroundStyle(isOn ? Palette.onCoral : Palette.ink)
        .background(Capsule().fill(isOn ? Palette.coral : (configuration.isPressed ? Palette.track : (isHovered ? Palette.hover : Palette.field))))
        .contentShape(Capsule())
        .onHover { isHovered = $0 }
        .fixedSize()
    }
}
