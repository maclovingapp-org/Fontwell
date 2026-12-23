import AppKit
import CoreText
import SwiftUI

/// Font details (Return, double-click or ⌘Y) in the Bands design (owner decision, 12 Nov 2026):
/// a strip beside the window buttons with the family, the tabs and the family's actions; the
/// Styles tab shows every style as a band in the family's band colour (lighter for lighter
/// weights), each set in itself with its own switch, and the weights along the bottom. Specimen,
/// Glyphs, Features and Info are the other tabs. Loads long-form metadata from the index (never
/// re-parses files).
struct FontDetailView: View {
    var face: FontFace?
    var familyFaces: [FontFace]
    var onSelectFace: (UUID) -> Void = { _ in }

    @AppStorage(SettingsKey.inspectorTab) private var tabRaw = InspectorTab.styles.rawValue
    @Environment(AppModel.self) private var model

    static let tabs: [InspectorTab] = [.styles, .preview, .glyphs, .features, .info]

    private var tab: InspectorTab {
        let stored = InspectorTab(rawValue: tabRaw) ?? .styles
        return stored == .sizes ? .preview : stored
    }

    var body: some View {
        if let face {
            let family = familyFaces.isEmpty ? [face] : familyFaces
            ZStack(alignment: .top) {
                Group {
                    switch tab {
                    case .styles:
                        FamilyStyleBands(face: face, familyFaces: family, onSelectFace: onSelectFace)
                    // The specimen keeps its text, size and colours when you pick another style;
                    // the other tabs start fresh for each style.
                    case .preview, .sizes: SpecimenTab(face: face).padding(14).padding(.top, BandsChromeMetrics.stripHeight)
                    case .glyphs: GlyphsTab(face: face).id(face.id).padding(14).padding(.top, BandsChromeMetrics.stripHeight)
                    case .features: FeaturesTab(face: face).id(face.id).padding(14).padding(.top, BandsChromeMetrics.stripHeight)
                    case .info: InfoTab(face: face).id(face.id).padding(14).padding(.top, BandsChromeMetrics.stripHeight)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                DetailStrip(face: face, familyFaces: family, tab: Binding(get: { tab }, set: { tabRaw = $0.rawValue }), onSelectFace: onSelectFace)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("font-details")
        } else {
            EmptyStateView("Font Not Found", systemImage: "questionmark.square.dashed", message: "This font is no longer in your fonts.")
        }
    }
}

/// The details window's strip: the family and its facts, the tabs, the style menu (outside
/// Styles), the star and the family's Activate.
private struct DetailStrip: View {
    var face: FontFace
    var familyFaces: [FontFace]
    @Binding var tab: InspectorTab
    var onSelectFace: (UUID) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var tabSelection

    private var showsStyleMenu: Bool { tab != .styles && familyFaces.count > 1 }

    var body: some View {
        let isFavorite = familyFaces.contains { model.organization.isFavorite($0.metadataKey) }
        GlassEffectContainer(spacing: GlassChromeMetrics.groupSpacing) {
        HStack(spacing: GlassChromeMetrics.groupSpacing) {
            HStack(spacing: 2) {
                ForEach(FontDetailView.tabs) { item in
                    Button(item.title) { tab = item }
                        .buttonStyle(StripPillStyle(isOn: tab == item))
                        .accessibilityAddTraits(tab == item ? .isSelected : [])
                }
            }
            // The selected tab slides to the one clicked.
            .slidingSelection(in: tabSelection, value: tab)
            .stripGroup()
            .fixedSize()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Tabs")
            .accessibilityIdentifier("inspector-tabs")
            HStack(spacing: 6) {
                Text(face.familyName).font(.fw(.body, .semibold))
                Text(facts).font(.fw(.body, .medium)).foregroundStyle(Palette.ink.opacity(0.66))
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .layoutPriority(-1)
            // The family's state; Activate and Deactivate are the pills beside it.
            FontStatusPill(faces: familyFaces, isInteractive: false)
            if showsStyleMenu {
                FWMenu {
                    for member in familyFaces {
                        FWMenuItem(member.displayStyle, checked: member.id == face.id) { onSelectFace(member.id) }
                    }
                } label: {
                    HStack(spacing: 5) { Text(face.displayStyle); IndexGlyph("chevron.down", size: 8) }
                }
                .buttonStyle(StripPillStyle())
                .fixedSize()
                .accessibilityLabel("Style")
                .accessibilityValue(face.displayStyle)
            }
            Button {
                model.organization.toggleFavorite(familyFaces.map(\.metadataKey))
            } label: {
                IndexGlyph(isFavorite ? "star.fill" : "star", size: 11)
            }
            .buttonStyle(StripPillStyle(isOn: isFavorite))
            .fwHelp(isFavorite ? "Remove star (⌘D)" : "Star (⌘D)")
            .accessibilityLabel(isFavorite ? "Remove star" : "Star")
            DetailFamilyPills(faces: familyFaces)
        }
        }
        // The style menu's glass grows out of its neighbours when a tab other than Styles shows
        // it, and folds back into them when Styles hides it. Reduce Motion: it appears at once.
        .animation(Motion.gated(Motion.panel, reduceMotion: reduceMotion, fallback: nil), value: showsStyleMenu)
        // The window buttons float on the left of the strip (edge to edge, 22 Nov 2026).
        .padding(.leading, GlassChromeMetrics.windowButtonsInset)
        .padding(.trailing, GlassChromeMetrics.barInset)
        .padding(.top, GlassChromeMetrics.barInset)
        .frame(height: BandsChromeMetrics.stripHeight, alignment: .top)
        .background(alignment: .top) { ScrollEdgeFade(edge: .top, height: BandsChromeMetrics.stripHeight + 12) }
        .foregroundStyle(Palette.ink)
    }

    private var facts: String {
        let styles = familyFaces.count == 1 ? String(localized: "1 style") : String(localized: "\(familyFaces.count) styles")
        let files = Set(familyFaces.map(\.fileURL)).count
        var parts = [styles, files == 1 ? String(localized: "1 file") : String(localized: "\(files) files")]
        if familyFaces.contains(where: \.isVariable) { parts.append(String(localized: "variable")) }
        parts.append(face.location.displayName)
        return parts.joined(separator: " · ")
    }
}

/// Activate / Deactivate the family and Until Quit, as strip pills.
private struct DetailFamilyPills: View {
    var faces: [FontFace]
    @Environment(AppModel.self) private var model

    var body: some View {
        let activatable = faces.filter { $0.format.canActivate && $0.location != .system && $0.location != .adobe }
        let states = activatable.map { model.activation.state(for: $0) }
        let inactive = zip(activatable, states).filter { $0.1 == .inactive || $0.1 == .conflict }.map(\.0)
        let active = zip(activatable, states).filter { $0.1 == .activeByFontwell || $0.1 == .activeTemporarily }.map(\.0)
        let primaryIsDeactivate = inactive.isEmpty && !active.isEmpty
        if !inactive.isEmpty || !active.isEmpty {
            HStack(spacing: GlassChromeMetrics.groupSpacing) {
                if !inactive.isEmpty {
                    Button("Until Quit") { Task { await model.activation.activate(inactive, temporary: true) } }
                        .buttonStyle(StripPillStyle())
                        .fwHelp("Activate until Fontwell quits (⌥⌘R)")
                }
                Button(primaryIsDeactivate ? "Deactivate Family" : (active.isEmpty ? "Activate Family" : "Activate \(inactive.count) More")) {
                    Task {
                        if primaryIsDeactivate { await model.activation.deactivate(active) } else { await model.activation.activate(inactive) }
                    }
                }
                .buttonStyle(StripPillStyle(isOn: true))
                .fwHelp(primaryIsDeactivate ? "Deactivate (⇧⌘R)" : "Activate (⌘R)")
                .accessibilityIdentifier(primaryIsDeactivate ? "deactivate-button" : "activate-button")
            }
        }
    }
}

// MARK: - Styles as bands

/// Every style of the family as a band, set in itself: the weight in the circle, the style's name
/// large with the sample below, its own switch (or the shared one for styles in one file). The
/// current style is open, with the variation axes when it has them. Along the bottom: the weight
/// ruler, the current weight, the file, previous/next and Copy CSS.
private struct FamilyStyleBands: View {
    var face: FontFace
    var familyFaces: [FontFace]
    var onSelectFace: (UUID) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKey.bandsSize) private var size = 72.0
    @AppStorage(SettingsKey.previewText) private var previewText = PreviewPreset.defaultText
    @State private var width: CGFloat = 1000
    @State private var copied = false
    @State private var copiedName = false

    var body: some View {
        let metrics = BandMetrics(size: min(size, 88))
        let sample = previewText.isEmpty ? PreviewPreset.sentence.text : previewText
        let sharedFiles = Dictionary(grouping: familyFaces, by: \.fileURL).filter { $0.value.count > 1 }
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: GlassChromeMetrics.bandSpacing) {
                        ForEach(Array(familyFaces.enumerated()), id: \.element.id) { index, member in
                            StyleBand(member: member, isOpen: member.id == face.id, sample: sample, metrics: metrics,
                                      fill: tone(for: member), sharedFile: sharedFiles[member.fileURL],
                                      showsFacts: width >= 760, extraTop: index == 0 ? BandsChromeMetrics.stripHeight : 0) {
                                onSelectFace(member.id)
                            }
                            .id(member.id)
                        }
                    }
                    .padding(.bottom, GlassChromeMetrics.bandGap + GlassChromeMetrics.bandOverlap)
                    .animation(Motion.gated(Motion.band, reduceMotion: reduceMotion, fallback: nil), value: face.id)
                }
                .safeAreaPadding(.top, BandsChromeMetrics.stripHeight)
                // The bar floats over the styles as glass (owner, 21 Nov 2026).
                .safeAreaBar(edge: .bottom) { bottomBar }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .onChange(of: face.id) { _, id in
                    withAnimation(Motion.gated(Motion.scroll, reduceMotion: reduceMotion, fallback: nil)) { proxy.scrollTo(id, anchor: nil) }
                }
            }
        }
        .focusable()
        .focusEffectDisabled()
        .onMoveCommand { direction in
            switch direction {
            case .up, .left: step(-1)
            case .down, .right: step(1)
            @unknown default: break
            }
        }
    }

    /// The family's band colour (the one its band has in the library), from light (thin) to full (black): mixed with the window's
    /// surface by weight, so the stack reads as a ramp. Text stays full ink on every step.
    private func tone(for member: FontFace) -> Color {
        let base = Palette.bandColour(for: member.familyName)
        let weight = Double(min(900, max(100, member.weightClass)))
        let lightness = 0.6 * (900 - weight) / 800
        return base.mix(with: Palette.surface, by: lightness)
    }

    private func step(_ delta: Int) {
        guard let index = familyFaces.firstIndex(where: { $0.id == face.id }) else { return }
        let next = max(0, min(familyFaces.count - 1, index + delta))
        onSelectFace(familyFaces[next].id)
    }

    /// The bar along the bottom: the weight ruler (click a weight to open the closest style),
    /// then the open style's name and facts with its actions, and the black CSS circle.
    private var bottomBar: some View {
        let weights = familyFaces.map { min(900, max(100, $0.weightClass)) }
        let current = min(900, max(100, face.weightClass))
        let index = familyFaces.firstIndex(where: { $0.id == face.id }) ?? 0
        return VStack(spacing: 0) {
            GeometryReader { proxy in
                let w = proxy.size.width
                ZStack(alignment: .topLeading) {
                    Canvas { context, size in
                        var minor = Path()
                        var x: CGFloat = 0
                        while x <= size.width { minor.addRect(CGRect(x: x, y: 6, width: 1, height: 16)); x += 9 }
                        context.fill(minor, with: .color(Palette.ink.opacity(0.28)))
                        var major = Path()
                        for step in 0...8 { major.addRect(CGRect(x: CGFloat(step) / 8 * size.width, y: 2, width: 1, height: 22)) }
                        context.fill(major, with: .color(Palette.ink.opacity(0.6)))
                        // The family's weights as short ink marks.
                        var marks = Path()
                        for weight in weights { marks.addRect(CGRect(x: CGFloat(weight - 100) / 800 * size.width - 1, y: 2, width: 2, height: 10)) }
                        context.fill(marks, with: .color(Palette.ink))
                    }
                    .frame(height: 26)
                    ForEach(1...9, id: \.self) { step in
                        Text(verbatim: "\(step * 100)")
                            .font(.fw(.caption, .semibold))
                            .foregroundStyle(step * 100 == current ? Palette.ink : Palette.ink2)
                            .fixedSize()
                            .offset(x: CGFloat(step - 1) / 8 * w - (step == 9 ? 22 : 0), y: 30)
                    }
                    Rectangle().fill(Palette.ink).frame(width: 3, height: 34)
                        .offset(x: CGFloat(current - 100) / 800 * w - 1)
                }
                .contentShape(Rectangle())
                .onTapGesture { location in
                    guard w > 0 else { return }
                    let weight = 100 + Int(max(0, min(1, location.x / w)) * 800)
                    jump(toWeight: weight)
                }
                .fwHelp("Click a weight to open the closest style")
            }
            .frame(height: 46)
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .glassEffect(.regular, in: Capsule())
            .padding(.horizontal, GlassChromeMetrics.barInset)
            .padding(.top, 8)
            .accessibilityElement()
            .accessibilityLabel("Weight")
            .accessibilityValue("\(current)")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: step(1)
                case .decrement: step(-1)
                @unknown default: break
                }
            }
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(face.displayStyle)
                        .font(.fw(size: 22, .semibold)).kerning(-0.6)
                        .lineLimit(1)
                    Text(verbatim: [
                        "\(face.weightClass)",
                        face.fileURL.lastPathComponent,
                        String(localized: "\(index + 1) of \(familyFaces.count)"),
                    ].joined(separator: " · "))
                    .font(.fw(.small))
                    .foregroundStyle(Palette.ink2)
                    .lineLimit(1)
                    .truncationMode(.middle)
                }
                .padding(.horizontal, 18)
                .frame(height: GlassChromeMetrics.bottomControl + 8)
                .glassEffect(.regular, in: Capsule())
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("Show in Finder") { model.reveal([face]) }
                    .buttonStyle(PlacePillStyle(isCurrent: false, size: 13))
                    .fixedSize()
                    .fwHelp("Show this style's file in the Finder")
                Button(copiedName ? "Copied" : "Copy Name") { copyName() }
                    .buttonStyle(PlacePillStyle(isCurrent: false, size: 13))
                    .fixedSize()
                    .fwHelp("Copy the PostScript name, \(face.postScriptName)")
                Button { copyCSS() } label: {
                    Text(copied ? "Copied" : "CSS")
                        .font(.fw(.small, .bold))
                        .foregroundStyle(Palette.ink)
                        .frame(width: GlassChromeMetrics.bottomControl, height: GlassChromeMetrics.bottomControl)
                        .contentShape(Circle())
                        .chromeGlass(in: Circle())
                }
                .buttonStyle(.plain)
                .fwHelp("Copy CSS for this style")
                .accessibilityLabel("Copy CSS for \(face.displayStyle)")
            }
            .padding(.horizontal, GlassChromeMetrics.barInset)
            .frame(height: 76)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("detail-bottom-bar")
    }

    /// Opens the style whose weight is closest to `weight` (the current one wins a tie).
    private func jump(toWeight weight: Int) {
        let best = familyFaces.min { lhs, rhs in
            let l = abs(lhs.weightClass - weight), r = abs(rhs.weightClass - weight)
            if l != r { return l < r }
            return lhs.id == face.id
        }
        if let best { onSelectFace(best.id) }
    }

    private func copyName() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(face.postScriptName, forType: .string)
        copiedName = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copiedName = false
        }
    }

    private func copyCSS() {
        let css = """
        font-family: "\(face.familyName)";
        font-weight: \(face.weightClass);
        font-style: \(face.isItalic ? "italic" : "normal");
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(css, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}

/// One style as a band.
private struct StyleBand: View {
    var member: FontFace
    var isOpen: Bool
    var sample: String
    var metrics: BandMetrics
    var fill: Color
    /// The other styles in the same file (a variable font or a collection), which turn on and
    /// off together.
    var sharedFile: [FontFace]?
    var showsFacts: Bool
    var extraTop: CGFloat
    var onSelect: () -> Void

    @Environment(AppModel.self) private var model
    @State private var isHovered = false

    var body: some View {
        let state = FaceSwitchState(sharedFile ?? [member], model: model)
        HStack(alignment: .top, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                Text(verbatim: "\(member.weightClass)")
                    .font(.fw(.small, .semibold)).monospacedDigit()
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Palette.ink.opacity(0.1)))
                    .padding(.top, 10)
                    .accessibilityHidden(true)
                BandSpecimen(title: member.displayStyle, sample: sample, native: member.nativeSample, lineHeight: metrics.lineHeight) { text, _ in
                    FontPreviewText(face: member, text: text, size: metrics.size)
                }
                .bandParallax()
                .padding(.top, metrics.topPadding)
            }
            .padding(.leading, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
            if showsFacts {
                Rectangle().fill(Palette.ink.opacity(0.22)).frame(width: 1).padding(.top, 10).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(member.displayStyle).font(.fw(.small, .semibold)).lineLimit(1)
                            // The switch beside it turns the style on and off.
                            FontStatusPill(faces: sharedFile ?? [member], isInteractive: false)
                        }
                        Spacer(minLength: 8)
                        if state.canToggle {
                            FaceSwitch(faces: sharedFile ?? [member], label: Text("\(member.displayStyle) active"))
                        }
                    }
                    if let sharedFile, isOpen {
                        Text(member.isVariable ? "One variable font: these \(sharedFile.count) styles turn on and off together." : "One file: these \(sharedFile.count) styles turn on and off together.")
                            .font(.fw(.caption))
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 4)
                    }
                    Spacer(minLength: 8)
                    if isOpen {
                        if !member.axes.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(member.axes.prefix(3), id: \.tag) { axis in
                                    HStack(spacing: 8) {
                                        Text(axis.tag).font(.fw(.caption, .semibold)).frame(width: 40, alignment: .leading)
                                        Text("\(Int(axis.minValue))–\(Int(axis.maxValue))").font(.fw(.caption)).monospacedDigit()
                                    }
                                }
                            }
                        } else {
                            Text("\(member.format.displayName) · \(member.location.displayName)").font(.fw(.small))
                        }
                    }
                }
                .padding(.leading, 16).padding(.trailing, 20).padding(.top, 12).padding(.bottom, 14 + GlassChromeMetrics.bandOverlap)
                .frame(width: 340, alignment: .leading)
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
        .onTapGesture { onSelect() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("\(member.displayStyle), weight \(member.weightClass), \(state.isOn ? "active" : "off")"))
        .accessibilityAddTraits(isOpen ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { onSelect() }
    }
}

/// The header card: the family name set in the font, its tags and one line of facts
/// ("14 styles · Folder · Not active"), the star, and the Activate pill.
struct FontDetailHeader: View {
    var face: FontFace
    var familyFaces: [FontFace]
    @Environment(AppModel.self) private var model

    var body: some View {
        // Name and actions side by side when there's room; actions under the name otherwise.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 14) {
                identity
                    .frame(minWidth: 320, alignment: .leading)
                actions
            }
            VStack(alignment: .leading, spacing: 12) {
                identity
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    actions
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(RoundedRectangle(cornerRadius: Ink.cardRadius, style: .continuous).fill(Palette.surface))
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 6) {
            FontPreviewText(face: face, text: face.familyName, size: 34)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 6) {
                if face.category != .other {
                    TileChip(text: face.category.displayName, font: .category(face.category, size: 11.5))
                }
                if familyFaces.contains(where: \.isVariable) { TileChip(text: String(localized: "Variable")) }
                if let license = face.openLicenseTag ?? familyFaces.lazy.compactMap(\.openLicenseTag).first {
                    TileChip(text: license == "OFL" ? "SIL OFL" : license)
                }
                Text(verbatim: facts)
                    .font(.fw(.small))
                    .foregroundStyle(Palette.ink2)
                    .lineLimit(1)
                    .padding(.leading, 2)
            }
        }
        .layoutPriority(1)
    }

    private var actions: some View {
        // Like the cards, the star covers the whole family.
        let isFavorite = familyFaces.contains { model.organization.isFavorite($0.metadataKey) }
        return HStack(spacing: 10) {
            Button {
                model.organization.toggleFavorite(familyFaces.map(\.metadataKey))
            } label: {
                IndexGlyph(isFavorite ? "star.fill" : "star")
            }
            .buttonStyle(IndexIconButtonStyle(size: 36))
            .fwHelp(isFavorite ? "Remove star (⌘D)" : "Star (⌘D)")
            .accessibilityLabel(isFavorite ? "Remove star" : "Star")
            FamilyActivationBar(faces: familyFaces, compact: true)
        }
        .fixedSize()
    }

    /// One state for the family: active if every style is, otherwise the first that isn't.
    static func familyState(_ states: [ActivationState]) -> ActivationState {
        if let first = states.first, states.allSatisfy({ $0 == first }) { return first }
        if states.contains(where: { $0.isActive }) && states.contains(where: { !$0.isActive }) { return .inactive }
        return states.first ?? .inactive
    }

    private var facts: String {
        let styles = familyFaces.count == 1 ? String(localized: "1 style") : String(localized: "\(familyFaces.count) styles")
        let state: String = switch FontDetailHeader.familyState(familyFaces.map { model.activation.state(for: $0) }) {
        case .activeByFontwell: String(localized: "Active")
        case .activeTemporarily: String(localized: "Active until you quit")
        case .protectedSystem: String(localized: "Always available in macOS")
        case .activeExternally: String(localized: "Installed outside Fontwell")
        case .unsupported: String(localized: "Preview only")
        case .unavailable: String(localized: "File unavailable")
        case .conflict: String(localized: "Blocked by a font with the same name")
        case .inactive: String(localized: "Not active")
        }
        // Some styles on and some off: say how many, rather than a single state.
        let states = familyFaces.map { model.activation.state(for: $0) }
        let activeCount = states.filter(\.isActive).count
        if familyFaces.count > 1, activeCount > 0, activeCount < familyFaces.count {
            return [styles, face.location.displayName, String(localized: "\(activeCount) of \(familyFaces.count) active")].joined(separator: " · ")
        }
        return [styles, face.location.displayName, state].joined(separator: " · ")
    }
}

/// The style picker beside the tabs: a white pill showing the current style that opens a
/// Fontwell menu.
private struct StyleMenu: View {
    var face: FontFace
    var familyFaces: [FontFace]
    var onSelectFace: (UUID) -> Void

    var body: some View {
        FWMenu {
            for member in familyFaces {
                FWMenuItem(member.location == face.location ? member.displayStyle : "\(member.displayStyle) · \(member.sourceLabel)",
                           checked: member.id == face.id) { onSelectFace(member.id) }
            }
        } label: {
            Text(face.displayStyle)
        }
        .buttonStyle(PillMenuButtonStyle(fill: Palette.surface))
        .fixedSize()
        .accessibilityLabel("Style")
        .accessibilityValue(face.displayStyle)
    }
}

/// A Fontwell menu's label as a pill with a chevron.
private struct PillMenuButtonStyle: ButtonStyle {
    var fill: Color = Palette.field

    func makeBody(configuration: Configuration) -> some View {
        PillMenuLabel(configuration: configuration, fill: fill)
    }
}

private struct PillMenuLabel: View {
    var configuration: ButtonStyleConfiguration
    var fill: Color
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            configuration.label
                .font(.fw(.body, .medium))
                .lineLimit(1)
            IndexGlyph("chevron.down")
                .glyphSize(10)
        }
        .foregroundStyle(Palette.ink)
        .padding(.horizontal, 14)
        .frame(minHeight: Ink.controlHeight + 4)
        .background(Capsule().fill(configuration.isPressed ? Palette.track : (isHovered ? Palette.hover : fill)))
        .contentShape(Capsule())
        .onHover { isHovered = $0 }
    }
}

/// The window's one primary action, at the bottom: a full-width black pill that activates the
/// family's inactive styles (or deactivates them once all are on), and a white "Until quit" pill
/// for temporary activation. Hidden when nothing can be done (system and installed fonts).
struct FamilyActivationBar: View {
    var faces: [FontFace]
    /// The header version: shorter pills, the shortcut only in the tooltip.
    var compact = false
    @Environment(AppModel.self) private var model

    var body: some View {
        let activatable = faces.filter { $0.format.canActivate && $0.location != .system && $0.location != .adobe }
        let states = activatable.map { model.activation.state(for: $0) }
        let inactive = zip(activatable, states).filter { $0.1 == .inactive || $0.1 == .conflict }.map(\.0)
        let active = zip(activatable, states).filter { $0.1 == .activeByFontwell || $0.1 == .activeTemporarily }.map(\.0)
        let primaryIsDeactivate = inactive.isEmpty && !active.isEmpty
        let count = primaryIsDeactivate ? active.count : inactive.count
        if count > 0 {
            HStack(spacing: 8) {
                Button {
                    Task {
                        if primaryIsDeactivate { await model.activation.deactivate(active) } else { await model.activation.activate(inactive) }
                    }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(primaryIsDeactivate ? "Deactivate" : "Activate")
                        Text(verbatim: "\(count)").font(.fwSerif(compact ? 15 : 17, italic: true))
                        Text(count == 1 ? "style" : "styles")
                        if !compact {
                            Text(verbatim: primaryIsDeactivate ? "⇧⌘R" : "⌘R")
                                .font(.fw(.body, .medium))
                                .opacity(0.55)
                                .padding(.leading, 4)
                        }
                    }
                    .frame(maxWidth: compact ? nil : .infinity)
                }
                .buttonStyle(IndexButtonStyle(kind: .primary, height: compact ? 36 : 44))
                .fwHelp(primaryIsDeactivate ? "Deactivate (⇧⌘R)" : "Activate (⌘R) · Activate Temporarily (⌥⌘R)")
                .accessibilityLabel(primaryIsDeactivate ? Text("Deactivate \(count) styles") : Text("Activate \(count) styles"))
                .accessibilityIdentifier(primaryIsDeactivate ? "deactivate-button" : "activate-button")
                if !inactive.isEmpty {
                    Button("Until quit") { Task { await model.activation.activate(inactive, temporary: true) } }
                        .buttonStyle(IndexButtonStyle(height: compact ? 36 : 44))
                        .fwHelp("Activate until Fontwell quits (⌥⌘R)")
                }
            }
        }
    }
}

/// A white card with the large card radius, for the tabs' content.
private extension View {
    func detailCard(padding: CGFloat = 16) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Ink.cardRadius, style: .continuous).fill(Palette.surface))
    }
}

// MARK: - Styles rail

/// The family's styles down the left of the window, each set in itself. Click a style to show it.
/// A style in its own file has its own switch. Styles that share one file (the named instances
/// of a variable font, or the faces of a collection) can only be turned on and off together,
/// because macOS registers whole files, so they share one switch with a line explaining why.
private struct StylesRail: View {
    var face: FontFace
    var familyFaces: [FontFace]
    var onSelectFace: (UUID) -> Void

    /// Faces grouped by file, in the family's order.
    private var groups: [[FontFace]] {
        var order: [URL] = []
        var byFile: [URL: [FontFace]] = [:]
        for member in familyFaces {
            if byFile[member.fileURL] == nil { order.append(member.fileURL) }
            byFile[member.fileURL, default: []].append(member)
        }
        return order.compactMap { byFile[$0] }
    }

    var body: some View {
        let tint = Palette.cardPastel(for: face.familyName)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Styles").font(.fw(.body, .semibold))
                Spacer()
                Text(verbatim: "\(familyFaces.count)")
                    .font(.fwSerif(16, italic: true))
                    .foregroundStyle(Palette.coralText)
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .accessibilityElement(children: .combine)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(groups, id: \.first?.fileURL) { group in
                        if group.count > 1 {
                            SharedFileSwitch(faces: group)
                        }
                        ForEach(group) { member in
                            StyleRow(member: member, isCurrent: member.id == face.id, tint: tint, showsSwitch: group.count == 1) {
                                onSelectFace(member.id)
                            }
                        }
                    }
                }
            }
        }
        .padding(8)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: Ink.cardRadius, style: .continuous).fill(Palette.surface))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Styles")
    }
}

/// Whether a set of faces can be switched, and whether they're on, from their activation states.
private struct FaceSwitchState {
    var canToggle: Bool
    var isOn: Bool
    var stateTitle: String

    @MainActor init(_ faces: [FontFace], model: AppModel) {
        let states = faces.map { model.activation.state(for: $0) }
        let switchable = faces.allSatisfy { $0.format.canActivate && $0.location != .system && $0.location != .adobe }
            && states.allSatisfy { [ActivationState.inactive, .conflict, .activeByFontwell, .activeTemporarily].contains($0) }
        canToggle = switchable
        isOn = states.allSatisfy { $0 == .activeByFontwell || $0 == .activeTemporarily }
        stateTitle = states.first?.title ?? ""
    }
}

/// A switch that turns faces on or off, ignoring further clicks until the change has landed (a
/// quick second click would otherwise ask again and report "Already active").
private struct FaceSwitch: View {
    var faces: [FontFace]
    var label: Text
    @Environment(AppModel.self) private var model
    @State private var pending: Bool?

    var body: some View {
        let current = FaceSwitchState(faces, model: model)
        Toggle(isOn: Binding(get: { pending ?? current.isOn }, set: { on in
            guard pending == nil else { return }
            pending = on
            Task {
                // One style's switch never pulls in the rest of the family (the "activate the
                // entire family" setting is for the family-wide commands).
                if on { await model.activation.activate(faces, entireFamily: false) } else { await model.activation.deactivate(faces) }
                pending = nil
            }
        })) {
            EmptyView()
        }
        .toggleStyle(IndexSwitchStyle())
        .fixedSize()
        .fwHelp(current.isOn ? "Deactivate" : "Activate")
        .accessibilityLabel(label)
    }
}

/// The shared switch above styles that live in one file.
private struct SharedFileSwitch: View {
    var faces: [FontFace]
    @Environment(AppModel.self) private var model

    var body: some View {
        let state = FaceSwitchState(faces, model: model)
        let isVariable = faces.contains(where: \.isVariable)
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(isVariable ? "One variable font" : "One font file")
                    .font(.fw(.small, .semibold))
                Text(isVariable ? "These \(faces.count) styles turn on and off together." : "These \(faces.count) styles share a file, so they turn on and off together.")
                    .font(.fw(.caption))
                    .foregroundStyle(Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if state.canToggle {
                FaceSwitch(faces: faces, label: Text("All \(faces.count) styles active"))
            } else {
                Text(state.stateTitle)
                    .font(.fw(.caption, .medium))
                    .foregroundStyle(Palette.ink2)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.field))
        .padding(.bottom, 2)
    }
}

/// One style, set in its own face. The current style sits on the family's pastel with a coral
/// ring; a style in its own file has a switch for just that style.
private struct StyleRow: View {
    var member: FontFace
    var isCurrent: Bool
    var tint: Color
    var showsSwitch: Bool
    var onSelect: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        let state = FaceSwitchState([member], model: model)
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        HStack(spacing: 8) {
            Button(action: onSelect) {
                FontPreviewText(face: member, text: member.displayStyle, size: 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(member.displayStyle))
            .accessibilityAddTraits(isCurrent ? [.isSelected, .isButton] : .isButton)
            if showsSwitch {
                if state.canToggle {
                    FaceSwitch(faces: [member], label: Text("\(member.displayStyle) active"))
                } else {
                    Text(state.stateTitle)
                        .font(.fw(.caption, .medium))
                        .foregroundStyle(Palette.ink2)
                        .lineLimit(1)
                }
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .background(shape.fill(isCurrent ? tint : Color.clear))
        .overlay(shape.strokeBorder(isCurrent ? Palette.coral : Color.clear, lineWidth: Ink.emphasis))
    }
}

// MARK: - Specimen tab

/// The specimen: the text sits on the family's pastel and is edited in place, with size,
/// leading, alignment and colours above it, any variation axes under it, and the same line as a
/// waterfall of sizes.
struct SpecimenTab: View {
    var face: FontFace
    @AppStorage(SettingsKey.previewText) private var globalText = PreviewPreset.defaultText
    @State private var text = ""
    @State private var size: Double = 48
    @State private var lineSpacing: Double = 4
    @State private var alignment: TextAlignment = .leading
    @State private var foreground = Palette.ink
    @State private var paper: Color?
    @State private var variations: [UInt32: Double] = [:]
    @FocusState private var textFocused: Bool

    static let waterfallSizes: [CGFloat] = [12, 16, 24, 36, 48, 72]
    /// The axis values of this style (a variable font's named instance), so the sliders start
    /// where the style is rather than at the font's default.
    @State private var instanceValues: [UInt32: Double] = [:]

    private var shownText: String { text.isEmpty ? placeholder : text }
    private var placeholder: String { face.sampleText(for: PreviewPreset.defaultText) }
    private var paperFill: Color { paper ?? Palette.cardPastel(for: face.familyName) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                specimenCard
                if !face.axes.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        IndexLabel("Variation axes")
                        VariationAxesEditor(axes: face.axes, values: $variations, resetValues: instanceValues)
                    }
                    .detailCard()
                }
                waterfall
            }
        }
        .onAppear {
            text = globalText.isEmpty ? "" : face.sampleText(for: globalText)
            loadInstanceValues()
        }
        .onChange(of: face.id) { _, _ in loadInstanceValues() }
    }

    private func loadInstanceValues() {
        var values: [UInt32: Double] = [:]
        if !face.axes.isEmpty,
           let descriptor = FontRenderCache.shared.descriptor(fileURL: face.fileURL, faceIndex: face.faceIndex),
           let coordinates = CTFontDescriptorCopyAttribute(descriptor, kCTFontVariationAttribute) as? [NSNumber: NSNumber] {
            for (axis, value) in coordinates { values[axis.uint32Value] = value.doubleValue }
        }
        instanceValues = values
        variations = values
    }

    private var specimenCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { sizeControl; leadingControl; Spacer(minLength: 0); alignControl; colourControls }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 14) { sizeControl; leadingControl }
                    HStack(spacing: 10) { alignControl; colourControls }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            if let font = FontRenderCache.shared.font(for: face, size: size, variations: variations) {
                TextField("Specimen text", text: $text, prompt: Text(verbatim: placeholder), axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(Font(font))
                    .foregroundStyle(foreground)
                    .lineSpacing(lineSpacing)
                    .multilineTextAlignment(alignment)
                    .focused($textFocused)
                    .frame(maxWidth: .infinity, alignment: frameAlignment)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 18)
                    .frame(minHeight: 220, alignment: .topLeading)
                    .accessibilityIdentifier("specimen-text")
            }
            Text(textFocused ? "Typing changes only this window" : "Click the text to type your own")
                .font(.fw(.small))
                .foregroundStyle(Palette.ink2)
                .padding(.horizontal, 20)
                .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Ink.cardRadius, style: .continuous).fill(paperFill))
    }

    private var sizeControl: some View {
        HStack(spacing: 8) {
            Text("Size").font(.fw(.small, .medium)).foregroundStyle(Palette.ink2)
            IndexSlider(value: $size, range: 8...200, width: 110)
                .accessibilityLabel("Size")
                .accessibilityValue("\(Int(size)) points")
            readout(Int(size), unit: "pt")
        }
    }

    private var leadingControl: some View {
        HStack(spacing: 8) {
            Text("Leading").font(.fw(.small, .medium)).foregroundStyle(Palette.ink2)
            IndexSlider(value: $lineSpacing, range: -10...40, width: 80)
                .accessibilityLabel("Leading")
                .accessibilityValue("\(Int(lineSpacing))")
            readout(Int(lineSpacing), unit: nil)
        }
    }

    private var alignControl: some View {
        IndexSegmented(selection: $alignment, options: [(TextAlignment.leading, "Left"), (.center, "Center"), (.trailing, "Right")], height: 26)
            .fixedSize()
            .accessibilityLabel("Alignment")
    }

    private var colourControls: some View {
        HStack(spacing: 6) {
            Text("Text").font(.fw(.small, .medium)).foregroundStyle(Palette.ink2)
            FWColorWell(selection: $foreground, accessibilityLabel: String(localized: "Text colour"))
            Text("Paper").font(.fw(.small, .medium)).foregroundStyle(Palette.ink2)
                .padding(.leading, 4)
            FWColorWell(selection: Binding(get: { paperFill }, set: { paper = $0 }), accessibilityLabel: String(localized: "Paper colour"))
            Button("Reset") {
                foreground = Palette.ink
                paper = nil
            }
            .buttonStyle(IndexButtonStyle(kind: .quiet, height: 26))
            .fwHelp("Reset colours")
            .accessibilityLabel("Reset colours")
        }
        .fixedSize()
    }

    private var waterfall: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Sizes").font(.fw(.body, .semibold)).padding(.bottom, 6)
            ForEach(Self.waterfallSizes, id: \.self) { size in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(verbatim: "\(Int(size))")
                        .font(.fwSerif(14))
                        .foregroundStyle(Palette.coralText)
                        .monospacedDigit()
                        .frame(width: 28, alignment: .trailing)
                    // Wraps rather than ending in "…": every size shows the whole text.
                    FontPreviewText(face: face, text: shownText, size: size, lineLimit: nil, variations: variations)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 8)
                .overlay(alignment: .bottom) { Hairline() }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text("\(Int(size)) points"))
            }
        }
        .detailCard()
        .accessibilityLabel("Waterfall preview")
    }

    /// A number in Fraunces with an optional unit in Geist ("36 pt").
    private func readout(_ value: Int, unit: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(verbatim: "\(value)").font(.fwSerif(15))
            if let unit { Text(verbatim: unit).font(.fw(.small)).foregroundStyle(Palette.ink2) }
        }
        .monospacedDigit()
        .frame(width: 46, alignment: .trailing)
    }

    private var frameAlignment: Alignment {
        switch alignment {
        case .center: .center
        case .trailing: .trailing
        default: .leading
        }
    }
}

struct VariationAxesEditor: View {
    var axes: [VariationAxis]
    @Binding var values: [UInt32: Double]
    /// What Reset Axes returns to: the style's own instance, or the font's defaults.
    var resetValues: [UInt32: Double] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(axes) { axis in
                let span = max(axis.maxValue - axis.minValue, 0.001)
                let isFine = span <= 20
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Text(axis.name).font(.fw(.body, .medium)).lineLimit(1)
                        Text(axis.tag).font(.fwCode(.caption, .medium)).foregroundStyle(Palette.ink3)
                    }
                    .frame(width: 150, alignment: .leading)
                    IndexSlider(value: Binding(get: { values[axis.identifier] ?? axis.defaultValue }, set: { values[axis.identifier] = $0 }),
                                range: axis.minValue...(axis.minValue + span),
                                step: isFine ? span / 100 : 1)
                    Text(String(format: isFine ? "%.2f" : "%.0f", values[axis.identifier] ?? axis.defaultValue))
                        .font(.fwSerif(15))
                        .monospacedDigit()
                        .foregroundStyle(Palette.ink2)
                        .frame(width: 52, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text("\(axis.name) (\(axis.tag))"))
            }
            Button("Reset Axes") { values = resetValues }
                .buttonStyle(IndexButtonStyle(kind: .quiet))
                .disabled(values == resetValues)
        }
    }
}

struct GlyphEntry: Identifiable, Hashable, Sendable {
    var id: Int { Int(glyph) }
    var glyph: CGGlyph
    var scalar: UInt32?
    var name: String?
    var category: String

    var character: String? { scalar.flatMap(Unicode.Scalar.init).map { String(Character($0)) } }
    var codePoint: String? { scalar.map { String(format: "U+%04X", $0) } }
}

enum GlyphCategoryFilter: String, CaseIterable, Identifiable {
    case all, letters, numbers, punctuation, symbols, marks, privateUse, unencoded
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: String(localized: "All")
        case .letters: String(localized: "Letters")
        case .numbers: String(localized: "Numbers")
        case .punctuation: String(localized: "Punctuation")
        case .symbols: String(localized: "Symbols")
        case .marks: String(localized: "Marks")
        case .privateUse: String(localized: "Private Use")
        case .unencoded: String(localized: "Unencoded")
        }
    }
}

enum GlyphLoader {
    static func load(fileURL: URL, faceIndex: Int, includeUnencoded: Bool, limit: Int = 30_000) -> [GlyphEntry] {
        guard let font = FontRenderCache.shared.font(fileURL: fileURL, faceIndex: faceIndex, size: 24) else { return [] }
        let cgFont = CTFontCopyGraphicsFont(font, nil)
        let characterSet = CTFontCopyCharacterSet(font) as CharacterSet
        var entries: [GlyphEntry] = []
        var seen = Set<CGGlyph>()
        for plane in 0..<17 where characterSet.hasMember(inPlane: UInt8(plane)) {
            let start = UInt32(plane) << 16
            for value in start..<(start + 0x10000) {
                guard entries.count < limit, let scalar = Unicode.Scalar(value), characterSet.contains(scalar) else { continue }
                guard let glyph = GlyphRenderer.glyph(for: scalar, in: font) else { continue }
                seen.insert(glyph)
                entries.append(GlyphEntry(glyph: glyph, scalar: value, name: cgFont.name(for: glyph) as String?, category: category(scalar)))
            }
        }
        if includeUnencoded {
            let count = CTFontGetGlyphCount(font)
            for index in 0..<min(count, limit) where !seen.contains(CGGlyph(index)) {
                entries.append(GlyphEntry(glyph: CGGlyph(index), scalar: nil, name: cgFont.name(for: CGGlyph(index)) as String?, category: "unencoded"))
            }
        }
        return entries
    }

    static func category(_ scalar: Unicode.Scalar) -> String {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: "letters"
        case .decimalNumber, .letterNumber, .otherNumber: "numbers"
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation, .finalPunctuation, .otherPunctuation: "punctuation"
        case .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol: "symbols"
        case .nonspacingMark, .spacingMark, .enclosingMark: "marks"
        case .privateUse: "privateUse"
        default: "symbols"
        }
    }
}

struct GlyphsTab: View {
    var face: FontFace
    @AppStorage(SettingsKey.glyphFilter) private var search = ""
    @AppStorage(SettingsKey.glyphCategory) private var categoryRaw = GlyphCategoryFilter.all.rawValue
    @State private var glyphs: [GlyphEntry] = []
    @State private var loading = true
    @State private var selected: GlyphEntry?
    @FocusState private var searchFocused: Bool

    private var category: GlyphCategoryFilter { GlyphCategoryFilter(rawValue: categoryRaw) ?? .all }

    private var filtered: [GlyphEntry] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        return glyphs.filter { entry in
            if category != .all, entry.category != category.rawValue { return false }
            guard !query.isEmpty else { return true }
            if let character = entry.character, character.lowercased() == query { return true }
            if let code = entry.codePoint?.lowercased(), code.contains(query.replacingOccurrences(of: "u+", with: "")) { return true }
            if let name = entry.name?.lowercased(), name.contains(query) { return true }
            if let scalar = entry.scalar.flatMap(Unicode.Scalar.init), let unicodeName = scalar.properties.name?.lowercased(), unicodeName.contains(query) { return true }
            return false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    IndexGlyph("magnifyingglass")
                        .glyphSize(13)
                        .foregroundStyle(Palette.ink2)
                        .accessibilityHidden(true)
                    TextField("Search glyphs, names, U+0041", text: $search)
                        .textFieldStyle(.plain)
                        .focused($searchFocused)
                }
                .indexField(isFocused: searchFocused, height: Ink.controlHeight + 2)
                FWMenu(minWidth: 160) {
                    for option in GlyphCategoryFilter.allCases {
                        FWMenuItem(option.title, checked: option == category) { categoryRaw = option.rawValue }
                    }
                } label: {
                    Text(category.title)
                }
                .buttonStyle(PillMenuButtonStyle())
                .fixedSize()
                .accessibilityLabel("Category")
                .accessibilityValue(category.title)
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)

            if let selected {
                GlyphDetail(face: face, entry: selected)
                    .padding(.horizontal, 14)
            }

            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let items = filtered
                Text("\(items.count) of \(glyphs.count) glyphs")
                    .font(.fw(.small))
                    .foregroundStyle(Palette.ink2)
                    .padding(.horizontal, 14)
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 4)], spacing: 4) {
                        ForEach(items) { entry in
                            GlyphCell(face: face, entry: entry, isSelected: selected == entry)
                                .onTapGesture { selected = entry }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: Ink.cardRadius, style: .continuous).fill(Palette.surface))
        .clipShape(RoundedRectangle(cornerRadius: Ink.cardRadius, style: .continuous))
        .task(id: face.id) {
            loading = true
            let url = face.fileURL
            let index = face.faceIndex
            glyphs = await Task.detached(priority: .userInitiated) { GlyphLoader.load(fileURL: url, faceIndex: index, includeUnencoded: true) }.value
            loading = false
        }
    }
}

/// One glyph in the sheet: a rounded cell, inverted (black cell, white glyph) when selected.
struct GlyphCell: View {
    var face: FontFace
    var entry: GlyphEntry
    var isSelected: Bool
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        GlyphShapeView(face: face, glyph: entry.glyph, size: 26, color: isSelected ? Palette.onPrimary : Palette.ink)
            .frame(width: 44, height: 44)
            .background(shape.fill(isSelected ? Palette.primary : (isHovered ? Palette.hover : Palette.field)))
            .onHover { isHovered = $0 }
            .fwHelp(entry.codePoint.map { "\($0) \(entry.name ?? "")" } ?? (entry.name ?? "Glyph \(entry.glyph)"))
            .accessibilityElement()
            .accessibilityLabel(Text(entry.scalar.flatMap(Unicode.Scalar.init)?.properties.name ?? entry.name ?? "Glyph \(entry.glyph)"))
            .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}

/// Draws a glyph outline (works for unencoded glyphs too).
struct GlyphShapeView: View {
    var face: FontFace?
    var fileURL: URL? = nil
    var faceIndex: Int = 0
    var glyph: CGGlyph
    var size: CGFloat
    var color: Color = Palette.ink

    var body: some View {
        Canvas { context, canvasSize in
            let url = face?.fileURL ?? fileURL
            let index = face?.faceIndex ?? faceIndex
            guard let url, let font = FontRenderCache.shared.font(fileURL: url, faceIndex: index, size: size), let path = CTFontCreatePathForGlyph(font, glyph, nil) else { return }
            let ascent = CTFontGetAscent(font)
            let descent = CTFontGetDescent(font)
            var advance = CGSize.zero
            var g = glyph
            CTFontGetAdvancesForGlyphs(font, .horizontal, &g, &advance, 1)
            let width = max(advance.width, path.boundingBoxOfPath.maxX)
            let x = (canvasSize.width - width) / 2
            let baseline = (canvasSize.height + ascent - descent) / 2
            var transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: x, ty: baseline)
            guard let flipped = path.copy(using: &transform) else { return }
            context.fill(Path(flipped), with: .color(color))
        }
    }
}

struct GlyphDetail: View {
    var face: FontFace
    var entry: GlyphEntry

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            GlyphShapeView(face: face, glyph: entry.glyph, size: 72, color: Palette.ink)
                .frame(width: 96, height: 96)
                .background(Palette.surface)
                .overlay { Rectangle().fill(Palette.border).frame(height: 1).allowsHitTesting(false) }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.scalar.flatMap(Unicode.Scalar.init)?.properties.name?.capitalized ?? entry.name ?? "Glyph \(entry.glyph)")
                    .font(.fw(.body, .semibold))
                    .lineLimit(2)
                if let code = entry.codePoint { Text(code).font(.fwCode(.caption, .semibold)) }
                if let name = entry.name { Text("Glyph name: \(name)").font(.fw(.small)).foregroundStyle(Palette.ink2) }
                Text("Glyph ID: \(entry.glyph) · \(GlyphCategoryFilter(rawValue: entry.category)?.title ?? entry.category)").font(.fw(.small)).foregroundStyle(Palette.ink2)
                HStack(spacing: 6) {
                    if let character = entry.character {
                        Button("Copy Character") { copy(character) }
                        Button("Copy Unicode") { copy(entry.codePoint ?? "") }
                    }
                    Button("Copy SVG") {
                        if let font = FontRenderCache.shared.font(for: face, size: 96), let svg = GlyphRenderer.svgDocument(font: font, glyph: entry.glyph, title: entry.name) {
                            let pasteboard = NSPasteboard.general
                            pasteboard.clearContents()
                            pasteboard.setString(svg, forType: .string)
                            pasteboard.setData(Data(svg.utf8), forType: NSPasteboard.PasteboardType("public.svg-image"))
                        }
                    }
                }
                .buttonStyle(IndexButtonStyle(height: 28))
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .indexBox(radius: Ink.radius + 4, fill: Palette.field)
    }

    private func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }
}

// MARK: - Features tab

struct FeaturesTab: View {
    var face: FontFace
    @AppStorage(SettingsKey.previewText) private var globalText = PreviewPreset.defaultText
    @State private var enabled: [String: Int] = [:]
    @State private var variations: [UInt32: Double] = [:]

    private var toggleable: [String] { face.featureTags.filter { !OpenTypeFeature.alwaysOn.contains($0) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                let sample = globalText.isEmpty ? face.nativeSample?.sentence ?? "Office affluent 1/2 0123 Quick fjord" : face.sampleText(for: globalText)
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 4) {
                        IndexLabel("Default", color: Palette.ink3)
                        FontPreviewText(face: face, text: sample, size: 28, lineLimit: 2)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Rectangle().fill(Palette.border).frame(height: 1).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        IndexLabel("With selected features", color: Palette.ink3)
                        FontPreviewText(face: face, text: sample, size: 28, lineLimit: 2, features: enabled, variations: variations)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .detailCard(padding: 6)

                if toggleable.isEmpty && face.axes.isEmpty {
                    Text("This font doesn't declare optional OpenType features or variation axes.")
                        .foregroundStyle(Palette.ink2)
                        .font(.fw(.body))
                }
                if !toggleable.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        IndexLabel("OpenType features")
                        Spacer()
                        Button("Reset") { enabled = [:] }
                            .buttonStyle(IndexButtonStyle(kind: .quiet))
                            .disabled(enabled.isEmpty)
                    }
                    FlowLayout(spacing: 6) {
                        ForEach(toggleable, id: \.self) { tag in
                            let isOn = enabled[tag] == 1 || (enabled[tag] == nil && defaultOn(tag))
                            Button {
                                enabled[tag] = isOn ? 0 : 1
                            } label: {
                                Text(verbatim: tag)
                            }
                            .buttonStyle(ChipButtonStyle(isOn: isOn))
                            .fwHelp(OpenTypeFeature.displayName(for: tag))
                            .accessibilityLabel(Text(OpenTypeFeature.displayName(for: tag)))
                            .accessibilityAddTraits(.isToggle)
                            .accessibilityValue(isOn ? Text("On") : Text("Off"))
                        }
                    }
                    Text("Hover a feature to see its full name.")
                        .font(.fw(.caption))
                        .foregroundStyle(Palette.ink3)
                    }
                    .detailCard()
                }
                if !face.axes.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        IndexLabel("Variation axes")
                        VariationAxesEditor(axes: face.axes, values: $variations)
                    }
                    .detailCard()
                }
            }
        }
    }

    private func defaultOn(_ tag: String) -> Bool {
        ["kern", "liga", "calt", "clig"].contains(tag)
    }
}

// MARK: - Info tab

/// Every fact about the face as ruled label | value tables, one per section. Empty facts are
/// left out; values can be selected and copied.
struct InfoTab: View {
    var face: FontFace
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var details: FontFaceDetails?
    @State private var owners: Set<ClaimOwner> = []

    var body: some View {
        let state = model.activation.state(for: face)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                section("Names", [
                    ("Family", face.familyName),
                    ("Style", face.displayStyle),
                    ("Full Name", face.fullName),
                    ("PostScript", face.postScriptName),
                    ("Unique Name", details?.uniqueName),
                ])
                VStack(alignment: .leading, spacing: 8) {
                    section("File", [
                        ("Format", face.format.displayName),
                        ("Face Index", "\(face.faceIndex)"),
                        ("Size", face.fileSize.formattedBytes),
                        ("Location", face.location.displayName),
                        ("Path", face.fileURL.path),
                        ("Checksum", face.fingerprint.map { String($0.prefix(16)) + "…" }),
                    ])
                    HStack(spacing: 6) {
                        Button("Reveal in Finder") { model.reveal([face]) }
                        Button("Copy Path") { model.copyPaths([face]) }
                    }
                    .buttonStyle(IndexButtonStyle(height: 28))
                }
                VStack(alignment: .leading, spacing: 8) {
                    section("Activation", [
                        ("Status", state.title),
                        ("Held by", owners.isEmpty ? nil : owners.map(\.title).sorted().joined(separator: ", ")),
                    ])
                    Text(state.detail).font(.fw(.caption)).foregroundStyle(Palette.ink2)
                }
                section("Design", [
                    ("Category", model.organization.categoryOverrides[face.metadataKey].map { "\($0.displayName) (corrected)" } ?? face.category.displayName),
                    ("Weight", "\(face.weightClass)"),
                    ("Width", "\(face.widthClass)"),
                    ("Italic", face.isItalic ? String(localized: "Yes") : String(localized: "No")),
                    ("Monospaced", face.isMonospaced ? String(localized: "Yes") : String(localized: "No")),
                    ("Variable", face.isVariable ? face.axes.map(\.tag).joined(separator: ", ") : String(localized: "No")),
                    ("Glyphs", "\(face.glyphCount)"),
                    ("x-Height", face.xHeightRatio.map { String(format: "%.0f%% of em", $0 * 100) }),
                    ("Units/Em", details?.unitsPerEm.map(String.init)),
                ])
                section("Coverage", [
                    ("Scripts", face.scripts.isEmpty ? nil : face.scripts.joined(separator: ", ")),
                    ("Languages", face.languages.isEmpty ? nil : "\(face.languages.count): " + face.languages.prefix(40).joined(separator: ", ") + (face.languages.count > 40 ? "…" : "")),
                ])
                section("Organization", [
                    ("Tags", model.organization.tags(for: face.metadataKey).map { model.organization.tagPath($0.id) }.joined(separator: ", ")),
                    ("Sets", model.libraries.allSets.values.filter { $0.members.contains { $0.postScriptName == face.postScriptName } }.map(\.name).sorted().joined(separator: ", ")),
                    ("Uses", model.organization.usage[face.metadataKey].map { "\($0.count) · last \($0.lastUsed.formatted(date: .abbreviated, time: .omitted))" }),
                    ("Added", face.dateAdded.formatted(date: .abbreviated, time: .shortened)),
                    ("Modified", face.dateModified.formatted(date: .abbreviated, time: .shortened)),
                ])
                VStack(alignment: .leading, spacing: 8) {
                    section("Legal", [
                        ("Version", face.version),
                        ("Designer", face.designer),
                        ("Manufacturer", face.manufacturer),
                        ("Vendor ID", details?.vendorID),
                        ("Copyright", details?.copyright),
                        ("Trademark", details?.trademark),
                        ("Embedding", details?.embedding),
                        ("License", face.licenseSummary),
                    ])
                    if let urlString = details?.licenseURL, let url = URL(string: urlString), url.scheme?.hasPrefix("http") == true {
                        Button("License Website") { openURL(url) }
                            .buttonStyle(IndexButtonStyle(kind: .quiet))
                            .accessibilityAddTraits(.isLink)
                    }
                    if let license = details?.licenseText {
                        DisclosureGroup {
                            Text(license).font(.fw(.caption)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 4)
                        } label: {
                            IndexLabel("License text", color: Palette.ink)
                        }
                    }
                    if let description = details?.descriptionText {
                        DisclosureGroup {
                            Text(description).font(.fw(.caption)).textSelection(.enabled)
                                .padding(.top, 4)
                        } label: {
                            IndexLabel("Description", color: Palette.ink)
                        }
                    }
                }
            }
            .padding(.bottom, 4)
        }
        .task(id: face.id) {
            details = await model.catalog.details(for: face.id)
            owners = await model.activation.service.owners(of: face.fileURL.path)
        }
    }

    /// A section heading over a fact table; facts with no value are left out.
    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ facts: [(LocalizedStringKey, String?)]) -> some View {
        let rows = facts.compactMap { fact -> (label: LocalizedStringKey, value: String)? in
            guard let value = fact.1, !value.isEmpty else { return nil }
            return (fact.0, value)
        }
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                IndexLabel(title)
                FactTable(rows: rows, labelWidth: 96)
            }
        }
    }
}
