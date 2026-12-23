import CoreText
import Foundation

/// The parsed contents of one font file.
struct FileInspection: Sendable {
    var format: FontFormat
    var faces: [InspectedFace]
    var issue: FontFileIssue?
}

/// One face extracted from a file, with lean catalog fields and long-form details.
struct InspectedFace: Sendable {
    var faceIndex: Int
    var postScriptName: String
    var familyName: String
    var styleName: String
    var fullName: String
    var version: String?
    var designer: String?
    var manufacturer: String?
    var licenseSummary: String?
    var category: FontCategory
    var weightClass: Int
    var widthClass: Int
    var slant: Double
    var isItalic: Bool
    var isMonospaced: Bool
    var isVariable: Bool
    var isColor: Bool
    var axes: [VariationAxis]
    var glyphCount: Int
    var xHeightRatio: Double?
    var scripts: [String]
    var languages: [String]
    var featureTags: [String]
    var isIconFont: Bool
    var details: FontFaceDetails
}

/// Extracts metadata from font files with Core Text. All work is synchronous and safe to call
/// from background tasks; it never registers the font and never throws for malformed input —
/// failures become `FontFileIssue`s.
enum FontInspector {
    /// Hidden system UI faces (their PostScript names begin with a dot) are not user-facing.
    static func isHiddenSystemFace(_ postScriptName: String, familyName: String = "") -> Bool {
        postScriptName.hasPrefix(".") || familyName.hasPrefix(".") || postScriptName == "LastResort"
    }

    static func inspect(url: URL, includeHidden: Bool = false) -> FileInspection {
        let container = SFNTContainer.detect(fileAt: url)
        let ext = url.pathExtension.lowercased()
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            return FileInspection(format: format(for: container, ext: ext, ctFormat: nil), faces: [], issue: FileManager.default.fileExists(atPath: url.path) ? .permissionDenied : .missing)
        }
        let descriptors = autoreleasepool { CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] } ?? []
        guard !descriptors.isEmpty else {
            let issue: FontFileIssue = (container == .unknown && !["dfont", "pfb", "pfa", "lwfn", "suit"].contains(ext)) ? .unreadable : .unsupportedFormat
            return FileInspection(format: format(for: container, ext: ext, ctFormat: nil), faces: [], issue: issue)
        }
        let firstFormat = CTFontDescriptorCopyAttribute(descriptors[0], kCTFontFormatAttribute) as? Int
        let fileFormat = format(for: container, ext: ext, ctFormat: firstFormat)
        var faces: [InspectedFace] = []
        faces.reserveCapacity(descriptors.count)
        for (index, descriptor) in descriptors.enumerated() {
            if let face = autoreleasepool(invoking: { inspectFace(descriptor, index: index, fileFormat: fileFormat, includeHidden: includeHidden) }) {
                faces.append(face)
            }
        }
        if faces.isEmpty {
            // Only hidden faces: not an error, just nothing user-facing.
            return FileInspection(format: fileFormat, faces: [], issue: includeHidden ? .noFaces : nil)
        }
        return FileInspection(format: fileFormat, faces: faces, issue: nil)
    }

    static func format(for container: SFNTContainer, ext: String, ctFormat: Int?) -> FontFormat {
        switch container {
        case .woff: return .woff
        case .woff2: return .woff2
        case .collection: return .collection
        case .openTypeCFF: return .openTypeCFF
        case .trueType, .appleTrueType:
            return ext == "otf" ? .openTypeTrueType : .trueType
        case .unknown:
            if ext == "dfont" || ext == "suit" { return .dfont }
            if ["pfb", "pfa", "lwfn"].contains(ext) { return .type1 }
            switch ctFormat {
            case 1: return .openTypeCFF
            case 2: return .openTypeTrueType
            case 3: return .trueType
            case 4: return .type1
            case 5: return .bitmap
            default: return .unknown
            }
        }
    }

    private static func name(_ font: CTFont, _ key: CFString) -> String? {
        guard let value = CTFontCopyName(font, key) as String? else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func table(_ font: CTFont, _ tag: String) -> Data? {
        let scalars = Array(tag.utf8)
        guard scalars.count == 4 else { return nil }
        let code = UInt32(scalars[0]) << 24 | UInt32(scalars[1]) << 16 | UInt32(scalars[2]) << 8 | UInt32(scalars[3])
        return CTFontCopyTable(font, CTFontTableTag(code), []) as Data?
    }

    private static func inspectFace(_ descriptor: CTFontDescriptor, index: Int, fileFormat: FontFormat, includeHidden: Bool) -> InspectedFace? {
        let font = CTFontCreateWithFontDescriptor(descriptor, 24, nil)
        let postScriptName = CTFontCopyPostScriptName(font) as String
        let familyName = (CTFontCopyFamilyName(font) as String).trimmingCharacters(in: .whitespaces)
        if !includeHidden, isHiddenSystemFace(postScriptName, familyName: familyName) { return nil }
        let styleName = name(font, kCTFontStyleNameKey) ?? "Regular"
        let fullName = (CTFontCopyFullName(font) as String)

        let traits = CTFontCopyTraits(font) as? [CFString: Any] ?? [:]
        let ctWeight = (traits[kCTFontWeightTrait] as? NSNumber)?.doubleValue ?? 0
        let ctWidth = (traits[kCTFontWidthTrait] as? NSNumber)?.doubleValue ?? 0
        let slant = (traits[kCTFontSlantTrait] as? NSNumber)?.doubleValue ?? 0
        let symbolic = CTFontGetSymbolicTraits(font)

        let os2 = OS2Info.parse(table(font, "OS/2"))
        let axes = variationAxes(font)
        let isVariable = !axes.isEmpty
        var weightClass = os2?.weightClass ?? weightClass(fromCoreText: ctWeight)
        // Named instances of variable fonts share one OS/2 table; use the instance's wght value.
        if isVariable, let axis = axes.first(where: { $0.tag == "wght" }), (1...1000).contains(axis.maxValue) {
            let variation = CTFontDescriptorCopyAttribute(descriptor, kCTFontVariationAttribute) as? [NSNumber: NSNumber]
            let wght = variation?[NSNumber(value: axis.identifier)]?.doubleValue ?? axis.defaultValue
            weightClass = Int(wght.rounded())
        }
        if weightClass < 1 || weightClass > 1000 { weightClass = Self.weightClass(fromCoreText: ctWeight) }
        let widthClass = (os2.map { (1...9).contains($0.widthClass) ? $0.widthClass : nil } ?? nil) ?? widthClass(fromCoreText: ctWidth)

        let isItalic = symbolic.contains(.traitItalic) || slant != 0 || styleName.localizedCaseInsensitiveContains("italic") || styleName.localizedCaseInsensitiveContains("oblique")
        let postTable = table(font, "post")
        let isFixedPitch = postTable.flatMap { BinaryReader($0).u32(12) }.map { $0 != 0 } ?? false
        let isMonospaced = symbolic.contains(.traitMonoSpace) || isFixedPitch || (os2?.panose[safe: 3] == 9 && os2?.panose[safe: 0] == 2)
        let availableTables = Set(tableTags(font))
        let isColor = symbolic.contains(.traitColorGlyphs) || !availableTables.isDisjoint(with: ["COLR", "sbix", "CBDT", "SVG "])

        let size = CTFontGetSize(font)
        let xHeight = CTFontGetXHeight(font)
        let capHeight = CTFontGetCapHeight(font)
        let xHeightRatio: Double? = (size > 0 && xHeight > 0) ? Double(xHeight / size) : nil

        let characterSet = CTFontCopyCharacterSet(font) as CharacterSet
        let scripts = ScriptCoverage.scripts(in: characterSet)
        let languages = (CTFontCopySupportedLanguages(font) as? [String]) ?? []
        let features = Array(Set(OpenTypeLayout.featureTags(in: table(font, "GSUB")) + OpenTypeLayout.featureTags(in: table(font, "GPOS")))).sorted()

        let licenseText = name(font, kCTFontLicenseNameKey)
        let licenseURL = name(font, kCTFontLicenseURLNameKey)
        let glyphCount = CTFontGetGlyphCount(font)
        let isIcon = IconHeuristics.isIconFont(familyName: familyName, characterSet: characterSet, scripts: scripts)

        let category = FontClassifier.classify(
            familyName: familyName,
            styleName: styleName,
            symbolic: symbolic,
            os2: os2,
            isMonospaced: isMonospaced,
            scripts: scripts,
            isIcon: isIcon
        )

        let details = FontFaceDetails(
            uniqueName: name(font, kCTFontUniqueNameKey),
            copyright: name(font, kCTFontCopyrightNameKey),
            trademark: name(font, kCTFontTrademarkNameKey),
            licenseText: licenseText,
            licenseURL: licenseURL,
            vendorURL: name(font, kCTFontVendorURLNameKey),
            designerURL: name(font, kCTFontDesignerURLNameKey),
            descriptionText: name(font, kCTFontDescriptionNameKey),
            sampleText: name(font, kCTFontSampleTextNameKey),
            vendorID: os2?.vendorID,
            embedding: os2?.embeddingDescription,
            panose: os2.map { $0.panose.map(String.init).joined(separator: " ") },
            unitsPerEm: Int(CTFontGetUnitsPerEm(font)),
            ascender: Double(CTFontGetAscent(font) / size),
            descender: Double(CTFontGetDescent(font) / size),
            capHeight: capHeight > 0 ? Double(capHeight / size) : nil,
            xHeight: xHeightRatio
        )

        return InspectedFace(
            faceIndex: index,
            postScriptName: postScriptName,
            familyName: familyName.isEmpty ? postScriptName : familyName,
            styleName: styleName,
            fullName: fullName,
            version: name(font, kCTFontVersionNameKey).map(cleanVersion),
            designer: name(font, kCTFontDesignerNameKey),
            manufacturer: name(font, kCTFontManufacturerNameKey),
            licenseSummary: LicenseClassifier.summary(licenseText: licenseText, licenseURL: licenseURL),
            category: category,
            weightClass: weightClass,
            widthClass: widthClass,
            slant: slant,
            isItalic: isItalic,
            isMonospaced: isMonospaced,
            isVariable: isVariable,
            isColor: isColor,
            axes: axes,
            glyphCount: glyphCount,
            xHeightRatio: xHeightRatio,
            scripts: scripts,
            languages: languages,
            featureTags: features,
            isIconFont: isIcon,
            details: details
        )
    }

    /// `CTFontCopyAvailableTables` returns a CFArray whose values are raw `CTFontTableTag`
    /// integers, not objects, so it must not be bridged to a Swift array.
    static func tableTags(_ font: CTFont) -> [String] {
        guard let array = CTFontCopyAvailableTables(font, []) else { return [] }
        var tags: [String] = []
        for index in 0..<CFArrayGetCount(array) {
            let raw = UInt(bitPattern: CFArrayGetValueAtIndex(array, index))
            tags.append(tagString(UInt32(truncatingIfNeeded: raw)))
        }
        return tags
    }

    static func tagString(_ value: UInt32) -> String {
        let bytes = [UInt8(value >> 24 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
        return String(bytes: bytes, encoding: .ascii) ?? "????"
    }

    static func variationAxes(_ font: CTFont) -> [VariationAxis] {
        guard let raw = CTFontCopyVariationAxes(font) as? [[CFString: Any]] else { return [] }
        return raw.compactMap { axis in
            guard let identifier = (axis[kCTFontVariationAxisIdentifierKey] as? NSNumber)?.uint32Value,
                  let minValue = (axis[kCTFontVariationAxisMinimumValueKey] as? NSNumber)?.doubleValue,
                  let maxValue = (axis[kCTFontVariationAxisMaximumValueKey] as? NSNumber)?.doubleValue,
                  let defaultValue = (axis[kCTFontVariationAxisDefaultValueKey] as? NSNumber)?.doubleValue,
                  maxValue >= minValue else { return nil }
            let tag = tagString(identifier)
            let name = (axis[kCTFontVariationAxisNameKey] as? String) ?? tag
            return VariationAxis(tag: tag, name: name, minValue: minValue, maxValue: maxValue, defaultValue: defaultValue, identifier: identifier)
        }
    }

    static func cleanVersion(_ raw: String) -> String {
        var value = raw
        if value.lowercased().hasPrefix("version ") { value = String(value.dropFirst(8)) }
        if let semicolon = value.firstIndex(of: ";") { value = String(value[..<semicolon]) }
        return value.trimmingCharacters(in: .whitespaces)
    }

    static func weightClass(fromCoreText weight: Double) -> Int {
        // Core Text weight trait: -1.0 (ultralight) … 1.0 (black), 0 = regular.
        let table: [(Double, Int)] = [(-0.8, 100), (-0.6, 200), (-0.4, 300), (0.0, 400), (0.23, 500), (0.3, 600), (0.4, 700), (0.56, 800), (0.62, 900)]
        return table.min(by: { abs($0.0 - weight) < abs($1.0 - weight) })?.1 ?? 400
    }

    static func widthClass(fromCoreText width: Double) -> Int {
        // -1.0 condensed … 1.0 expanded, 0 = normal (5).
        max(1, min(9, Int((width * 4).rounded()) + 5))
    }

    static func versionNumber(_ version: String?) -> Double? {
        guard let version else { return nil }
        let digits = version.prefix { $0.isNumber || $0 == "." }
        let parts = digits.split(separator: ".")
        guard let major = parts.first.flatMap({ Double($0) }) else { return nil }
        if parts.count > 1, let minor = Double("0." + parts[1]) { return major + minor }
        return major
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

// MARK: - Script coverage

/// Detects writing-system coverage from a font's character set using representative letters.
enum ScriptCoverage {
    static let probes: [(script: String, scalars: [UInt32])] = [
        ("Latin", [0x41, 0x61, 0x7A]),
        ("Latin Extended", [0x0141, 0x0151, 0x1E9E]),
        ("Greek", [0x0391, 0x03B1, 0x03C9]),
        ("Cyrillic", [0x0416, 0x0436, 0x044F]),
        ("Armenian", [0x0531, 0x0561]),
        ("Hebrew", [0x05D0, 0x05E9]),
        ("Arabic", [0x0628, 0x0645]),
        ("Devanagari", [0x0915, 0x0939]),
        ("Bengali", [0x0995, 0x09B8]),
        ("Gurmukhi", [0x0A15]),
        ("Gujarati", [0x0A95]),
        ("Tamil", [0x0B95]),
        ("Telugu", [0x0C15]),
        ("Kannada", [0x0C95]),
        ("Malayalam", [0x0D15]),
        ("Thai", [0x0E01, 0x0E2B]),
        ("Lao", [0x0E81]),
        ("Tibetan", [0x0F40]),
        ("Myanmar", [0x1000]),
        ("Georgian", [0x10D0]),
        ("Ethiopic", [0x1200]),
        ("Khmer", [0x1780]),
        ("Hangul", [0xAC00, 0xB098]),
        ("Hiragana", [0x3042, 0x3093]),
        ("Katakana", [0x30A2, 0x30F3]),
        ("Han", [0x4E00, 0x6C34, 0x5B57]),
        ("Emoji", [0x1F600, 0x1F44D]),
    ]

    static let allScripts: [String] = probes.map(\.script)

    static func scripts(in set: CharacterSet) -> [String] {
        probes.compactMap { probe in
            let covered = probe.scalars.allSatisfy { value in
                guard let scalar = Unicode.Scalar(value) else { return false }
                return set.contains(scalar)
            }
            return covered ? probe.script : nil
        }
    }
}

// MARK: - Classification

enum FontClassifier {
    static func classify(familyName: String, styleName: String, symbolic: CTFontSymbolicTraits, os2: OS2Info?, isMonospaced: Bool, scripts: [String], isIcon: Bool) -> FontCategory {
        let name = familyName.lowercased()
        if isIcon { return .symbol }
        if isMonospaced || name.contains(" mono") || name.hasSuffix("mono") || name.contains(" code") || name.contains("courier") || name.contains("menlo") || name.contains("monaco") { return .monospace }
        if name.contains("fraktur") || name.contains("blackletter") || name.contains("textura") || name.contains("old english") { return .blackletter }
        if name.contains("dingbat") || name.contains("ornament") || name.contains("symbol") || name.contains("webdings") || name.contains("wingdings") || name.contains("emoji") { return .symbol }

        let familyClass = (os2?.familyClass ?? 0) >> 8
        let panose = os2?.panose ?? []
        let panoseFamily = panose[safe: 0] ?? 0
        let panoseSerif = panose[safe: 1] ?? 0

        if panoseFamily == 3 || familyClass == 10 { return .script }
        if panoseFamily == 5 || familyClass == 12 { return .symbol }
        if name.contains("script") || name.contains("hand") || name.contains("brush") || name.contains("chancery") || name.contains("marker") || name.contains("noteworthy") { return .script }
        // OS/2 class 5 is Slab Serif; class 4 (Clarendon, e.g. Georgia) is a serif subclass.
        if name.contains("slab") || familyClass == 5 { return .slabSerif }
        if panoseFamily == 4 || familyClass == 9 || name.contains("display") || name.contains("poster") || name.contains("stencil") { return .display }
        if name.contains("sans") || familyClass == 8 || (11...13).contains(panoseSerif) || panoseSerif == 15 { return .sansSerif }
        if name.contains("serif") || (1...7).contains(familyClass) || (2...10).contains(panoseSerif) { return .serif }

        switch symbolic.rawValue & CTFontSymbolicTraits.traitClassMask.rawValue {
        case CTFontStylisticClass.classOldStyleSerifs.rawValue, CTFontStylisticClass.classTransitionalSerifs.rawValue,
             CTFontStylisticClass.classModernSerifs.rawValue, CTFontStylisticClass.classFreeformSerifs.rawValue:
            return .serif
        case CTFontStylisticClass.classClarendonSerifs.rawValue:
            return .serif
        case CTFontStylisticClass.classSlabSerifs.rawValue:
            return .slabSerif
        case CTFontStylisticClass.classSansSerif.rawValue: return .sansSerif
        case CTFontStylisticClass.classOrnamentals.rawValue: return .display
        case CTFontStylisticClass.classScripts.rawValue: return .script
        case CTFontStylisticClass.classSymbolic.rawValue: return .symbol
        default: break
        }
        if !scripts.contains("Latin") { return .other }
        // Well-known families lacking classification metadata.
        let knownSerif = ["times", "georgia", "palatino", "baskerville", "garamond", "didot", "bodoni", "caslon", "charter", "cochin", "hoefler", "iowan", "big caslon", "new york", "athelas", "seravek serif", "superclarendon", "rockwell"]
        if knownSerif.contains(where: { name.contains($0) }) { return name.contains("rockwell") || name.contains("clarendon") ? .slabSerif : .serif }
        let knownSans = ["helvetica", "arial", "avenir", "futura", "gill sans", "optima", "verdana", "tahoma", "trebuchet", "lucida grande", "geneva", "seravek", "sf ", "system", "inter", "roboto"]
        if knownSans.contains(where: { name.contains($0) }) { return .sansSerif }
        return .other
    }
}

enum IconHeuristics {
    /// A font is treated as an icon font when its name says so, or when it lacks Latin letters and
    /// most of its mapped characters live in the Private Use Area.
    static func isIconFont(familyName: String, characterSet: CharacterSet, scripts: [String]) -> Bool {
        let name = familyName.lowercased()
        let iconWords = ["icon", "symbols outlined", "symbols rounded", "symbols sharp", "material symbols", "lucide", "font awesome", "feather", "phosphor", "webdings", "wingdings", "dingbats", "bodoni ornaments"]
        if iconWords.contains(where: { name.contains($0) }) { return true }
        guard !scripts.contains("Latin") else { return false }
        var pua = 0
        var sampled = 0
        for value in stride(from: 0xE000, to: 0xF900, by: 16) {
            sampled += 1
            if let scalar = Unicode.Scalar(value), characterSet.contains(scalar) { pua += 1 }
        }
        return sampled > 0 && pua > 20
    }
}

enum LicenseClassifier {
    static func summary(licenseText: String?, licenseURL: String?) -> String? {
        let text = (licenseText ?? "").lowercased() + " " + (licenseURL ?? "").lowercased()
        if text.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
        if text.contains("open font license") || text.contains("scripts.sil.org/ofl") || text.contains("openfontlicense") || text.contains(" ofl") { return "SIL OFL" }
        if text.contains("apache") { return "Apache" }
        if text.contains("ubuntu font licen") { return "Ubuntu Font License" }
        if text.contains("gpl") { return "GPL" }
        if text.contains("mit license") { return "MIT" }
        if text.contains("creative commons") || text.contains("creativecommons") { return "Creative Commons" }
        if text.contains("public domain") { return "Public Domain" }
        if text.contains("apple") { return "Apple" }
        if text.contains("microsoft") { return "Microsoft" }
        if text.contains("adobe") { return "Adobe" }
        if text.contains("monotype") || text.contains("linotype") { return "Monotype" }
        return String(localized: "Commercial / Other")
    }
}
