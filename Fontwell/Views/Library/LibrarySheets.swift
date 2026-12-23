import SwiftUI

/// Resolves sync-service conflict copies. Nothing is overwritten until the user chooses.
struct ConflictResolverSheet: View {
    var libraryID: UUID
    @Environment(AppModel.self) private var model
    @Environment(\.fwDismiss) private var dismiss

    var body: some View {
        let conflicts = model.libraries.contents[libraryID]?.conflicts ?? []
        FWSheetCard(width: 640) {
            VStack(alignment: .leading, spacing: 16) {
                SheetHeading(eyebrow: "Library", light: String(localized: "Sync"), bold: String(localized: "conflicts"))
                Text("Your sync service kept two versions of the same record because it was changed on two Macs at once. Choose which to keep. Merging combines set members or tags from both.")
                    .font(.fw(.body))
                    .foregroundStyle(Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                if conflicts.isEmpty {
                    SheetEmptyState(title: "No Conflicts", systemImage: "checkmark.circle", message: "Everything is in sync.")
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(conflicts.enumerated()), id: \.element.id) { index, conflict in
                                VStack(alignment: .leading, spacing: 8) {
                                    IndexLabel(conflict.kind == .set ? "Set" : "Font record")
                                    HStack(alignment: .top, spacing: 8) {
                                        versionBox(title: "This version", summary: conflict.originalSummary, date: conflict.originalModified)
                                        versionBox(title: "Conflicting copy", summary: conflict.conflictSummary, date: conflict.conflictModified)
                                    }
                                    HStack(spacing: 6) {
                                        Button("Keep This Version") { resolve(conflict, .keepOriginal) }
                                        Button("Keep Conflicting Copy") { resolve(conflict, .keepConflict) }
                                        if conflict.kind != .manifest {
                                            Button("Merge Both") { resolve(conflict, .merge) }
                                        }
                                    }
                                    .buttonStyle(IndexButtonStyle(height: 28))
                                }
                                .padding(16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .overlay(alignment: .bottom) { if index < conflicts.count - 1 { Hairline().padding(.horizontal, 16) } }
                            }
                        }
                    }
                    .frame(maxHeight: .infinity)
                    .indexBox(radius: Ink.cardRadius, fill: Palette.paper)
                }
                HStack {
                    Spacer()
                    Button("Done") { dismiss() }
                        .buttonStyle(IndexButtonStyle(kind: .primary))
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(22)
        }
        .frame(minHeight: 320, maxHeight: 500)
    }

    private func versionBox(title: LocalizedStringKey, summary: String, date: Date?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.fw(.caption, .semibold))
            Text(summary).font(.fw(.caption)).fixedSize(horizontal: false, vertical: true)
            if let date { Text(date.formatted(date: .abbreviated, time: .shortened)).font(.fw(.caption)).foregroundStyle(Palette.ink2) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .indexBox(radius: Ink.radius, fill: Palette.surface)
    }

    private func resolve(_ conflict: LibraryConflict, _ choice: ConflictChoice) {
        Task { await model.libraries.resolve(conflict, choice: choice, in: libraryID) }
    }
}

/// The library's recoverable trash.
struct LibraryTrashSheet: View {
    var libraryID: UUID
    @Environment(AppModel.self) private var model
    @Environment(\.fwDismiss) private var dismiss
    @State private var confirmEmpty = false

    var body: some View {
        let items = model.libraries.contents[libraryID]?.trash ?? []
        let libraries = model.libraries
        let libraryID = libraryID
        FWSheetCard(width: 560) {
            VStack(alignment: .leading, spacing: 16) {
                SheetHeading(eyebrow: "Library", light: String(localized: "Library"), bold: String(localized: "trash"))
                Text("Fonts deleted from this library are kept here until you empty the trash. Restoring puts the file and its record back.")
                    .font(.fw(.body))
                    .foregroundStyle(Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                if items.isEmpty {
                    SheetEmptyState(title: "Trash Is Empty", systemImage: "trash", message: "Nothing has been deleted from this library.")
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.record.faces.first.map { "\($0.familyName) \($0.styleName)" } ?? item.record.originalFileName)
                                            .font(.fw(.body, .medium))
                                        Text("\(item.record.originalFileName) · deleted \(item.deletedAt.formatted(.relative(presentation: .named)))")
                                            .font(.fw(.caption))
                                            .foregroundStyle(Palette.ink2)
                                    }
                                    Spacer()
                                    Button("Restore") { Task { await model.libraries.restore(item, in: libraryID) } }
                                        .buttonStyle(IndexButtonStyle(height: 28))
                                }
                                .padding(.horizontal, 18)
                                .padding(.vertical, 10)
                                .overlay(alignment: .bottom) { if index < items.count - 1 { Hairline().padding(.horizontal, 18) } }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .frame(maxHeight: .infinity)
                    .indexBox(radius: Ink.cardRadius, fill: Palette.paper)
                }
                HStack {
                    Button("Empty Trash…", role: .destructive) { confirmEmpty = true }
                        .buttonStyle(FWDestructiveButtonStyle())
                        .disabled(items.isEmpty)
                        .opacity(items.isEmpty ? 0.4 : 1)
                    Spacer()
                    Button("Done") { dismiss() }
                        .buttonStyle(IndexButtonStyle(kind: .primary))
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(22)
        }
        .frame(minHeight: 300, maxHeight: 460)
        .fwDialog(String(localized: "Permanently delete \(items.count) font files from this library?"), isPresented: $confirmEmpty,
                  message: String(localized: "This removes the files from the library package for everyone who shares it. It can't be undone."),
                  actions: [.cancel(), .destructive(String(localized: "Delete Permanently")) { Task { await libraries.emptyTrash(libraryID) } }])
    }
}

/// Create a library in the default location or a chosen (possibly cloud-synced) folder.
struct NewLibrarySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.fwDismiss) private var dismiss
    var onCreated: (UUID) -> Void
    @State private var name = String(localized: "My Fonts")
    @State private var location: URL?
    @FocusState private var nameFocused: Bool

    private func create() {
        let chosenName = name.trimmingCharacters(in: .whitespaces)
        guard !chosenName.isEmpty else { return }
        let chosenLocation = location
        Task {
            if let id = await model.libraries.createLibrary(name: chosenName, at: chosenLocation) { onCreated(id) }
        }
        dismiss()
    }

    var body: some View {
        FWSheetCard(width: 520) {
            VStack(alignment: .leading, spacing: 16) {
                SheetHeading(eyebrow: "Library", light: String(localized: "New"), bold: String(localized: "library"))
                Text("A library is a portable package of font files and organization. Put it in Dropbox, Google Drive, Box, iCloud Drive or a network share to use it on several Macs or with your team.")
                    .font(.fw(.body))
                    .foregroundStyle(Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        Text("Name").font(.fw(.body)).frame(width: 80, alignment: .leading)
                        TextField("Name", text: $name)
                            .textFieldStyle(.plain)
                            .focused($nameFocused)
                            .fwField(isFocused: nameFocused)
                            // Return creates, as the default button would in a system sheet.
                            .onSubmit(create)
                            .fwInitialFocus($nameFocused)
                            .accessibilityIdentifier("new-library-name")
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .overlay(alignment: .bottom) { Hairline().padding(.horizontal, 18) }
                    HStack(spacing: 12) {
                        Text("Location").font(.fw(.body)).frame(width: 80, alignment: .leading)
                        Text(location?.path(percentEncoded: false) ?? String(localized: "Fontwell's Application Support folder"))
                            .font(.fw(.small))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(Palette.ink2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fwHelp(location?.path(percentEncoded: false) ?? "")
                        Button("Choose…") {
                            location = FilePanels.chooseFolder(message: String(localized: "Choose where to create the library."), prompt: String(localized: "Choose"))
                        }
                        .buttonStyle(IndexButtonStyle(height: 28))
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                }
                .indexBox(radius: Ink.cardRadius, fill: Palette.paper)
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }
                        .buttonStyle(IndexButtonStyle(kind: .secondary))
                        .keyboardShortcut(.cancelAction)
                    Button("Create", action: create)
                    .buttonStyle(IndexButtonStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("create-library")
                }
            }
            .padding(22)
        }
    }
}

// MARK: - Sheet parts

/// A sheet's heading: a small label over a mixed-weight title ("New library").
private struct SheetHeading: View {
    var eyebrow: LocalizedStringKey
    var light: String
    var bold: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            IndexLabel(eyebrow)
            SheetTitle(light: light, bold: bold)
        }
    }
}

/// An empty list in a sheet: a white card with an icon in a grey circle, a title and one line.
private struct SheetEmptyState: View {
    var title: LocalizedStringKey
    var systemImage: String
    var message: LocalizedStringKey

    var body: some View {
        VStack(spacing: 8) {
            IndexGlyph(systemImage)
                .glyphSize(22)
                .foregroundStyle(Palette.ink2)
                .frame(width: 52, height: 52)
                .background(Circle().fill(Palette.field))
            Text(title).font(.fw(.title3, .semibold))
            Text(message).font(.fw(.body)).foregroundStyle(Palette.ink2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
        .indexBox(radius: Ink.cardRadius, fill: Palette.paper)
        .accessibilityElement(children: .combine)
    }
}
