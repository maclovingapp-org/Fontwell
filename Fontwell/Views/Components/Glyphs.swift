import AppKit
import SwiftUI

// MARK: - Fontwell's own icons
//
// Owner decision, 11 Nov 2026: no Apple SF Symbols anywhere. Every icon is drawn here on a
// 16 × 16 grid with round ends, round joins and softly rounded corners, to match Fontwell's soft
// cards. Filled variants (".fill" names) fill the outer shape and knock the inner mark out of it.
//
// Call sites still name icons by their old SF Symbol names ("checkmark.circle", "folder"), so the
// models' `symbolName` values keep working; `IndexGlyph` maps each name to a drawing here.

/// One icon: outlines that are stroked, shapes that are filled, and (for filled variants) marks
/// knocked out of the fill.
struct GlyphDrawing {
    var strokes: [Path] = []
    var fills: [Path] = []
    var knockouts: [Path] = []
}

private enum G {
    /// A polyline through points on the 16-unit grid.
    static func line(_ points: CGFloat...) -> Path {
        var path = Path()
        guard points.count >= 4 else { return path }
        path.move(to: CGPoint(x: points[0], y: points[1]))
        var index = 2
        while index + 1 < points.count {
            path.addLine(to: CGPoint(x: points[index], y: points[index + 1]))
            index += 2
        }
        return path
    }

    /// A closed polygon.
    static func poly(_ points: CGFloat...) -> Path {
        var path = Path()
        guard points.count >= 4 else { return path }
        path.move(to: CGPoint(x: points[0], y: points[1]))
        var index = 2
        while index + 1 < points.count {
            path.addLine(to: CGPoint(x: points[index], y: points[index + 1]))
            index += 2
        }
        path.closeSubpath()
        return path
    }

    /// A rectangle with softly rounded corners (about a third of its shorter side, at most 2.5).
    static func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: min(2.5, min(w, h) * 0.32), style: .continuous)
    }

    static func circle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
    }

    /// The outer shape of ".circle" icons: a circle.
    static let frame = circle(8, 8, 6.5)
    static let octagon = circle(8, 8, 6.8)
    static let triangle = poly(8, 1.5, 15, 14, 1, 14)
    static let shield = poly(8, 1.5, 14, 3.5, 14, 8.5, 8, 14.5, 2, 8.5, 2, 3.5)
    static let folder = poly(1.5, 3.5, 6, 3.5, 7.5, 5, 14.5, 5, 14.5, 13, 1.5, 13)
    static let cloud = poly(1.5, 12.5, 1.5, 9.5, 3.5, 7.5, 5.5, 7.5, 6.5, 4, 10.5, 4, 11.5, 7, 14.5, 8.5, 14.5, 12.5)
    static let document = poly(3, 1.5, 10, 1.5, 13, 4.5, 13, 14.5, 3, 14.5)
    static let star = poly(8, 1.2, 9.8, 6, 14.8, 6.2, 10.9, 9.3, 12.2, 14.4, 8, 11.5, 3.8, 14.4, 5.1, 9.3, 1.2, 6.2, 6.2, 6)

    // Marks
    static let check = line(4.5, 8.5, 7, 11, 11.8, 5.2)
    static let cross = [line(5, 5, 11, 11), line(11, 5, 5, 11)]
    static let plusMark = [line(8, 4.5, 8, 11.5), line(4.5, 8, 11.5, 8)]
    static let exclamation = [line(8, 4.5, 8, 9.5), rect(7.25, 11, 1.5, 1.5)]
    static let question = [line(5.8, 6, 5.8, 4.5, 10.2, 4.5, 10.2, 7.5, 8, 9, 8, 10.2), rect(7.25, 11.3, 1.5, 1.5)]
    static let letterA = [line(1.5, 13.5, 5, 2.5, 8.5, 13.5), line(2.8, 9.5, 7.2, 9.5)]
}

enum Glyphs {
    // swiftlint:disable:next cyclomatic_complexity function_body_length
    static func drawing(for rawName: String) -> GlyphDrawing {
        let filled = rawName.hasSuffix(".fill")
        let name = filled ? String(rawName.dropLast(5)) : rawName

        // Shapes with an outer frame: stroked normally, filled with the mark knocked out for ".fill".
        func framed(_ outer: Path, _ marks: [Path]) -> GlyphDrawing {
            filled ? GlyphDrawing(fills: [outer], knockouts: marks) : GlyphDrawing(strokes: [outer] + marks)
        }
        func solid(_ shape: Path, extra: [Path] = []) -> GlyphDrawing {
            filled ? GlyphDrawing(fills: [shape] + extra) : GlyphDrawing(strokes: [shape] + extra)
        }

        switch name {
        // Marks
        case "plus": return GlyphDrawing(strokes: [G.line(8, 2.5, 8, 13.5), G.line(2.5, 8, 13.5, 8)])
        case "minus": return GlyphDrawing(strokes: [G.line(2.5, 8, 13.5, 8)])
        case "pencil": return GlyphDrawing(strokes: [G.poly(10.5, 2.5, 13.5, 5.5, 5.5, 13.5, 2.5, 13.5, 2.5, 10.5), G.line(8.5, 4.5, 11.5, 7.5)])
        case "xmark": return GlyphDrawing(strokes: [G.line(3.5, 3.5, 12.5, 12.5), G.line(12.5, 3.5, 3.5, 12.5)])
        case "checkmark": return GlyphDrawing(strokes: [G.line(2.5, 8.5, 6.5, 12.5, 13.5, 3.5)])
        case "chevron.down": return GlyphDrawing(strokes: [G.line(3.5, 5.5, 8, 10, 12.5, 5.5)])
        case "chevron.up": return GlyphDrawing(strokes: [G.line(3.5, 10.5, 8, 6, 12.5, 10.5)])
        case "chevron.right": return GlyphDrawing(strokes: [G.line(5.5, 3.5, 10, 8, 5.5, 12.5)])
        case "chevron.left": return GlyphDrawing(strokes: [G.line(10.5, 3.5, 6, 8, 10.5, 12.5)])
        case "chevron.up.chevron.down": return GlyphDrawing(strokes: [G.line(4.5, 6, 8, 2.5, 11.5, 6), G.line(4.5, 10, 8, 13.5, 11.5, 10)])
        case "ellipsis": return GlyphDrawing(fills: [G.rect(2, 7, 2.5, 2.5), G.rect(6.75, 7, 2.5, 2.5), G.rect(11.5, 7, 2.5, 2.5)])

        // Framed marks (".circle" names are drawn as squares)
        case "checkmark.circle": return framed(G.frame, [G.check])
        case "xmark.circle": return framed(G.frame, G.cross)
        case "plus.circle": return framed(G.frame, G.plusMark)
        case "minus.circle": return framed(G.frame, [G.line(4.5, 8, 11.5, 8)])
        case "info.circle": return framed(G.frame, [G.line(8, 7, 8, 11.5), G.rect(7.25, 4, 1.5, 1.5)])
        case "questionmark.circle", "questionmark.square.dashed", "questionmark.app": return framed(G.frame, G.question)
        case "circle.slash": return framed(G.frame, [G.line(3, 13, 13, 3)])
        case "pause.circle", "moon.zzz": return framed(G.frame, [G.line(6.5, 5, 6.5, 11), G.line(9.5, 5, 9.5, 11)])
        case "lock.circle": return framed(G.frame, [G.rect(5.5, 7.5, 5, 4), G.line(6.5, 7.5, 6.5, 5, 9.5, 5, 9.5, 7.5)])
        case "arrow.down.circle": return framed(G.frame, [G.line(8, 4, 8, 11.5), G.line(5, 8.5, 8, 11.5, 11, 8.5)])
        case "eye.circle": return framed(G.frame, [G.poly(3.5, 8, 8, 5, 12.5, 8, 8, 11), G.rect(7, 7, 2, 2)])
        case "line.3.horizontal.decrease.circle": return framed(G.frame, [G.line(4.5, 5.5, 11.5, 5.5), G.line(5.5, 8, 10.5, 8), G.line(6.5, 10.5, 9.5, 10.5)])

        // Warnings and shields
        case "exclamationmark.triangle", "lock.trianglebadge.exclamationmark", "exclamationmark.arrow.triangle.2.circlepath", "exclamationmark.2":
            return framed(G.triangle, [G.line(8, 6, 8, 10), G.rect(7.25, 11.2, 1.5, 1.5)])
        case "exclamationmark.bubble": return framed(G.poly(1.5, 2, 14.5, 2, 14.5, 11, 7, 11, 3.5, 14.5, 3.5, 11, 1.5, 11), [G.line(8, 4, 8, 7.5), G.rect(7.25, 8.6, 1.5, 1.5)])
        case "checkmark.shield": return framed(G.shield, [G.check])
        case "xmark.shield": return framed(G.shield, [G.line(5.5, 5.5, 10.5, 10.5), G.line(10.5, 5.5, 5.5, 10.5)])
        case "hand.raised": return framed(G.octagon, [G.line(8, 4.5, 8, 9), G.rect(7.25, 10.5, 1.5, 1.5)])

        // Objects
        case "magnifyingglass": return GlyphDrawing(strokes: [G.circle(7, 7, 4.8), G.line(10.6, 10.6, 14, 14)])
        case "folder": return solid(G.folder)
        case "folder.badge.plus": return GlyphDrawing(strokes: [G.folder, G.line(8, 6.8, 8, 11.2), G.line(5.8, 9, 10.2, 9)])
        case "questionmark.folder": return GlyphDrawing(strokes: [G.folder, G.line(6.6, 8, 6.6, 7, 9.4, 7, 9.4, 8.7, 8, 9.6, 8, 10.4)], fills: [G.rect(7.4, 11.1, 1.2, 1.2)])
        case "tag": return solid(G.poly(1.5, 1.5, 8, 1.5, 14.5, 8, 8, 14.5, 1.5, 8), extra: [G.rect(4, 4, 2, 2)])
        case "clock", "clock.arrow.2.circlepath": return framed(G.frame, [G.line(8, 4.8, 8, 8, 10.6, 9.4)])
        case "calendar": return GlyphDrawing(strokes: [G.rect(2, 3, 12, 11), G.line(2, 6.5, 14, 6.5), G.line(5, 1.5, 5, 4.5), G.line(11, 1.5, 11, 4.5)])
        case "star": return solid(G.star)
        case "trash": return GlyphDrawing(strokes: [G.line(2, 4, 14, 4), G.line(6, 4, 6, 2, 10, 2, 10, 4), G.poly(3.5, 4, 12.5, 4, 11.5, 14, 4.5, 14), G.line(6.5, 6.8, 6.5, 11.2), G.line(9.5, 6.8, 9.5, 11.2)])
        case "lock": return solid(G.rect(3, 7, 10, 7), extra: [G.line(5, 7, 5, 3, 11, 3, 11, 7)])
        // The small marks in a status pill: a solid lock, a bare eye and a bare question mark.
        case "lock.closed": return GlyphDrawing(strokes: [G.line(5.2, 7, 5.2, 3.8, 10.8, 3.8, 10.8, 7)], fills: [G.rect(2.8, 7, 10.4, 7.5)])
        case "eye": return GlyphDrawing(strokes: [G.poly(1.2, 8, 8, 3.4, 14.8, 8, 8, 12.6)], fills: [G.circle(8, 8, 2.1)])
        case "questionmark": return GlyphDrawing(strokes: [G.line(4.8, 5.6, 4.8, 2.8, 11.2, 2.8, 11.2, 6.8, 8, 9, 8, 10.4)], fills: [G.rect(7, 12.2, 2, 2)])
        case "link": return GlyphDrawing(strokes: [G.rect(1.5, 5.5, 7.5, 5), G.rect(7, 5.5, 7.5, 5)])
        case "lightbulb": return GlyphDrawing(strokes: [G.poly(5, 10, 3, 7, 3, 4, 5, 1.8, 11, 1.8, 13, 4, 13, 7, 11, 10), G.line(5.5, 12, 10.5, 12), G.line(6.5, 14.2, 9.5, 14.2)])
        case "bolt": return solid(G.poly(9.5, 1.5, 3.5, 9, 8, 9, 6.5, 14.5, 12.5, 7, 8, 7))
        case "wand.and.stars": return solid(G.poly(8, 1, 9.6, 6.4, 15, 8, 9.6, 9.6, 8, 15, 6.4, 9.6, 1, 8, 6.4, 6.4))
        case "gear": return GlyphDrawing(strokes: [G.octagon, G.rect(6, 6, 4, 4), G.line(8, 0.5, 8, 2), G.line(8, 14, 8, 15.5), G.line(0.5, 8, 2, 8), G.line(14, 8, 15.5, 8)])
        case "shippingbox": return GlyphDrawing(strokes: [G.poly(8, 1.5, 14.5, 4.8, 14.5, 11.2, 8, 14.5, 1.5, 11.2, 1.5, 4.8), G.line(1.5, 4.8, 8, 8.1, 14.5, 4.8), G.line(8, 8.1, 8, 14.5)])
        case "desktopcomputer": return GlyphDrawing(strokes: [G.rect(1.5, 2.5, 13, 8.5), G.line(8, 11, 8, 13.8), G.line(4.5, 13.8, 11.5, 13.8)])
        case "externaldrive": return GlyphDrawing(strokes: [G.rect(1.5, 5, 13, 6.5), G.line(1.5, 8.2, 14.5, 8.2)], fills: [G.rect(11, 9.3, 1.5, 1.2)])
        case "externaldrive.badge.xmark": return GlyphDrawing(strokes: [G.rect(1.5, 5, 13, 6.5), G.line(4, 3, 12, 13.5)])
        case "cloud": return solid(G.cloud)
        case "checkmark.icloud": return GlyphDrawing(strokes: [G.cloud, G.line(5.5, 9.5, 7.5, 11.2, 10.8, 7.6)])
        case "icloud.slash", "wifi.exclamationmark": return GlyphDrawing(strokes: [G.cloud, G.line(2.5, 2.5, 13.5, 14)])
        case "globe": return GlyphDrawing(strokes: [G.frame, G.line(1.5, 8, 14.5, 8), G.poly(8, 1.6, 10.6, 5, 10.6, 11, 8, 14.4, 5.4, 11, 5.4, 5)])
        case "person.2": return GlyphDrawing(strokes: [G.rect(2.5, 2.5, 4, 4), G.line(1, 13.5, 1, 9.5, 8, 9.5, 8, 13.5), G.rect(9.5, 2.5, 4, 4), G.line(10, 9.5, 15, 9.5, 15, 13.5)])
        case "app": return solid(G.rect(2.5, 2.5, 11, 11), extra: [G.line(2.5, 5.5, 13.5, 5.5)])
        case "app.badge": return GlyphDrawing(strokes: [G.rect(1.5, 4.5, 10, 10), G.line(1.5, 7.5, 11.5, 7.5)], fills: [G.rect(10.5, 1, 4.5, 4.5)])
        case "books.vertical": return GlyphDrawing(strokes: [G.rect(1.5, 3, 3, 11), G.rect(5.5, 2, 3, 12), G.poly(9.5, 3.3, 12, 2.6, 14.6, 13.2, 12.1, 13.9)])
        case "rectangle.stack": return solid(G.rect(2, 6, 12, 8), extra: [G.line(3.5, 4, 12.5, 4), G.line(5, 2, 11, 2)])
        case "rectangle.stack.badge.plus": return GlyphDrawing(strokes: [G.rect(2, 6, 12, 8), G.line(3.5, 4, 12.5, 4), G.line(5, 2, 11, 2), G.line(8, 7.8, 8, 12.2), G.line(5.8, 10, 10.2, 10)])
        case "square.grid.3x3":
            let cells = [2.0, 6.5, 11.0].flatMap { y in [2.0, 6.5, 11.0].map { x in G.rect(x, y, 3, 3) } }
            return filled ? GlyphDrawing(fills: cells) : GlyphDrawing(strokes: cells)
        case "square.grid.2x2", "square.grid.3x1.below.line.grid.1x2":
            return GlyphDrawing(strokes: [G.rect(2, 2, 5, 5), G.rect(9, 2, 5, 5), G.rect(2, 9, 5, 5), G.rect(9, 9, 5, 5)])
        case "line.3.horizontal", "list.bullet":
            return GlyphDrawing(strokes: [G.line(5, 4, 14, 4), G.line(5, 8, 14, 8), G.line(5, 12, 14, 12)], fills: [G.rect(2, 3.2, 1.6, 1.6), G.rect(2, 7.2, 1.6, 1.6), G.rect(2, 11.2, 1.6, 1.6)])
        case "slider.horizontal.3":
            return GlyphDrawing(strokes: [G.line(2, 4, 14, 4), G.line(2, 8, 14, 8), G.line(2, 12, 14, 12)], fills: [G.rect(8.5, 2.5, 3, 3), G.rect(3.5, 6.5, 3, 3), G.rect(10, 10.5, 3, 3)])
        case "doc", "doc.text": return solid(G.document, extra: [G.line(10, 1.5, 10, 4.5, 13, 4.5), G.line(5.5, 8, 10.5, 8), G.line(5.5, 11, 10.5, 11)])
        case "doc.text.magnifyingglass": return GlyphDrawing(strokes: [G.document, G.line(10, 1.5, 10, 4.5, 13, 4.5), G.rect(5, 7, 4, 4), G.line(9, 11, 11, 13)])
        case "doc.on.doc", "plus.square.on.square", "square.on.square":
            return GlyphDrawing(strokes: [G.rect(2, 5, 9, 9), G.line(5, 5, 5, 2, 14, 2, 14, 11, 11, 11)])
        case "text.quote": return GlyphDrawing(strokes: [G.line(2.5, 3, 2.5, 13), G.line(5.5, 4, 14, 4), G.line(5.5, 8, 14, 8), G.line(5.5, 12, 11, 12)])
        case "textformat", "textformat.alt", "textformat.size", "bold":
            return GlyphDrawing(strokes: G.letterA + [G.rect(10, 8.5, 4, 5), G.line(14, 13.5, 14, 6.5, 10.5, 6.5)])
        case "textformat.size.smaller": return GlyphDrawing(strokes: [G.line(4, 13, 8, 4, 12, 13), G.line(5.5, 10, 10.5, 10)])
        case "textformat.size.larger": return GlyphDrawing(strokes: [G.line(1.5, 14, 8, 1.5, 14.5, 14), G.line(4, 9.5, 12, 9.5)])
        case "italic": return GlyphDrawing(strokes: [G.line(10, 2.5, 6, 13.5), G.line(7, 2.5, 13, 2.5), G.line(3, 13.5, 9, 13.5)])
        case "character.cursor.ibeam": return GlyphDrawing(strokes: G.letterA + [G.line(12.5, 2.5, 12.5, 13.5), G.line(10.5, 2.5, 14.5, 2.5), G.line(10.5, 13.5, 14.5, 13.5)])
        case "character.bubble": return GlyphDrawing(strokes: [G.poly(1.5, 2, 14.5, 2, 14.5, 11, 7, 11, 3.5, 14.5, 3.5, 11, 1.5, 11), G.line(5, 9, 8, 4, 11, 9)])
        case "chevron.left.forwardslash.chevron.right": return GlyphDrawing(strokes: [G.line(5, 4, 1.5, 8, 5, 12), G.line(11, 4, 14.5, 8, 11, 12), G.line(9.5, 3, 6.5, 13)])

        case "circle": return solid(G.frame)
        case "square.grid.2x2.home", "overview":
            return GlyphDrawing(strokes: [G.rect(2, 2, 5, 5), G.rect(9, 2, 5, 5), G.rect(2, 9, 5, 5), G.rect(9, 9, 5, 5)])
        case "gearshape": return GlyphDrawing(strokes: [G.octagon, G.rect(6, 6, 4, 4), G.line(8, 0.5, 8, 2), G.line(8, 14, 8, 15.5), G.line(0.5, 8, 2, 8), G.line(14, 8, 15.5, 8)])
        case "sidebar.left": return GlyphDrawing(strokes: [G.rect(1.5, 2.5, 13, 11), G.line(6, 2.5, 6, 13.5), G.line(3, 5.5, 4.5, 5.5), G.line(3, 8, 4.5, 8)])
        case "externaldrive.connected.to.line.below": return GlyphDrawing(strokes: [G.rect(1.5, 2.5, 13, 6), G.line(8, 8.5, 8, 11.5), G.line(1.5, 13.5, 14.5, 13.5)], fills: [G.rect(11, 5, 1.5, 1.2)])
        case "folder.badge.person.crop": return GlyphDrawing(strokes: [G.folder, G.rect(6.6, 6.8, 2.8, 2.8), G.line(5.2, 12.2, 5.2, 11, 10.8, 11, 10.8, 12.2)])
        case "network": return GlyphDrawing(strokes: [G.rect(6.5, 1.5, 3, 3), G.rect(1.5, 11.5, 3, 3), G.rect(11.5, 11.5, 3, 3), G.line(8, 4.5, 8, 8, 3, 8, 3, 11.5), G.line(8, 8, 13, 8, 13, 11.5)])
        case "power": return GlyphDrawing(strokes: [G.line(8, 1.5, 8, 7.5), G.line(5, 3.5, 2.5, 3.5, 2.5, 14, 13.5, 14, 13.5, 3.5, 11, 3.5)])
        case "switch.2": return GlyphDrawing(strokes: [G.rect(1.5, 2.5, 13, 4.5), G.rect(1.5, 9, 13, 4.5)], fills: [G.rect(2.8, 3.8, 4, 2), G.rect(9.2, 10.3, 4, 2)])
        case "wrench.and.screwdriver": return GlyphDrawing(strokes: [G.line(4, 4, 12, 12), G.line(12, 4, 4, 12), G.rect(1.5, 1.5, 3, 3), G.rect(11.5, 11.5, 3, 3)])
        case "bandage": return GlyphDrawing(strokes: [G.poly(1.5, 9, 9, 1.5, 14.5, 7, 7, 14.5), G.line(8, 6, 8, 10), G.line(6, 8, 10, 8)])

        // Arrows
        case "arrow.up.right": return GlyphDrawing(strokes: [G.line(3.5, 12.5, 12.5, 3.5), G.line(5.5, 3.5, 12.5, 3.5, 12.5, 10.5)])
        case "arrow.down", "square.and.arrow.down":
            return GlyphDrawing(strokes: [G.line(2, 10, 2, 14, 14, 14, 14, 10), G.line(8, 1.5, 8, 10.5), G.line(4.5, 7, 8, 10.5, 11.5, 7)])
        case "arrow.up", "square.and.arrow.up":
            return GlyphDrawing(strokes: [G.line(2, 10, 2, 14, 14, 14, 14, 10), G.line(8, 11, 8, 2), G.line(4.5, 5.5, 8, 2, 11.5, 5.5)])
        case "arrow.up.arrow.down":
            return GlyphDrawing(strokes: [G.line(5, 13.5, 5, 2.5), G.line(2.2, 5.3, 5, 2.5, 7.8, 5.3), G.line(11, 2.5, 11, 13.5), G.line(8.2, 10.7, 11, 13.5, 13.8, 10.7)])
        case "arrow.left.arrow.right", "arrow.left.and.right":
            return GlyphDrawing(strokes: [G.line(2, 5, 14, 5), G.line(11.2, 2.2, 14, 5, 11.2, 7.8), G.line(14, 11, 2, 11), G.line(4.8, 8.2, 2, 11, 4.8, 13.8)])
        case "arrow.clockwise", "arrow.triangle.2.circlepath":
            return GlyphDrawing(strokes: [G.line(13, 8.5, 13, 13, 3, 13, 3, 3, 11.5, 3), G.line(9.2, 0.8, 11.5, 3, 9.2, 5.2)])

        default:
            // An unmapped name still draws something sharp and on-grid rather than nothing.
            return framed(G.rect(3, 3, 10, 10), [])
        }
    }
}

extension EnvironmentValues {
    /// The point size `IndexGlyph` draws at when it isn't given one.
    @Entry var glyphSize: CGFloat = 14
}

extension View {
    /// Sets the size of Fontwell's icons in this view.
    func glyphSize(_ size: CGFloat) -> some View {
        environment(\.glyphSize, size)
    }
}

/// One of Fontwell's own icons, drawn in the current foreground style.
struct IndexGlyph: View {
    var name: String
    var size: CGFloat?
    @Environment(\.glyphSize) private var environmentSize

    nonisolated init(_ name: String, size: CGFloat? = nil) {
        self.name = name
        self.size = size
    }

    /// Fontwell's old glyph names that aren't SF Symbol names, mapped to the closest symbol.
    nonisolated static let symbolAliases: [String: String] = [
        "lock.closed": "lock.fill",
        "overview": "square.grid.2x2",
        "square.grid.2x2.home": "square.grid.2x2",
    ]

    /// The SF Symbol for a glyph name, when there is one.
    /// Resolved once per name: looking a symbol up makes an NSImage, and glyphs redraw often.
    nonisolated(unsafe) private static var resolvedSymbols: [String: String?] = [:]
    private static let resolvedLock = NSLock()

    nonisolated static func symbolName(for name: String) -> String? {
        resolvedLock.lock()
        defer { resolvedLock.unlock() }
        if let cached = resolvedSymbols[name] { return cached }
        let symbol = symbolAliases[name] ?? name
        let resolved = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) == nil ? nil : symbol
        resolvedSymbols[name] = resolved
        return resolved
    }

    var body: some View {
        let side = size ?? environmentSize
        // SF Symbols everywhere (owner, 21 Nov 2026): the system's icons, sized to the same box.
        if let symbol = Self.symbolName(for: name) {
            Image(systemName: symbol)
                .font(.system(size: side * 0.86, weight: .medium))
                .imageScale(.medium)
                .frame(width: side, height: side)
                .accessibilityHidden(true)
        } else {
            drawnGlyph(side: side)
        }
    }

    /// Fontwell's own drawing, kept only for a name SF Symbols doesn't have.
    @ViewBuilder private func drawnGlyph(side: CGFloat) -> some View {
        let drawing = Glyphs.drawing(for: name)
        // A 1.3-unit stroke on the 16-unit grid, never thinner than one point.
        let width = max(1, side / 16 * 1.3)
        GlyphCanvas(drawing: drawing, lineWidth: width)
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}

private struct GlyphCanvas: View {
    var drawing: GlyphDrawing
    var lineWidth: CGFloat

    var body: some View {
        ZStack {
            ForEach(drawing.fills.indices, id: \.self) { index in
                GlyphShape(path: drawing.fills[index]).fill()
            }
            ForEach(drawing.strokes.indices, id: \.self) { index in
                GlyphShape(path: drawing.strokes[index])
                    .stroke(style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            }
            ForEach(drawing.knockouts.indices, id: \.self) { index in
                GlyphShape(path: drawing.knockouts[index])
                    .stroke(style: StrokeStyle(lineWidth: lineWidth * 1.15, lineCap: .round, lineJoin: .round))
                    .blendMode(.destinationOut)
                GlyphShape(path: drawing.knockouts[index]).fill().blendMode(.destinationOut).opacity(Self.isTiny(drawing.knockouts[index]) ? 1 : 0)
            }
        }
        .compositingGroup()
    }

    /// Small rectangles in a knockout (the dot of an "i" or "!") are punched out solid.
    private static func isTiny(_ path: Path) -> Bool {
        let box = path.boundingRect
        return box.width <= 2 && box.height <= 2
    }
}

/// A path on the 16-unit grid, scaled to the frame it's drawn in.
private struct GlyphShape: Shape {
    var path: Path

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 16
        return path.applying(CGAffineTransform(scaleX: scale, y: scale))
            .offsetBy(dx: rect.minX + (rect.width - 16 * scale) / 2, dy: rect.minY + (rect.height - 16 * scale) / 2)
    }
}

// MARK: - Convenience initialisers that take an icon name

extension Label where Title == Text, Icon == IndexGlyph {
    init(_ title: LocalizedStringKey, glyph: String) {
        self.init { Text(title) } icon: { IndexGlyph(glyph) }
    }

    @_disfavoredOverload
    init<S: StringProtocol>(_ title: S, glyph: String) {
        self.init { Text(title) } icon: { IndexGlyph(glyph) }
    }
}

extension Button where Label == SwiftUI.Label<Text, IndexGlyph> {
    init(_ title: LocalizedStringKey, glyph: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.init(role: role, action: action) { SwiftUI.Label(title, glyph: glyph) }
    }

    @_disfavoredOverload
    init<S: StringProtocol>(_ title: S, glyph: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.init(role: role, action: action) { SwiftUI.Label(title, glyph: glyph) }
    }
}

extension Menu where Label == SwiftUI.Label<Text, IndexGlyph> {
    init(_ title: LocalizedStringKey, glyph: String, @ViewBuilder content: () -> Content) {
        self.init(content: content) { SwiftUI.Label(title, glyph: glyph) }
    }
}
