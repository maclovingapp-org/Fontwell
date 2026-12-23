import SwiftUI

/// Lists fonts a document needs, with exact matches, ambiguity, alternatives (clearly labeled,
/// never pre-selected) and not-found items. Activates only what the user confirms.
struct MissingFontsSheet: View {
    @State private var session: MissingFontSession
    @Environment(AppModel.self) private var model
    @Environment(\.fwDismiss) private var dismiss

    init(session: MissingFontSession) {
        _session = State(initialValue: session)
    }

    var body: some View {
        FWSheetCard(width: 700) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    IndexLabel(LocalizedStringKey(session.documentName ?? session.appName))
                    SheetTitle(light: String(localized: "Missing"), bold: String(localized: "fonts"))
                    Text(subtitle).font(.fw(.body)).foregroundStyle(Palette.ink2)
                    if let note = session.note {
                        Text(note).font(.fw(.caption)).foregroundStyle(Palette.ink2)
                    }
                }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach($session.resolutions) { $resolution in
                            MissingFontRow(resolution: $resolution)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 12)
                                .overlay(alignment: .bottom) { if resolution.id != session.resolutions.last?.id { Hairline().padding(.horizontal, 18) } }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .indexBox(radius: Ink.cardRadius, fill: Palette.paper)
                .frame(minHeight: 160, idealHeight: min(420, CGFloat(session.resolutions.count) * 110 + 20), maxHeight: .infinity)
                .accessibilityIdentifier("missing-fonts-list")
                HStack {
                    let count = session.resolutions.filter { !$0.ignored && $0.chosen != nil }.count
                    (Text(verbatim: "\(count)").font(.fw(.title3, .semibold)).foregroundStyle(Palette.ink)
                        + Text(count == 1 ? " font will be activated" : " fonts will be activated").font(.fw(.small)).foregroundStyle(Palette.ink2))
                    Spacer()
                    Button("Cancel") {
                        model.integrations.session = nil
                        dismiss()
                    }
                    .buttonStyle(IndexButtonStyle(kind: .secondary))
                    .keyboardShortcut(.cancelAction)
                    Button("Activate") {
                        let current = session
                        Task { await model.integrations.activate(current) }
                        dismiss()
                    }
                    .buttonStyle(IndexButtonStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(count == 0)
                    .accessibilityIdentifier("activate-missing")
                }
            }
            .padding(22)
        }
        .frame(minHeight: 320, maxHeight: 640)
    }

    private var subtitle: String {
        let needed = session.resolutions.count
        let document = session.documentName ?? session.appName
        return String(localized: "\(document) uses \(needed) font\(needed == 1 ? "" : "s") that \(needed == 1 ? "isn't" : "aren't") active.")
    }
}

struct MissingFontRow: View {
    @Binding var resolution: MissingFontResolution
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            IndexGlyph(symbol)
                .foregroundStyle(color)
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(resolution.request.displayName).font(.fw(.body, .semibold))
                if let family = resolution.request.familyName, resolution.request.postScriptName != nil {
                    Text([family, resolution.request.styleName].compactMap { $0 }.joined(separator: " ")).font(.fw(.caption)).foregroundStyle(Palette.ink2)
                }
                Text(stateText).font(.fw(.caption, .medium)).foregroundStyle(color)
                if !resolution.candidates.isEmpty && !resolution.ignored {
                    let binding = $resolution
                    let chosen = resolution.chosen
                    let candidates = resolution.candidates
                    FWMenu(minWidth: 320) {
                        FWMenuItem(String(localized: "Don't activate"), checked: chosen == nil) { binding.wrappedValue.chosen = nil }
                        FWMenuDivider()
                        for candidate in candidates {
                            FWMenuItem(label(candidate), checked: chosen == candidate.faceID, enabled: candidate.canActivate) {
                                binding.wrappedValue.chosen = candidate.faceID
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Text(verbatim: chosenTitle)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            IndexGlyph("chevron.down", size: 9)
                        }
                        .frame(maxWidth: .infinity, minHeight: Ink.controlHeight)
                    }
                    .buttonStyle(FWFieldButtonStyle())
                    .frame(maxWidth: 480, alignment: .leading)
                    .accessibilityLabel("Use")
                    .accessibilityValue(chosenTitle)
                    if let chosen = resolution.chosen, let face = model.catalog.face(chosen) {
                        FontPreviewText(face: face, text: resolution.request.displayName, size: 18)
                    }
                    Toggle("Remember this choice for this document", isOn: $resolution.remember)
                        .toggleStyle(IndexCheckboxStyle())
                        .font(.fw(.caption))
                        .disabled(resolution.chosen == nil)
                }
            }
            Spacer()
            Toggle("Ignore once", isOn: $resolution.ignored)
                .toggleStyle(IndexCheckboxStyle())
                .font(.fw(.caption))
        }
        .accessibilityElement(children: .contain)
    }

    private var chosenTitle: String {
        guard let chosen = resolution.chosen, let candidate = resolution.candidates.first(where: { $0.faceID == chosen }) else { return String(localized: "Don't activate") }
        return label(candidate)
    }

    private func label(_ candidate: MissingFontCandidate) -> String {
        var parts = [candidate.name, candidate.quality.title, candidate.source]
        if let version = candidate.version { parts.append("v\(version)") }
        if let reason = candidate.reason { parts.append(reason) }
        return parts.joined(separator: " · ")
    }

    private var stateText: String {
        switch resolution.state {
        case .alreadyAvailable: String(localized: "Already available")
        case .uniqueExact: String(localized: "Exact match found")
        case .ambiguous: String(localized: "Several different files match. Choose one.")
        case .alternativesOnly: String(localized: "No exact match. Alternatives are listed but not selected.")
        case .notFound: String(localized: "Not found in your fonts")
        }
    }

    private var symbol: String {
        switch resolution.state {
        case .alreadyAvailable, .uniqueExact: "checkmark.circle.fill"
        case .ambiguous: "questionmark.circle.fill"
        case .alternativesOnly: "exclamationmark.triangle.fill"
        case .notFound: "xmark.circle.fill"
        }
    }

    private var color: Color {
        switch resolution.state {
        case .alreadyAvailable, .uniqueExact: Palette.success
        case .ambiguous, .alternativesOnly: Palette.warning
        case .notFound: Palette.critical
        }
    }
}
