import AppKit
import ObjectiveC

/// Fontwell's scroll bar (owner, 12 Nov 2026): a thin rounded ink line with no track. It appears
/// while you scroll, fades out when you stop, and widens under the pointer so it can be dragged.
/// It replaces the system bar in every scroll view in the app, SwiftUI's included, and always
/// overlays the content, whatever System Settings › Appearance › Show scroll bars says.
final class ThinScroller: NSScroller {
    /// The line's width at rest and under the pointer, and its gap from the window edge.
    static let restingWidth: CGFloat = 3
    static let hoverWidth: CGFloat = 6
    static let edgeInset: CGFloat = 3

    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}

    override func draw(_ dirtyRect: NSRect) {
        drawKnob()
    }

    override func drawKnob() {
        let knob = rect(for: .knob)
        guard !knob.isEmpty else { return }
        let hovered = isPointerInside
        let width = hovered ? Self.hoverWidth : Self.restingWidth
        let vertical = bounds.height >= bounds.width
        let line: NSRect
        if vertical {
            line = NSRect(x: bounds.maxX - width - Self.edgeInset, y: knob.minY + 2, width: width, height: max(knob.height - 4, width))
        } else {
            line = NSRect(x: knob.minX + 2, y: bounds.maxY - width - Self.edgeInset, width: max(knob.width - 4, width), height: width)
        }
        NSColor.fontwellInk.withAlphaComponent(hovered ? 0.55 : 0.38).setFill()
        NSBezierPath(roundedRect: line, xRadius: width / 2, yRadius: width / 2).fill()
    }

    private var isPointerInside: Bool {
        guard let window else { return false }
        let point = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        return bounds.contains(point)
    }

    // Redraw at the new width as the pointer comes and goes.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        needsDisplay = true
    }

    // MARK: Installing

    /// Call once at launch, before any window opens.
    @MainActor static func install() {
        guard !installed else { return }
        installed = true
        swap(NSScroller.self, class: true, #selector(getter: NSScroller.preferredScrollerStyle), #selector(getter: NSScroller.fw_preferredScrollerStyle))
        swap(NSScrollView.self, class: false, #selector(NSScrollView.viewDidMoveToWindow), #selector(NSScrollView.fw_viewDidMoveToWindow))
        swap(NSScrollView.self, class: false, #selector(NSScrollView.tile), #selector(NSScrollView.fw_tile))
    }

    @MainActor private static var installed = false

    private static func swap(_ cls: AnyClass, class isClass: Bool, _ original: Selector, _ replacement: Selector) {
        let target: AnyClass = isClass ? object_getClass(cls)! : cls
        guard let a = class_getInstanceMethod(target, original), let b = class_getInstanceMethod(target, replacement) else { return }
        // When the method is inherited (NSScrollView takes viewDidMoveToWindow from NSView), add
        // it to this class first, so the swap never changes the superclass for every view.
        if class_addMethod(target, original, method_getImplementation(b), method_getTypeEncoding(b)) {
            class_replaceMethod(target, replacement, method_getImplementation(a), method_getTypeEncoding(a))
        } else {
            method_exchangeImplementations(a, b)
        }
    }
}

extension NSScroller {
    /// Always overlay scroll bars, so they hide when idle on every Mac.
    @objc class var fw_preferredScrollerStyle: NSScroller.Style { .overlay }
}

extension NSScrollView {
    @objc func fw_viewDidMoveToWindow() {
        fw_viewDidMoveToWindow() // the original, after the swap
        fw_useThinScrollers()
    }

    @objc func fw_tile() {
        fw_useThinScrollers()
        fw_tile() // the original, after the swap
    }

    /// Swaps in `ThinScroller`s, keeping whether each bar is shown.
    fileprivate func fw_useThinScrollers() {
        if scrollerStyle != .overlay { scrollerStyle = .overlay }
        if let scroller = verticalScroller, !(scroller is ThinScroller) {
            verticalScroller = ThinScroller()
        }
        if let scroller = horizontalScroller, !(scroller is ThinScroller) {
            horizontalScroller = ThinScroller()
        }
    }
}
