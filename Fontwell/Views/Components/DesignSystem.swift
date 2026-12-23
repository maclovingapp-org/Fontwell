import AppKit
import CoreText
import SwiftUI

// MARK: - Fontwell design system ("Soft")
//
// Owner decision, 11 Nov 2026: Fontwell draws its own interface (no Liquid Glass, no system
// materials) in a soft, card-based look: a light grey window, white and pastel cards with large
// rounded corners, pill-shaped controls, round icon buttons, and a black pill for the one primary
// action. Pastels carry meaning: each font category has its own (serif beige, sans sky, display
// lilac, script pink, mono mint). Type is Geist, with mixed-weight headlines (light + semibold,
// grey second halves) and Fraunces for big numbers and the emphasised word. Dark mode uses
// charcoal with deep, muted versions of the same pastels.
//
// Menus, context menus, alerts, Open/Save panels, tooltips and the window buttons are drawn by
// macOS and keep the system look; everything Fontwell draws uses these tokens. Component names
// (`IndexButtonStyle`, `indexBox`, …) are kept from the previous design so call sites stay put.

// MARK: Colour tokens

extension NSColor {
    /// A colour that switches between Light and Dark (and their high-contrast variants).
    fileprivate static func fontwell(light: NSColor, dark: NSColor, highContrastLight: NSColor? = nil, highContrastDark: NSColor? = nil) -> NSColor {
        NSColor(name: nil) { appearance in
            switch appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
            case .darkAqua: dark
            case .accessibilityHighContrastDarkAqua: highContrastDark ?? dark
            case .accessibilityHighContrastAqua: highContrastLight ?? light
            default: light
            }
        }
    }

    fileprivate convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    fileprivate static func ink(_ alpha: CGFloat, highContrast: CGFloat? = nil) -> NSColor {
        .fontwell(light: NSColor(hex: 0x111111, alpha: alpha), dark: NSColor(hex: 0xF3EFE6, alpha: alpha),
                  highContrastLight: NSColor(hex: 0x000000, alpha: highContrast ?? alpha), highContrastDark: NSColor(hex: 0xFFFFFF, alpha: highContrast ?? alpha))
    }

    // Bands (owner decision, 12 Nov 2026): a neutral grey window and near-black ink, so the only
    // colour in the window is the fonts' bands. Dark Mode is a warm near-black with
    // cream ink. Selection is ink (a black pill), never a colour.

    /// The window background: light grey (near-black at night).
    static let fontwellPaper = NSColor.fontwell(light: NSColor(hex: 0xEFEFED), dark: NSColor(hex: 0x171717))
    /// Panels and the search band: off-white (charcoal at night).
    static let fontwellSurface = NSColor.fontwell(light: NSColor(hex: 0xFAFAF8), dark: NSColor(hex: 0x1F1F1E))
    /// Fields, tracks of pill controls, secondary buttons.
    static let fontwellField = NSColor.fontwell(light: NSColor(hex: 0xE2E2DF), dark: NSColor(hex: 0x2A2A28), highContrastLight: NSColor(hex: 0xD6D6D2), highContrastDark: NSColor(hex: 0x353532))
    /// Text and icons: near-black (cream at night).
    static let fontwellInk = NSColor.ink(1)
    static let fontwellInk2 = NSColor.fontwell(light: NSColor(hex: 0x5F5F5B), dark: NSColor(hex: 0xB8B4AC), highContrastLight: NSColor(hex: 0x3A3A37), highContrastDark: NSColor(hex: 0xDAD6CE))
    static let fontwellInk3 = NSColor.fontwell(light: NSColor(hex: 0x666662), dark: NSColor(hex: 0xA29E97), highContrastLight: NSColor(hex: 0x45453F), highContrastDark: NSColor(hex: 0xCCC8C0))
    static let fontwellRule = NSColor.ink(0.14, highContrast: 0.35)
    /// Text and icons on an ink fill.
    static let fontwellOnInk = NSColor.fontwell(light: NSColor(hex: 0xFAFAF8), dark: NSColor(hex: 0x111111))
    /// Filled controls (primary pills, the on side of switches, segments and checkboxes): ink.
    // Liquid Glass (owner, 21 Nov 2026): filled controls and the prominent action use the
    // system accent colour, with white on it.
    static let fontwellPrimary = NSColor.controlAccentColor
    static let fontwellOnPrimary = NSColor.white
    /// The selected state (current chip, current place, selected collection): an ink pill.
    static let fontwellCoral = NSColor.fontwell(light: NSColor(hex: 0x111111), dark: NSColor(hex: 0xF3EFE6))
    static let fontwellOnCoral = NSColor.fontwell(light: NSColor(hex: 0xFAFAF8), dark: NSColor(hex: 0x111111))
    /// Counts and numbers: ink.
    static let fontwellCoralText = NSColor.ink(1)
    /// Keyboard focus.
    static let fontwellGuide = NSColor.fontwell(light: NSColor(hex: 0x2F6FEB), dark: NSColor(hex: 0x7AA2F7))
    static let fontwellGreen = NSColor.fontwell(light: NSColor(hex: 0x2B7F50), dark: NSColor(hex: 0x6BD49A))
    /// The green mark on an ink pill (the status pill of a font that is on): bright on the
    /// black pill, deep on the cream one at night. At least 4.3:1 against the pill.
    static let fontwellGreenOnInk = NSColor.fontwell(light: NSColor(hex: 0x6BD49A), dark: NSColor(hex: 0x2B7F50), highContrastLight: NSColor(hex: 0x86EDB4), highContrastDark: NSColor(hex: 0x1C6A3E))
    static let fontwellOrange = NSColor.fontwell(light: NSColor(hex: 0xA9550B), dark: NSColor(hex: 0xF0A25A))
    static let fontwellRed = NSColor.fontwell(light: NSColor(hex: 0xB3261E), dark: NSColor(hex: 0xFF9B8F))
    static let fontwellWash = NSColor.ink(0.04, highContrast: 0.08)
    /// Hover: a faint ink wash.
    static let fontwellHover = NSColor.ink(0.07, highContrast: 0.14)
    static let fontwellTrack = NSColor.ink(0.1, highContrast: 0.2)
    static let fontwellChipLine = NSColor.ink(0.55, highContrast: 0.8)
    /// The outline of a status pill that is off: at least 3:1 against every band tone.
    static let fontwellStatusLine = NSColor.ink(0.7, highContrast: 1)
    /// The wash under small pills that sit on a band or card (rgba ink 9%).
    static let fontwellOnPastel = NSColor.ink(0.09, highContrast: 0.18)

    // Named pastels, warmed to sit on cream (and deep, navy-leaning tones at night).
    static let fontwellBeige = NSColor.fontwell(light: NSColor(hex: 0xF1EBD7), dark: NSColor(hex: 0x2A3448))
    static let fontwellSky = NSColor.fontwell(light: NSColor(hex: 0xE9EEF6), dark: NSColor(hex: 0x1F3352))
    static let fontwellLilac = NSColor.fontwell(light: NSColor(hex: 0xEDE9F2), dark: NSColor(hex: 0x3A2950))
    static let fontwellPink = NSColor.fontwell(light: NSColor(hex: 0xF5E9E5), dark: NSColor(hex: 0x432A45))
    static let fontwellMint = NSColor.fontwell(light: NSColor(hex: 0xE8EFE5), dark: NSColor(hex: 0x1E3B37))
    static let fontwellPeach = NSColor.fontwell(light: NSColor(hex: 0xF3E7DD), dark: NSColor(hex: 0x482A38))
    /// The quiet card: cream (no grey; the window is parchment).
    static let fontwellMist = NSColor.fontwell(light: NSColor(hex: 0xFCF9F5), dark: NSColor(hex: 0x141832))

    /// The pastels font cards are drawn in: ten soft colours, none grey (the window is grey).
    /// Each family gets one from its name (`Palette.cardPastel`), so the same font always has the
    /// same colour, and the grid nudges neighbours apart.
    // Light: soft pastels, lightened 30% more (11 Nov 2026). Dark: jewel tones built on the navy, never brown (11 Nov 2026).
    static let fontwellCardPastels: [NSColor] = [
        (0xF3E7DD, 0x482A38), // apricot cream / rose
        (0xE9EEF6, 0x1F3352), // guide blue / blue
        (0xF1EBD7, 0x2A3448), // butter / slate
        (0xEDE9F2, 0x3A2950), // lilac / plum
        (0xE8EFE5, 0x1E3B37), // mint / pine
        (0xF5E9E5, 0x432A45), // baseline coral / berry
        (0xE2EEEC, 0x1C3A45), // aqua / teal
        (0xE9EBE0, 0x33295A), // sage / violet
        (0xF5EBE2, 0x272C55), // peach / indigo
        (0xE8EBF5, 0x2C3160), // periwinkle / periwinkle
    ].map { NSColor.fontwell(light: NSColor(hex: $0.0), dark: NSColor(hex: $0.1)) }

    /// Saturated dots that name each pastel in chips and lists.
    static let fontwellBeigeDot = NSColor.fontwell(light: NSColor(hex: 0xC9AE7E), dark: NSColor(hex: 0xC9B48E))
    static let fontwellSkyDot = NSColor.fontwell(light: NSColor(hex: 0x6FA6CC), dark: NSColor(hex: 0x86B7D6))
    static let fontwellLilacDot = NSColor.fontwell(light: NSColor(hex: 0x9787D4), dark: NSColor(hex: 0xA99AE0))
    static let fontwellPinkDot = NSColor.fontwell(light: NSColor(hex: 0xD4849F), dark: NSColor(hex: 0xD99AB4))
    static let fontwellMintDot = NSColor.fontwell(light: NSColor(hex: 0x78B57F), dark: NSColor(hex: 0x8FCB9A))
    static let fontwellPeachDot = NSColor.fontwell(light: NSColor(hex: 0xD99A66), dark: NSColor(hex: 0xE0AE84))
    static let fontwellMistDot = NSColor.fontwell(light: NSColor(hex: 0x9EA3AB), dark: NSColor(hex: 0x8C9098))

    // Bands (owner decision, 14 Nov 2026): every font band takes one of ten colours, picked
    // from the family's name (`Palette.bandColourIndex`), so the list is never a wall of grey
    // and a font keeps its colour. The colour says nothing about the category. A band that
    // follows another of the same family (Show Every Style) takes the second tone.
    // Ink on every tone passes WCAG AA in Light and Dark (`BandColourTests` measures it).
    // Secondary ink doesn't, so band text is always full ink and hierarchy comes from weight.
    /// (light, light second tone, dark, dark second tone) per band colour: blue, sky, aqua,
    /// mint, olive, yellow, peach, coral, pink, lilac. No grey and no taupe.
    static let fontwellBandColourTones: [(UInt32, UInt32, UInt32, UInt32)] = [
        (0x86A5DE, 0xA6BEE9, 0x2C406C, 0x34497A), // blue
        (0x8FD3F4, 0xB1E0F7, 0x1D4F70, 0x25597C), // sky
        (0x74CFC6, 0x9EDDD7, 0x16564F, 0x1E625A), // aqua
        (0x98DDB0, 0xB7E7C8, 0x1F5F3F, 0x286B49), // mint
        (0x8FA872, 0xA9BE90, 0x3F5C30, 0x4A6939), // olive
        (0xFFD15C, 0xFFE08F, 0x6B5414, 0x78601C), // yellow
        (0xF2B98E, 0xF6CDAC, 0x6A3A1E, 0x764426), // peach
        (0xF59A86, 0xF8B9AA, 0x752F22, 0x82392B), // coral
        (0xF7BCE9, 0xFAD3F0, 0x5A2C51, 0x66345C), // pink
        (0xBDA9EE, 0xD0C2F3, 0x44336F, 0x4F3D7D), // lilac
    ]

    /// One of the ten band colours (`index` wraps), or its second tone.
    static func fontwellBandColour(_ index: Int, alternate: Bool) -> NSColor {
        let count = fontwellBandColourTones.count
        let tones = fontwellBandColourTones[((index % count) + count) % count]
        return .fontwell(light: NSColor(hex: alternate ? tones.1 : tones.0), dark: NSColor(hex: alternate ? tones.3 : tones.2))
    }

    // Category colours: only for charts of the library's make-up (the Overview) and the colour
    // well's swatches. Bands no longer use them.
    /// (light, light second tone, dark, dark second tone) per category.
    private static let bandTones: [FontCategory: (UInt32, UInt32, UInt32, UInt32)] = [
        .sansSerif: (0x86A5DE, 0xA6BEE9, 0x2C406C, 0x34497A),
        .serif: (0x8FA872, 0xA9BE90, 0x3F5C30, 0x4A6939),
        .display: (0xFFD15C, 0xFFE08F, 0x6B5414, 0x78601C),
        .script: (0xF7BCE9, 0xFAD3F0, 0x5A2C51, 0x66345C),
        .monospace: (0xC4B8B3, 0xD6CDC9, 0x4B403C, 0x574B46),
        .slabSerif: (0xF2B98E, 0xF6CDAC, 0x6A3A1E, 0x764426),
    ]
    private static let otherBandTones: (UInt32, UInt32, UInt32, UInt32) = (0xD2D2CD, 0xE0E0DC, 0x34353A, 0x3E3F45)

    static func fontwellBand(_ category: FontCategory?, alternate: Bool) -> NSColor {
        let tones = category.flatMap { bandTones[$0] } ?? otherBandTones
        return .fontwell(light: NSColor(hex: alternate ? tones.1 : tones.0), dark: NSColor(hex: alternate ? tones.3 : tones.2))
    }
}

// MARK: Type

/// Inter Tight (interface), Geist Mono (codes) and Fraunces, loaded straight from the app bundle.
/// They are never registered with macOS (not even for this process), so they never appear in
/// Fontwell's own catalog and never clash with copies the user activates.
enum FontwellType {
    enum Face: String, CaseIterable {
        // Interface text: Inter Tight (variable), one face per weight (owner decision, 12 Nov 2026).
        case light = "InterTight-Light", regular = "InterTight-Regular", medium = "InterTight-Medium", semibold = "InterTight-SemiBold", bold = "InterTight-Bold"
        case monoRegular = "GeistMono-Regular", monoMedium = "GeistMono-Medium", monoSemibold = "GeistMono-SemiBold", monoBold = "GeistMono-Bold"
        case serifText = "Fraunces9pt-Regular", serifTextItalic = "Fraunces9pt-Italic"
        case serifDisplay = "Fraunces72pt-Regular", serifDisplayItalic = "Fraunces72pt-Italic"
        case serifDisplayLight = "Fraunces72pt-Light", serifDisplayLightItalic = "Fraunces72pt-LightItalic"
        // Examples of each font category, for category names set in their own style.
        case categoryDisplay = "BricolageGrotesque-Variable", categoryScript = "Caveat-Variable"
        case categorySlab = "ZillaSlab-Bold", categoryBlackletter = "UnifrakturMaguntia-Book"

        /// The file in the bundle (the Inter Tight weights all come from one variable file).
        var fileName: String {
            switch self {
            case .light, .regular, .medium, .semibold, .bold: "InterTight-Variable"
            default: rawValue
            }
        }

        /// Variation-axis settings for the variable faces (tag → value).
        var variations: [UInt32: CGFloat] {
            switch self {
            case .light: [0x7767_6874: 300] // wght
            case .regular: [0x7767_6874: 400]
            case .medium: [0x7767_6874: 500]
            case .semibold: [0x7767_6874: 600]
            case .bold: [0x7767_6874: 700]
            case .categoryDisplay: [0x7767_6874: 780, 0x6F70_737A: 36] // wght, opsz
            case .categoryScript: [0x7767_6874: 620] // wght
            default: [:]
            }
        }
    }

    /// The interface sizes: 11, 13, 15 and 22 pt, plus display sizes for headlines and numbers.
    enum Size: CGFloat {
        case caption = 11, small = 12, body = 13, title3 = 15, headline = 18, title = 22, display = 30, hero = 40
    }

    enum Weight {
        case light, regular, medium, semibold, bold
    }

    /// Core Text descriptors are immutable and thread-safe, so sharing them is safe.
    nonisolated(unsafe) private static let descriptors: [Face: CTFontDescriptor] = {
        var result: [Face: CTFontDescriptor] = [:]
        for face in Face.allCases {
            guard let url = Bundle.main.url(forResource: face.fileName, withExtension: "ttf"),
                  let list = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
                  let descriptor = list.first else { continue }
            result[face] = descriptor
        }
        return result
    }()

    static func face(_ weight: Weight, mono: Bool) -> Face {
        switch (weight, mono) {
        case (.light, false): .light
        case (.regular, false): .regular
        case (.medium, false): .medium
        case (.semibold, false): .semibold
        case (.bold, false): .bold
        case (.light, true), (.regular, true): .monoRegular
        case (.medium, true): .monoMedium
        case (.semibold, true): .monoSemibold
        case (.bold, true): .monoBold
        }
    }

    /// Interface fonts are made once per face and size: cards ask for them on every redraw.
    /// A face and size, hashed directly (a formatted string key cost an allocation per call).
    private struct FontKey: Hashable {
        var face: Face
        var size: CGFloat
    }

    nonisolated(unsafe) private static var madeFonts: [FontKey: CTFont] = [:]
    private static let madeFontsLock = NSLock()

    static func ctFont(_ face: Face, size: CGFloat) -> CTFont {
        let key = FontKey(face: face, size: size)
        madeFontsLock.lock()
        if let cached = madeFonts[key] {
            madeFontsLock.unlock()
            return cached
        }
        madeFontsLock.unlock()
        let font = makeCTFont(face, size: size)
        madeFontsLock.lock()
        madeFonts[key] = font
        madeFontsLock.unlock()
        return font
    }

    private static func makeCTFont(_ face: Face, size: CGFloat) -> CTFont {
        // Liquid Glass (owner, 21 Nov 2026): interface text is the system font, SF.
        let systemWeight: NSFont.Weight? = switch face {
        case .light: .light
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        default: nil
        }
        if let systemWeight { return NSFont.systemFont(ofSize: size, weight: systemWeight) as CTFont }
        if var descriptor = descriptors[face] {
            for (tag, value) in face.variations {
                descriptor = CTFontDescriptorCreateCopyWithVariation(descriptor, tag as CFNumber, value)
            }
            return CTFontCreateWithFontDescriptor(descriptor, size, nil)
        }
        // Fallback if the bundle is damaged: the system font, so text still shows.
        if face.rawValue.hasPrefix("Fraunces") {
            return NSFont(descriptor: NSFont.systemFont(ofSize: size).fontDescriptor.withDesign(.serif) ?? NSFont.systemFont(ofSize: size).fontDescriptor, size: size) as CTFont? ?? NSFont.systemFont(ofSize: size) as CTFont
        }
        let isMono = face.rawValue.hasPrefix("GeistMono")
        let weight: NSFont.Weight = switch face {
        case .light: .light
        case .medium, .monoMedium: .medium
        case .semibold, .monoSemibold: .semibold
        case .bold, .monoBold: .bold
        default: .regular
        }
        return (isMono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)) as CTFont
    }

    static func nsFont(_ size: Size, _ weight: Weight = .regular, mono: Bool = false) -> NSFont {
        ctFont(face(weight, mono: mono), size: size.rawValue) as NSFont
    }

    /// The Fraunces face for a size: the text cut up to 20 pt, the display cut above.
    static func serifFace(size: CGFloat, italic: Bool, light: Bool) -> Face {
        if size <= 20 { return italic ? .serifTextItalic : .serifText }
        switch (italic, light) {
        case (false, false): return .serifDisplay
        case (true, false): return .serifDisplayItalic
        case (false, true): return .serifDisplayLight
        case (true, true): return .serifDisplayLightItalic
        }
    }
}

extension Font {
    /// Interface text in Inter Tight: `.font(.fw(.body, .medium))`.
    static func fw(_ size: FontwellType.Size = .body, _ weight: FontwellType.Weight = .regular) -> Font {
        Font(FontwellType.ctFont(FontwellType.face(weight, mono: false), size: size.rawValue))
    }

    /// Interface text at any size (big numbers, band titles): `.font(.fw(size: 128))`.
    static func fw(size: CGFloat, _ weight: FontwellType.Weight = .regular) -> Font {
        Font(FontwellType.ctFont(FontwellType.face(weight, mono: false), size: size))
    }

    /// Small labels, in the interface face.
    static func fwMono(_ size: FontwellType.Size = .caption, _ weight: FontwellType.Weight = .medium) -> Font {
        Font(FontwellType.ctFont(FontwellType.face(weight, mono: false), size: size.rawValue))
    }

    /// Code-like values in Geist Mono: shortcuts, versions, glyph codes.
    static func fwCode(_ size: FontwellType.Size = .caption, _ weight: FontwellType.Weight = .medium) -> Font {
        Font(FontwellType.ctFont(FontwellType.face(weight, mono: true), size: size.rawValue))
    }

    /// A category's name set in an example of that category: sans in Geist, serif in Fraunces,
    /// display in Bricolage Grotesque, script in Caveat, mono in Geist Mono, slab in Zilla Slab,
    /// blackletter in UnifrakturMaguntia. Others (symbol, other) stay in Geist, since a symbol font
    /// would make the name unreadable.
    static func category(_ category: FontCategory?, size: CGFloat = 13) -> Font {
        switch category {
        case .serif: Font(FontwellType.ctFont(FontwellType.serifFace(size: size + 1, italic: false, light: false), size: size + 1))
        case .display: Font(FontwellType.ctFont(.categoryDisplay, size: size + 0.5))
        case .script: Font(FontwellType.ctFont(.categoryScript, size: size * 1.4))
        case .monospace: Font(FontwellType.ctFont(.monoMedium, size: size - 0.5))
        case .slabSerif: Font(FontwellType.ctFont(.categorySlab, size: size + 1))
        case .blackletter: Font(FontwellType.ctFont(.categoryBlackletter, size: size * 1.25))
        default: Font(FontwellType.ctFont(.medium, size: size))
        }
    }

    /// Fraunces, for big numbers and the emphasised word of a headline.
    static func fwSerif(_ size: CGFloat, italic: Bool = false, light: Bool = false) -> Font {
        Font(FontwellType.ctFont(FontwellType.serifFace(size: size, italic: italic, light: light), size: size))
    }
}

// MARK: Metrics

enum Ink {
    /// Hairline borders on cards and fields.
    static let outline: CGFloat = 1
    /// Focus rings and the selected card's ring.
    static let emphasis: CGFloat = 2
    /// Corner radius of panels, boxes and fields that aren't pills.
    static let radius: CGFloat = 16
    /// Corner radius of small blocks (key hints, glyph cells).
    static let blockRadius: CGFloat = 8
    /// Corner radius of cards (font cards, page cards).
    static let cardRadius: CGFloat = 24
    static let shadowOffset: CGFloat = 0
    static let controlHeight: CGFloat = 32
    static let barControlHeight: CGFloat = 40
}

// MARK: - Labels

/// A small section heading ("Styles", "Your library"): Geist 12 pt medium in secondary ink.
struct IndexLabel: View {
    var text: LocalizedStringKey
    var color: Color = Palette.ink2

    init(_ text: LocalizedStringKey, color: Color = Palette.ink2) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(.fw(.small, .medium))
            .foregroundStyle(color)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Buttons

/// Fontwell's buttons.
/// - `.primary`: a black pill (white in Dark Mode). One per screen at most.
/// - `.secondary`: a light grey pill. The default for every button.
/// - `.quiet`: an underlined text link for minor actions.
/// - `.destructive`: a grey pill with red text.
/// - `.arrow`: a full-width rounded row with a leading arrow, for a short list of next steps.
struct IndexButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, quiet, destructive, arrow }
    var kind: Kind = .secondary
    var height: CGFloat = Ink.controlHeight

    func makeBody(configuration: Configuration) -> some View {
        IndexButtonBody(configuration: configuration, kind: kind, height: height)
    }
}

private struct IndexButtonBody: View {
    var configuration: ButtonStyleConfiguration
    var kind: IndexButtonStyle.Kind
    var height: CGFloat
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @State private var isHovered = false

    var body: some View {
        let pressed = configuration.isPressed
        let focusRing = Capsule().strokeBorder(isFocused ? Palette.guide : Color.clear, lineWidth: 3).padding(-3)
        switch kind {
        case .quiet:
            configuration.label
                .font(.fw(.body, .medium))
                .underline(true, color: isHovered ? Palette.ink : Palette.chipLine)
                .foregroundStyle(Palette.ink)
                .opacity(isEnabled ? (pressed ? 0.6 : 1) : 0.35)
                .contentShape(Rectangle())
                .onHover { isHovered = $0 }
        case .primary:
            configuration.label
                .font(.fw(.body, .semibold))
                .lineLimit(1)
                .padding(.horizontal, 18)
                .frame(minHeight: height)
                .foregroundStyle(Palette.onPrimary)
                .background(Capsule().fill(Palette.primary.opacity(pressed ? 0.75 : (isHovered && isEnabled ? 0.86 : 1))))
                .overlay(focusRing)
                .opacity(isEnabled ? 1 : 0.3)
                .contentShape(Capsule())
                .onHover { isHovered = $0 }
        case .secondary, .destructive:
            configuration.label
                .font(.fw(.body, .medium))
                .lineLimit(1)
                .padding(.horizontal, 16)
                .frame(minHeight: height)
                .foregroundStyle(kind == .destructive ? Palette.critical : Palette.ink)
                .background(Capsule().fill(pressed ? Palette.track : (isHovered && isEnabled ? Palette.hover : Palette.field)))
                .overlay(focusRing)
                .opacity(isEnabled ? 1 : 0.35)
                .contentShape(Capsule())
                .onHover { isHovered = $0 }
        case .arrow:
            HStack(spacing: 10) {
                configuration.label
                    .font(.fw(.body, .medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                IndexGlyph("arrow.up.right", size: 13)
                    .padding(7)
                    .background(Circle().fill(Palette.primary))
                    .foregroundStyle(Palette.onPrimary)
            }
            .padding(.leading, 16)
            .padding(.trailing, 5)
            .frame(minHeight: height + 6)
            .foregroundStyle(Palette.ink)
            .background(Capsule().fill(pressed ? Palette.track : (isHovered && isEnabled ? Palette.hover : Palette.field)))
            .overlay(focusRing)
            .opacity(isEnabled ? 1 : 0.35)
            .contentShape(Capsule())
            .onHover { isHovered = $0 }
        }
    }
}

/// A keyboard shortcut in a small rounded block ("⌘R", "Esc").
struct KeyHint: View {
    var keys: String

    init(_ keys: String) { self.keys = keys }

    var body: some View {
        Text(verbatim: keys)
            .font(.fw(.caption, .medium))
            .foregroundStyle(Palette.ink2)
            .padding(.horizontal, 7)
            .frame(minHeight: 20)
            .background(Capsule().fill(Palette.field))
            .accessibilityHidden(true)
    }
}

/// A round icon button. `isOn` fills it black.
struct IndexIconButtonStyle: ButtonStyle {
    var isOn = false
    var size: CGFloat = Ink.barControlHeight

    func makeBody(configuration: Configuration) -> some View {
        IndexIconButtonBody(configuration: configuration, isOn: isOn, size: size)
    }
}

private struct IndexIconButtonBody: View {
    var configuration: ButtonStyleConfiguration
    var isOn: Bool
    var size: CGFloat
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .glyphSize(max(13, size * 0.42))
            .frame(minWidth: size, minHeight: size)
            .foregroundStyle(isOn ? Palette.onPrimary : Palette.ink)
            .background(Capsule().fill(isOn ? Palette.primary : (configuration.isPressed ? Palette.track : (isHovered && isEnabled ? Palette.hover : Palette.field))))
            .opacity(isEnabled ? 1 : 0.35)
            .contentShape(Capsule())
            .onHover { isHovered = $0 }
    }
}

// MARK: - Toggles

/// Fontwell's switch (owner, 12 Nov 2026): a 34 × 20 pill. Off: an outlined paper track with
/// an ink knob on the left. On: a solid ink track with a paper knob on the right. Space toggles
/// it when focused; VoiceOver reads it as a switch.
/// Native switches (owner, 21 Nov 2026): the system's switch, in the accent colour.
struct IndexSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration).toggleStyle(.switch).controlSize(.small)
    }
}

/// The switch alone, for places that draw their own label.
struct FWSwitchTrack: View {
    var isOn: Bool

    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule().fill(isOn ? Palette.ink : Palette.surface)
            Capsule().strokeBorder(isOn ? Color.clear : Palette.ink.opacity(0.55), lineWidth: 1.5)
            Circle()
                .fill(isOn ? Palette.surface : Palette.ink)
                .frame(width: isOn ? 14 : 12, height: isOn ? 14 : 12)
                .padding(isOn ? 3 : 4)
        }
        .frame(width: 34, height: 20)
    }
}

private struct IndexSwitchBody: View {
    var configuration: ToggleStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 10) {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
            FWSwitchTrack(isOn: configuration.isOn)
                .overlay(Capsule().strokeBorder(isFocused ? Palette.guide : .clear, lineWidth: 2).padding(-3))
                .contentShape(Capsule())
                .onTapGesture { flip() }
                // Focusable with Tab when keyboard navigation is on, never by a click.
                .focusable(interactions: .activate)
                .focusEffectDisabled()
                .focused($isFocused)
                .onKeyPress(.space) { flip(); return .handled }
        }
        .opacity(isEnabled ? 1 : 0.35)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? Text("On") : Text("Off"))
        .accessibilityAction { configuration.isOn.toggle() }
    }

    private func flip() {
        guard isEnabled else { return }
        withAnimation(Motion.gated(Motion.toggle, reduceMotion: reduceMotion)) { configuration.isOn.toggle() }
    }
}

/// A checkbox: a rounded square, black with a white tick when on. The label follows it.
/// Native check boxes (owner, 21 Nov 2026).
struct IndexCheckboxStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration).toggleStyle(.checkbox)
    }
}

private struct IndexCheckboxBody: View {
    var configuration: ToggleStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                let box = RoundedRectangle(cornerRadius: 5, style: .continuous)
                ZStack {
                    box.fill(configuration.isOn ? Palette.primary : Palette.surface)
                    if configuration.isOn {
                        IndexGlyph("checkmark", size: 11)
                            .foregroundStyle(Palette.onPrimary)
                    }
                }
                .frame(width: 17, height: 17)
                .overlay(box.strokeBorder(configuration.isOn ? Color.clear : Palette.chipLine, lineWidth: 1.5))
                .alignmentGuide(.firstTextBaseline) { $0.height * 0.78 }
                configuration.label
                    .foregroundStyle(Palette.ink)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.35)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? Text("On") : Text("Off"))
    }
}

// MARK: - Segmented control

/// A segmented control: options in a grey pill track, the chosen one in a black pill.
/// A native segmented control (owner, 21 Nov 2026).
struct IndexSegmented<Value: Hashable>: View {
    @Binding var selection: Value
    var options: [(value: Value, title: LocalizedStringKey)]
    var height: CGFloat = 28

    var body: some View {
        Picker(selection: $selection) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                Text(option.title).tag(option.value)
            }
        } label: {
            EmptyView()
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

// MARK: - Slider

/// Fontwell's slider (owner, 12 Nov 2026): a 3 pt ink rail filled up to a round paper knob with
/// an ink outline, and the value in a small pill beside it when `valueLabel` is given. Arrow
/// keys and VoiceOver step it.
/// A native slider (owner, 21 Nov 2026), with its value beside it.
struct IndexSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var step: Double = 1
    var width: CGFloat? = nil
    var valueLabel: ((Double) -> String)? = nil

    var body: some View {
        HStack(spacing: 10) {
            Slider(value: $value, in: range, step: step)
                .controlSize(.small)
                .frame(width: width)
                .accessibilityValue(Text(verbatim: valueLabel?(value) ?? value.formatted(.number.precision(.fractionLength(0)))))
            if let valueLabel {
                Text(verbatim: valueLabel(value))
                    .font(.fw(.small, .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .accessibilityHidden(true)
            }
        }
    }
}

// MARK: - Fields and panels

extension View {
    /// A pill text field: `TextField(...).textFieldStyle(.plain).indexField()`.
    func indexField(isFocused: Bool = false, height: CGFloat = Ink.controlHeight) -> some View {
        modifier(IndexFieldModifier(isFocused: isFocused, height: height))
    }

    /// Fontwell's text field look: a paper pill with a hairline, an ink outline when focused.
    func fwField(isFocused: Bool = false, height: CGFloat = Ink.controlHeight) -> some View {
        modifier(IndexFieldModifier(isFocused: isFocused, height: height))
    }

    /// A floating panel (filters, activity, toasts, the collections card): a white card with
    /// large corners and a soft shadow.
    func indexPanel(radius: CGFloat = Ink.cardRadius, shadow: Bool = true) -> some View {
        modifier(IndexPanelModifier(radius: radius, shadow: shadow))
    }

    /// A card inside a page: a rounded fill (white unless given a pastel). The outline colour is
    /// kept for call sites from the previous design; cards are borderless.
    func indexBox(radius: CGFloat = Ink.radius, outline: Color = .clear, fill: Color = Palette.surface) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(shape.fill(fill))
    }
}

/// A field drawn like a native macOS text field (owner, 21 Nov 2026): the system's text
/// background, a hairline and the accent focus ring.
struct IndexFieldModifier: ViewModifier {
    var isFocused: Bool
    var height: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        content
            .font(.fw(.body))
            .padding(.horizontal, 9)
            .frame(minHeight: height)
            .background(shape.fill(Color(nsColor: .textBackgroundColor)))
            .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
            .overlay(shape.strokeBorder(Color.accentColor.opacity(isFocused ? 0.55 : 0), lineWidth: 3).padding(-2))
    }
}

struct IndexPanelModifier: ViewModifier {
    var radius: CGFloat
    var shadow: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        // The shadow sits on the background shape only. On the whole view, SwiftUI also draws it
        // under everything inside the panel (each chip, label and button gets its own shadow).
        // Liquid Glass panels (owner, 21 Nov 2026): filters, activity, toasts and drag images
        // float on regular glass, which draws its own depth (no extra shadow or outline).
        content
            .glassEffect(.regular, in: shape)
    }
}

// MARK: - Fact table

/// Facts as label | value rows with thin rules, like a nutrition table.
struct FactTable: View {
    var rows: [(label: LocalizedStringKey, value: String)]
    var labelWidth: CGFloat = 120

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(row.label)
                        .font(.fw(.body))
                        .foregroundStyle(Palette.ink2)
                        .frame(width: labelWidth, alignment: .leading)
                    Text(verbatim: row.value.isEmpty ? "—" : row.value)
                        .font(.fw(.body, .medium))
                        .foregroundStyle(Palette.ink)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 8)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                if index < rows.count - 1 {
                    Rectangle().fill(Palette.border).frame(height: 1).accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .indexBox(radius: Ink.radius + 4)
    }
}

// MARK: - Root

extension View {
    /// Applied at the root of every Fontwell window: Geist as the default text font, ink as the
    /// tint, Fontwell's buttons as the default button style.
    func fontwellDesign() -> some View {
        self
            .font(.fw(.body))
            .foregroundStyle(Palette.ink)
            .tint(Palette.ink)
            .buttonStyle(IndexButtonStyle())
            .toggleStyle(IndexSwitchStyle())
            .progressViewStyle(FWProgressStyle())
            // Lists that nest rows (the collections card) set `.automatic` again to keep the native outline.
            .disclosureGroupStyle(IndexDisclosureStyle())
    }
}

// MARK: - Disclosure

/// A disclosure group outside lists: a chevron and the label, content indented below.
struct IndexDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                Motion.withGated(Motion.reveal) { configuration.isExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    IndexGlyph(configuration.isExpanded ? "chevron.down" : "chevron.right", size: 11)
                    configuration.label
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(configuration.isExpanded ? Text("Expanded") : Text("Collapsed"))
            if configuration.isExpanded {
                configuration.content
                    .padding(.leading, 17)
            }
        }
    }
}

// MARK: - Tight display text

extension Text {
    /// Large display text with tight letter spacing. Negative kerning after the last letter pulls
    /// it past the text's own edge, where it gets clipped, so the last letter keeps its full width.
    static func tight(_ string: String, kerning: CGFloat) -> Text {
        guard let last = string.last else { return Text(verbatim: "") }
        return Text(verbatim: String(string.dropLast())).kerning(kerning) + Text(verbatim: String(last))
    }
}
