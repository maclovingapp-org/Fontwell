import AppKit
import CoreText
import Foundation

/// Creates `CTFont` instances for faces straight from their files, without registering them, so
/// every font can be previewed before activation. Descriptors are cached per file; fonts are
/// cached per face/size/variation. `NSCache` is thread-safe, and descriptor creation for a
/// given file is de-duplicated with a lock so concurrent requests share one parse.
final class FontRenderCache: @unchecked Sendable {
    static let shared = FontRenderCache()

    private let descriptors = NSCache<NSString, NSArray>()
    private let fonts = NSCache<NSString, CTFont>()
    private let lock = NSLock()
    private var pathLocks: [String: NSLock] = [:]

    init() {
        // Room for a whole large library (about 10,000 styles) so scrolling back never re-parses.
        descriptors.countLimit = 20_000
        fonts.countLimit = 20_000
    }

    private func pathLock(_ path: String) -> NSLock {
        lock.lock()
        defer { lock.unlock() }
        if let existing = pathLocks[path] { return existing }
        let created = NSLock()
        pathLocks[path] = created
        return created
    }

    /// Parses (once) and returns all descriptors in a file. Concurrent callers for the same file
    /// wait on a per-file lock and share the single parse.
    func descriptors(for url: URL) -> [CTFontDescriptor] {
        let key = url.path as NSString
        if let cached = descriptors.object(forKey: key) as? [CTFontDescriptor] { return cached }
        let fileLock = pathLock(url.path)
        fileLock.lock()
        defer { fileLock.unlock() }
        if let cached = descriptors.object(forKey: key) as? [CTFontDescriptor] { return cached }
        let result = autoreleasepool { (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor]) ?? [] }
        descriptors.setObject(result as NSArray, forKey: key)
        return result
    }

    /// Reads the given files' fonts in the background, in order, so previews drawn later find them
    /// cached instead of reading the disk on the main thread. Cancelled when the list changes.
    func prewarm(_ urls: [URL]) async {
        await Task.detached(priority: .utility) {
            for url in urls {
                if Task.isCancelled { return }
                _ = self.descriptors(for: url)
            }
        }.value
    }

    /// Whether a file has been parsed already, so a font can be made without touching the disk.
    func isParsed(_ url: URL) -> Bool {
        descriptors.object(forKey: url.path as NSString) != nil
    }

    func descriptor(fileURL: URL, faceIndex: Int) -> CTFontDescriptor? {
        let all = descriptors(for: fileURL)
        guard faceIndex >= 0, faceIndex < all.count else { return nil }
        return all[faceIndex]
    }

    /// Returns a font for the face at the given size, optionally with OpenType feature settings
    /// and variation axis values applied.
    func font(fileURL: URL, faceIndex: Int, size: CGFloat, features: [String: Int] = [:], variations: [UInt32: Double] = [:]) -> CTFont? {
        // The common case (no features or axes) skips sorting and joining.
        let key: NSString
        if features.isEmpty && variations.isEmpty {
            key = "\(fileURL.path)#\(faceIndex)@\(size)||" as NSString
        } else {
            let featureKey = features.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
            let variationKey = variations.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
            key = "\(fileURL.path)#\(faceIndex)@\(size)|\(featureKey)|\(variationKey)" as NSString
        }
        if let cached = fonts.object(forKey: key) { return cached }
        guard var descriptor = descriptor(fileURL: fileURL, faceIndex: faceIndex) else { return nil }
        if !features.isEmpty {
            let settings: [[CFString: Any]] = features.map { [kCTFontOpenTypeFeatureTag: $0.key, kCTFontOpenTypeFeatureValue: $0.value] }
            descriptor = CTFontDescriptorCreateCopyWithAttributes(descriptor, [kCTFontFeatureSettingsAttribute: settings] as CFDictionary)
        }
        if !variations.isEmpty {
            var merged = (CTFontDescriptorCopyAttribute(descriptor, kCTFontVariationAttribute) as? [NSNumber: NSNumber]) ?? [:]
            for (axis, value) in variations { merged[NSNumber(value: axis)] = NSNumber(value: value) }
            descriptor = CTFontDescriptorCreateCopyWithAttributes(descriptor, [kCTFontVariationAttribute: merged] as CFDictionary)
        }
        let font = CTFontCreateWithFontDescriptor(descriptor, size, nil)
        fonts.setObject(font, forKey: key)
        return font
    }

    func font(for face: FontFace, size: CGFloat, features: [String: Int] = [:], variations: [UInt32: Double] = [:]) -> CTFont? {
        font(fileURL: face.fileURL, faceIndex: face.faceIndex, size: size, features: features, variations: variations)
    }

    func invalidate(_ url: URL) {
        descriptors.removeObject(forKey: url.path as NSString)
        // Font objects are keyed by path prefix; clear all to avoid stale renders after a file changes.
        fonts.removeAllObjects()
    }

    func removeAll() {
        descriptors.removeAllObjects()
        fonts.removeAllObjects()
    }
}

// MARK: - Glyph paths

enum GlyphRenderer {
    /// Converts a glyph outline to SVG path data in a coordinate space with the origin at the top
    /// left, suitable for a standalone SVG document.
    static func svgDocument(font: CTFont, glyph: CGGlyph, size: CGFloat = 96, color: String = "#000000", title: String? = nil) -> String? {
        let scaled = CTFontCreateCopyWithAttributes(font, size, nil, nil)
        guard let path = CTFontCreatePathForGlyph(scaled, glyph, nil) else { return nil }
        let ascent = CTFontGetAscent(scaled)
        let descent = CTFontGetDescent(scaled)
        var glyphCopy = glyph
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(scaled, .horizontal, &glyphCopy, &advance, 1)
        let bounds = path.boundingBoxOfPath
        let width = max(advance.width, bounds.maxX, 1)
        let height = ascent + descent
        var transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: ascent)
        guard let flipped = path.copy(using: &transform) else { return nil }
        let d = svgPathData(flipped)
        let titleElement = title.map { "<title>\(escapeXML($0))</title>" } ?? ""
        return """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 \(fmt(width)) \(fmt(height))" width="\(fmt(width))" height="\(fmt(height))">\(titleElement)<path fill="\(color)" d="\(d)"/></svg>
        """
    }

    static func svgPathData(_ path: CGPath) -> String {
        var parts: [String] = []
        path.applyWithBlock { elementPointer in
            let element = elementPointer.pointee
            let p = element.points
            switch element.type {
            case .moveToPoint: parts.append("M\(fmt(p[0].x)) \(fmt(p[0].y))")
            case .addLineToPoint: parts.append("L\(fmt(p[0].x)) \(fmt(p[0].y))")
            case .addQuadCurveToPoint: parts.append("Q\(fmt(p[0].x)) \(fmt(p[0].y)) \(fmt(p[1].x)) \(fmt(p[1].y))")
            case .addCurveToPoint: parts.append("C\(fmt(p[0].x)) \(fmt(p[0].y)) \(fmt(p[1].x)) \(fmt(p[1].y)) \(fmt(p[2].x)) \(fmt(p[2].y))")
            case .closeSubpath: parts.append("Z")
            @unknown default: break
            }
        }
        return parts.joined()
    }

    /// Renders a glyph as vector PDF data for pasteboard consumers that prefer PDF.
    static func pdfData(font: CTFont, glyph: CGGlyph, size: CGFloat = 96) -> Data? {
        let scaled = CTFontCreateCopyWithAttributes(font, size, nil, nil)
        guard let path = CTFontCreatePathForGlyph(scaled, glyph, nil) else { return nil }
        let ascent = CTFontGetAscent(scaled)
        let descent = CTFontGetDescent(scaled)
        var glyphCopy = glyph
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(scaled, .horizontal, &glyphCopy, &advance, 1)
        var box = CGRect(x: 0, y: 0, width: max(advance.width, path.boundingBoxOfPath.maxX, 1), height: ascent + descent)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        context.beginPDFPage(nil)
        context.translateBy(x: 0, y: descent)
        context.addPath(path)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fillPath()
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    static func glyph(for scalar: Unicode.Scalar, in font: CTFont) -> CGGlyph? {
        var utf16 = Array(String(Character(scalar)).utf16)
        var glyphs = [CGGlyph](repeating: 0, count: utf16.count)
        guard CTFontGetGlyphsForCharacters(font, &utf16, &glyphs, utf16.count), let first = glyphs.first, first != 0 else { return nil }
        return first
    }

    static func glyphName(_ glyph: CGGlyph, in font: CTFont) -> String? {
        let cgFont = CTFontCopyGraphicsFont(font, nil)
        return cgFont.name(for: glyph) as String?
    }

    private static func fmt(_ value: CGFloat) -> String {
        let rounded = (value * 100).rounded() / 100
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        return String(format: "%.2f", rounded)
    }

    static func escapeXML(_ string: String) -> String {
        string.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}
