import SwiftUI

/// Import into a managed library: choose destination and policies, review what will happen to
/// every file (new, duplicate, newer/older version, unreadable), then import transactionally.
struct ImportSheet: View {
    var request: AppModel.ImportRequest
    @Environment(AppModel.self) private var model
    @Environment(\.fwDismiss) private var dismiss

    @State private var candidates: [ImportCandidate] = []
    @State private var preparing = true
    @State private var prepared = 0
    @State private var total = 0
    @State private var destination: UUID?
    @State private var newLibraryName = String(localized: "My Fonts")
    @State private var destinationSet: UUID?
    @State private var options = ImportOptions()
    @State private var importing = false
    @State private var prepareTask: Task<Void, Never>?
    @State private var summary: BatchResult?
    @FocusState private var nameFocused: Bool

    private var planned: [PlannedImport] {
        let existing = destination.flatMap { model.libraries.contents[$0]?.fonts } ?? []
        var effective = options
        effective.destinationLibrary = destination
        return ImportPlanner.plan(candidates, existing: existing, options: effective)
    }

    var body: some View {
        FWSheetCard(width: 640) {
            VStack(alignment: .leading, spacing: 16) {
                header
                if let summary {
                    ResultSummaryView(result: summary)
                    HStack {
                        Spacer()
                        Button("Done") { dismiss() }
                            .buttonStyle(IndexButtonStyle(kind: .primary))
                            .keyboardShortcut(.defaultAction)
                    }
                } else if preparing {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Inspecting \(total) files…").foregroundStyle(Palette.ink2)
                        FWProgressBar(fraction: Double(prepared) / Double(max(total, 1)))
                            .accessibilityLabel("Progress")
                            .accessibilityValue(Text("\(prepared) of \(total)"))
                        HStack {
                            Spacer()
                            Button("Cancel") {
                                prepareTask?.cancel()
                                dismiss()
                            }
                            .buttonStyle(IndexButtonStyle(kind: .secondary))
                            .keyboardShortcut(.cancelAction)
                        }
                    }
                    .frame(minHeight: 120)
                } else {
                    optionsForm
                    plannedList
                    footer
                }
            }
            .padding(22)
        }
        // The review list scrolls inside; the card shrinks with a short window.
        .frame(maxHeight: summary == nil && !preparing ? 640 : nil)
        .task {
            destination = request.destinationLibrary ?? model.libraries.writableLibraries.first?.id
            destinationSet = request.destinationSet
            let defaults = UserDefaults.fontwell
            options.skipExactDuplicates = defaults.bool(SettingsKey.importSkipDuplicates, default: true)
            options.collisionPolicy = CollisionPolicy(rawValue: defaults.string(forKey: SettingsKey.importCollisionPolicy) ?? "") ?? .keepBoth
            options.activateAfterImport = defaults.bool(SettingsKey.importActivate, default: false)
            options.createSetsFromFolders = defaults.bool(SettingsKey.importCreateSets, default: true)
            let urls = request.urls
            let sniff = request.isMigration
            total = ImportPreparer.sources(from: urls, sniffExtensionless: sniff).count
            prepareTask = Task {
                let result = await ImportPreparer.prepare(urls, sniffExtensionless: sniff) { done, _ in
                    Task { @MainActor in prepared = done }
                }
                if Task.isCancelled { return }
                candidates = result
                preparing = false
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            if request.isMigration {
                SheetTitle(light: String(localized: "Migration"), bold: String(localized: "assistant"))
            } else {
                SheetTitle(light: String(localized: "Import"), bold: String(localized: "fonts"))
            }
            if request.isMigration {
                Text("Fontwell imports the font files it finds and keeps their folder structure as sets. Tags, activation state and other metadata stored in another app's private database can't be read reliably, so they aren't migrated.")
                    .font(.fw(.body))
                    .foregroundStyle(Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Fonts are copied into a portable library. The originals aren't changed.")
                    .font(.fw(.body))
                    .foregroundStyle(Palette.ink2)
            }
        }
    }

    private var destinationTitle: String {
        if let destination, let library = model.libraries.writableLibraries.first(where: { $0.id == destination }) { return library.name }
        return String(localized: "New Library…")
    }

    private var setTitle: String {
        guard let destination, let destinationSet, let set = model.libraries.contents[destination]?.sets.first(where: { $0.id == destinationSet }) else { return String(localized: "None") }
        return set.name
    }

    private var optionsForm: some View {
        VStack(spacing: 0) {
            SheetRow("Destination") {
                let libraries = model.libraries.writableLibraries
                let current = destination
                FWMenu {
                    for library in libraries {
                        FWMenuItem(library.name, checked: current == library.id) { destination = library.id }
                    }
                    FWMenuDivider()
                    FWMenuItem(String(localized: "New Library…"), checked: current == nil) { destination = nil }
                } label: {
                    menuLabel(destinationTitle)
                }
                .buttonStyle(FWFieldButtonStyle())
                .fixedSize()
                .accessibilityLabel("Destination")
                .accessibilityValue(destinationTitle)
                .accessibilityIdentifier("import-destination")
            }
            if destination == nil {
                SheetRow("Name") {
                    TextField("New library name", text: $newLibraryName)
                        .textFieldStyle(.plain)
                        .focused($nameFocused)
                        .fwField(isFocused: nameFocused)
                        .frame(maxWidth: 260)
                }
            } else if let destination {
                SheetRow("Add to Set") {
                    let sets = model.libraries.contents[destination]?.sets.sorted { $0.name < $1.name } ?? []
                    let current = destinationSet
                    FWMenu {
                        FWMenuItem(String(localized: "None"), checked: current == nil) { destinationSet = nil }
                        FWMenuDivider()
                        for set in sets {
                            FWMenuItem(set.name, checked: current == set.id) { destinationSet = set.id }
                        }
                    } label: {
                        menuLabel(setTitle)
                    }
                    .buttonStyle(FWFieldButtonStyle())
                    .fixedSize()
                    .accessibilityLabel("Add to Set")
                    .accessibilityValue(setTitle)
                }
            }
            SheetRow(nil) {
                Toggle("Create nested sets from folders", isOn: $options.createSetsFromFolders).toggleStyle(IndexSwitchStyle())
            }
            SheetRow(nil) {
                Toggle("Skip exact duplicates", isOn: $options.skipExactDuplicates).toggleStyle(IndexSwitchStyle())
            }
            SheetRow("Same name, different file") {
                FWPicker(selection: $options.collisionPolicy, options: CollisionPolicy.allCases.map { ($0, $0.title) },
                         accessibilityLabel: String(localized: "Same name, different file"))
                    .fixedSize()
            }
            SheetRow(nil, isLast: true) {
                Toggle("Activate imported fonts", isOn: $options.activateAfterImport).toggleStyle(IndexSwitchStyle())
            }
        }
        .padding(.vertical, 2)
        .indexBox(radius: Ink.cardRadius, fill: Palette.paper)
    }

    /// A menu pill's label: the current choice and a chevron.
    private func menuLabel(_ title: String) -> some View {
        HStack(spacing: 6) {
            Text(verbatim: title)
            IndexGlyph("chevron.down", size: 9)
        }
    }

    private var plannedList: some View {
        let plan = planned
        let accepted = plan.filter { $0.disposition.isAccepted }.count
        return VStack(alignment: .leading, spacing: 6) {
            (Text(verbatim: "\(accepted)").font(.fw(.title3, .semibold)).foregroundStyle(Palette.ink)
                + Text(" of \(plan.count) files will be imported").font(.fw(.small)).foregroundStyle(Palette.ink2))
                .padding(.leading, 6)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(plan.enumerated()), id: \.element.candidate.sourceURL) { index, item in
                        HStack(spacing: 10) {
                            IndexGlyph(symbol(for: item.disposition))
                                .foregroundStyle(color(for: item.disposition))
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.candidate.faces.first.map { "\($0.familyName) \($0.styleName)" } ?? item.candidate.sourceURL.lastPathComponent)
                                    .font(.fw(.body, .medium))
                                    .lineLimit(1)
                                Text("\(item.candidate.sourceURL.lastPathComponent) · \(item.candidate.format.shortName)\(item.candidate.faces.count > 1 ? " · \(item.candidate.faces.count) faces" : "")")
                                    .font(.fw(.caption)).foregroundStyle(Palette.ink2).lineLimit(1)
                            }
                            Spacer()
                            Text(item.disposition.summary).font(.fw(.caption)).foregroundStyle(Palette.ink2).lineLimit(2).multilineTextAlignment(.trailing)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .overlay(alignment: .bottom) { if index < plan.count - 1 { Hairline().padding(.horizontal, 16) } }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.vertical, 4)
            }
            .frame(maxHeight: .infinity)
            .indexBox(radius: Ink.cardRadius, fill: Palette.paper)
        }
    }

    private var footer: some View {
        HStack {
            if importing {
                FWSpinner()
                Text("Importing…").foregroundStyle(Palette.ink2)
            }
            Spacer()
            Button("Cancel") { dismiss() }
                .buttonStyle(IndexButtonStyle(kind: .secondary))
                .keyboardShortcut(.cancelAction)
            Button("Import") { Task { await runImport() } }
                .buttonStyle(IndexButtonStyle(kind: .primary))
                .keyboardShortcut(.defaultAction)
                .disabled(importing || planned.allSatisfy { !$0.disposition.isAccepted } || (destination == nil && newLibraryName.trimmingCharacters(in: .whitespaces).isEmpty))
                .accessibilityIdentifier("confirm-import")
        }
    }

    private func runImport() async {
        importing = true
        defer { importing = false }
        var libraryID = destination
        if libraryID == nil {
            libraryID = await model.libraries.createLibrary(name: newLibraryName)
        }
        guard let libraryID else { return }
        var effective = options
        effective.destinationLibrary = libraryID
        effective.destinationSet = destinationSet
        let existing = model.libraries.contents[libraryID]?.fonts ?? []
        let plan = ImportPlanner.plan(candidates, existing: existing, options: effective)
        guard let result = await model.libraries.importPrepared(plan, options: effective) else { return }
        var batch = BatchResult(title: request.isMigration ? String(localized: "Migration") : String(localized: "Import"))
        batch.succeeded = result.added.map(\.originalFileName)
        for item in plan where !item.disposition.isAccepted {
            switch item.disposition {
            case .rejected(let reason):
                batch.failed.append(.init(name: item.candidate.sourceURL.lastPathComponent, reason: reason))
            default:
                batch.skipped.append(.init(name: item.candidate.sourceURL.lastPathComponent, reason: item.disposition.summary))
            }
        }
        if result.cancelled {
            batch.failed.append(.init(name: String(localized: "Import"), reason: String(localized: "Cancelled. Nothing was added to the library.")))
        }
        if !result.createdSets.isEmpty {
            batch.succeeded.append(String(localized: "Created \(result.createdSets.count) sets"))
        }
        if effective.activateAfterImport, !result.added.isEmpty {
            let hashes = Set(result.added.map(\.sha256))
            let faces = model.catalog.faces.values.filter { $0.location == .library(libraryID) && hashes.contains($0.fingerprint ?? "") }
            let activation = await model.activation.activate(Array(faces), presentResult: false)
            batch.skipped += activation.failed.map { .init(name: $0.name, reason: String(localized: "Imported but not activated: \($0.reason)")) }
        }
        model.organization.recordUse(result.added.flatMap { record in record.faces.map { FaceKey(postScriptName: $0.postScriptName, fingerprint: record.sha256) } })
        summary = batch
    }

    private func symbol(for disposition: ImportDisposition) -> String {
        switch disposition {
        case .add: "plus.circle.fill"
        case .skipExactDuplicate, .skipDuplicateInBatch: "square.on.square"
        case .newerVersion: "arrow.up.circle"
        case .olderVersion: "arrow.down.circle"
        case .sameNameDifferentBinary: "exclamationmark.2"
        case .replace: "arrow.triangle.2.circlepath"
        case .skipCollision: "minus.circle"
        case .rejected: "xmark.octagon"
        }
    }

    private func color(for disposition: ImportDisposition) -> Color {
        switch disposition {
        case .add, .replace: Palette.success
        case .rejected: Palette.critical
        case .sameNameDifferentBinary, .newerVersion, .olderVersion: Palette.warning
        default: Palette.ink3
        }
    }
}

/// Summary of a batch with exact partial-success details, as ruled groups.
struct ResultSummaryView: View {
    var result: BatchResult

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(result.summary, glyph: result.isCompleteSuccess ? "checkmark.circle.fill" : (result.failed.isEmpty ? "info.circle.fill" : "exclamationmark.triangle.fill"))
                .font(.fw(.body, .semibold))
                .foregroundStyle(result.failed.isEmpty ? Palette.success : Palette.warning)
                .accessibilityIdentifier("result-summary")
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !result.failed.isEmpty {
                        group("Not completed (\(result.failed.count))", items: result.failed.map { ($0.name, $0.reason) })
                    }
                    if !result.skipped.isEmpty {
                        group("Skipped (\(result.skipped.count))", items: result.skipped.map { ($0.name, $0.reason) })
                    }
                    if !result.succeeded.isEmpty {
                        group("Done (\(result.succeeded.count))", items: result.succeeded.map { ($0, nil) })
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .indexBox(radius: Ink.cardRadius, fill: Palette.paper)
            .frame(minHeight: 180, maxHeight: 360)
        }
    }

    private func group(_ title: LocalizedStringKey, items: [(name: String, reason: String?)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            IndexLabel(title)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name).font(.fw(.body, .medium))
                        if let reason = item.reason {
                            Text(reason).font(.fw(.caption)).foregroundStyle(Palette.ink2)
                        }
                    }
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .bottom) { if index < items.count - 1 { Hairline() } }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// Sheet shown for batch operations the user initiated when not everything succeeded.
struct BatchResultSheet: View {
    var result: BatchResult
    @Environment(\.fwDismiss) private var dismiss

    var body: some View {
        FWSheetCard(width: 520) {
            VStack(alignment: .leading, spacing: 16) {
                SheetTitle(light: result.title, bold: String(localized: "results"))
                ResultSummaryView(result: result)
                HStack {
                    Button("Copy Details") {
                        let lines = result.failed.map { "Failed: \($0.name): \($0.reason)" } + result.skipped.map { "Skipped: \($0.name): \($0.reason)" } + result.succeeded.map { "Done: \($0)" }
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
                    }
                    .buttonStyle(IndexButtonStyle(kind: .quiet))
                    Spacer()
                    Button("OK") { dismiss() }
                        .buttonStyle(IndexButtonStyle(kind: .primary))
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(22)
        }
    }
}

// MARK: - Sheet parts

/// A row in a white settings card: a label on the leading side and its control, with a thin
/// rule underneath unless it's the last row. A nil label lets the control (a switch) span.
private struct SheetRow<Control: View>: View {
    var label: LocalizedStringKey?
    var isLast = false
    @ViewBuilder var control: Control

    init(_ label: LocalizedStringKey?, isLast: Bool = false, @ViewBuilder control: () -> Control) {
        self.label = label
        self.isLast = isLast
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 12) {
            if let label {
                Text(label).font(.fw(.body))
                Spacer(minLength: 12)
            }
            control
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 46)
        .overlay(alignment: .bottom) { if !isLast { Hairline().padding(.horizontal, 18) } }
    }
}
