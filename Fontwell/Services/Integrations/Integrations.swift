import AppKit
import CoreText
import Foundation

enum IntegrationCapability: String, Sendable, Hashable, CaseIterable {
    case missingFonts
    case applyFont

    var title: String {
        switch self {
        case .missingFonts: String(localized: "Missing fonts")
        case .applyFont: String(localized: "Apply font")
        }
    }
}

enum IntegrationPermission: String, Sendable {
    case automation
    case plugin
    case documentParsing
    case none

    var title: String {
        switch self {
        case .automation: String(localized: "Automation (Apple Events)")
        case .plugin: String(localized: "Plug-in")
        case .documentParsing: String(localized: "Reads the saved document")
        case .none: String(localized: "None")
        }
    }
}

/// How much of an integration has actually been proven. The UI never claims more than this.
enum IntegrationVerification: String, Sendable {
    /// Code path implemented and exercised against the real app on a Mac during development.
    case verified
    /// Implemented and covered by fixture tests, but not exercised against the live app.
    case implemented
    /// The app has no public automation surface Fontwell can use; a connector would be needed.
    case connectorRequired
    /// Only the manual "Check Document…" workflow is available.
    case manualCheckOnly

    var title: String {
        switch self {
        case .verified: String(localized: "Verified")
        case .implemented: String(localized: "Implemented (not verified on this Mac)")
        case .connectorRequired: String(localized: "Connector required")
        case .manualCheckOnly: String(localized: "Manual check only")
        }
    }
}

struct IntegrationDescriptor: Identifiable, Sendable, Hashable {
    var id: String
    var name: String
    var bundleIdentifiers: [String]
    var supportedVersions: String
    var capabilities: Set<IntegrationCapability>
    var permission: IntegrationPermission
    var mechanism: String
    var limitations: String
    var verification: IntegrationVerification
    var documentExtensions: [String] = []
}

/// Result of scanning an app's front document.
struct MissingFontScan: Sendable {
    var appName: String
    var documentName: String?
    var documentPath: String?
    var requests: [MissingFontRequest]
    var note: String?
}

struct ApplyFontRequest: Sendable {
    var postScriptName: String
    var familyName: String
    var styleName: String
    var fullName: String
}

protocol IntegrationAdapter: Sendable {
    var descriptor: IntegrationDescriptor { get }
    func scanFrontDocument() async throws -> MissingFontScan
    func applyFont(_ request: ApplyFontRequest) async throws -> String
}

extension IntegrationAdapter {
    func scanFrontDocument() async throws -> MissingFontScan {
        throw AppleScriptError.scriptFailed(String(localized: "\(descriptor.name) doesn't support missing-font detection in Fontwell."))
    }
    func applyFont(_ request: ApplyFontRequest) async throws -> String {
        throw AppleScriptError.scriptFailed(String(localized: "\(descriptor.name) doesn't support Apply Font in Fontwell."))
    }

    /// Converts parsed document references into requests for fonts that are not currently
    /// available to apps. Embedded PDF fonts are skipped.
    func requests(from references: [DocumentFontReference], appName: String, document: String?) -> [MissingFontRequest] {
        let available = CoreTextRegistrar().availablePostScriptNames()
        let families = Set(((CTFontManagerCopyAvailableFontFamilyNames() as? [String]) ?? []).map { $0.lowercased() })
        return references.compactMap { reference in
            if reference.isEmbedded { return nil }
            if let ps = reference.postScriptName, available.contains(ps) { return nil }
            if reference.postScriptName == nil, let family = reference.familyName, families.contains(family.lowercased()) || available.contains(family) || CoreTextRegistrar().activeURL(forFullName: family) != nil { return nil }
            return MissingFontRequest(postScriptName: reference.postScriptName, familyName: reference.familyName, styleName: reference.styleName, sourceApp: appName, document: document)
        }
    }
}

// MARK: - Document-backed Apple Events adapters

/// Gets the saved front document's path over Apple Events, then parses the file.
struct DocumentPathAdapter: IntegrationAdapter {
    var descriptor: IntegrationDescriptor
    var pathScript: String
    var applyScript: String?
    var runner = AppleScriptRunner()

    func scanFrontDocument() async throws -> MissingFontScan {
        let output = try await runner.run(pathScript)
        if output.isEmpty { throw AppleScriptError.scriptFailed(String(localized: "No document is open in \(descriptor.name).")) }
        if output == "UNSAVED" { throw AppleScriptError.scriptFailed(String(localized: "Save the document first. Fontwell reads fonts from the saved file.")) }
        let url = URL(fileURLWithPath: output)
        let references = try DocumentFontParser.fonts(in: url)
        return MissingFontScan(appName: descriptor.name, documentName: url.lastPathComponent, documentPath: url.path, requests: requests(from: references, appName: descriptor.name, document: url.path), note: String(localized: "Based on the last saved version of the document."))
    }

    func applyFont(_ request: ApplyFontRequest) async throws -> String {
        guard let applyScript else { throw AppleScriptError.scriptFailed(String(localized: "\(descriptor.name) doesn't support Apply Font.")) }
        let style = request.styleName.lowercased()
        let bold = style.contains("bold") ? "1" : "0"
        let italic = style.contains("italic") || style.contains("oblique") ? "1" : "0"
        let isRIBBI = ["regular", "bold", "italic", "bold italic", "oblique", "bold oblique", ""].contains(style)
        let name = isRIBBI ? request.familyName : request.fullName
        return try await runner.run(applyScript, arguments: [name, bold, italic, request.postScriptName])
    }
}

/// iWork and Pixelmator Pro: apply a PostScript name to the selected text objects/layers.
struct SelectionFontAdapter: IntegrationAdapter {
    var descriptor: IntegrationDescriptor
    var applyScript: String
    var scanScript: String?
    var runner = AppleScriptRunner()

    func applyFont(_ request: ApplyFontRequest) async throws -> String {
        try await runner.run(applyScript, arguments: [request.postScriptName])
    }

    func scanFrontDocument() async throws -> MissingFontScan {
        guard let scanScript else { throw AppleScriptError.scriptFailed(String(localized: "\(descriptor.name) supports a manual check only. Use File › Check Document for Missing Fonts…")) }
        let output = try await runner.run(scanScript)
        let lines = output.split(separator: "\n").map(String.init)
        let document = lines.first
        let names = Set(lines.dropFirst().filter { !$0.isEmpty && $0 != "missing value" })
        let references = names.sorted().map { DocumentFontReference(postScriptName: $0, familyName: nil) }
        return MissingFontScan(appName: descriptor.name, documentName: document, documentPath: nil, requests: requests(from: references, appName: descriptor.name, document: document), note: nil)
    }
}

/// Adobe apps that expose ExtendScript through the `do javascript` Apple Event.
struct ExtendScriptAdapter: IntegrationAdapter {
    var descriptor: IntegrationDescriptor
    var scanJavaScript: String
    var applyJavaScript: String?
    var runner = AppleScriptRunner(timeout: 20)

    private func appleScript(for javascript: String) -> String {
        let bundle = descriptor.bundleIdentifiers.first ?? ""
        return """
        on run argv
            tell application id "\(bundle)"
                return do javascript (item 1 of argv) with arguments (rest of argv)
            end tell
        end run
        """
    }

    func scanFrontDocument() async throws -> MissingFontScan {
        let output = try await runner.run(appleScript(for: scanJavaScript), arguments: [scanJavaScript])
        let parsed = Self.parseScanOutput(output)
        return MissingFontScan(appName: descriptor.name, documentName: parsed.document, documentPath: nil, requests: requests(from: parsed.references, appName: descriptor.name, document: parsed.document), note: nil)
    }

    func applyFont(_ request: ApplyFontRequest) async throws -> String {
        guard let applyJavaScript else { throw AppleScriptError.scriptFailed(String(localized: "\(descriptor.name) doesn't support Apply Font.")) }
        return try await runner.run(appleScript(for: applyJavaScript), arguments: [applyJavaScript, request.postScriptName, request.familyName, request.styleName])
    }

    /// Output format: first line is the document name; following lines are
    /// `postScriptName<TAB>family<TAB>style<TAB>status`.
    static func parseScanOutput(_ output: String) -> (document: String?, references: [DocumentFontReference]) {
        var lines = output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard !lines.isEmpty else { return (nil, []) }
        let document = lines.removeFirst()
        let references = lines.compactMap { line -> DocumentFontReference? in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 3 else { return nil }
            if fields.count >= 4, fields[3] == "installed" { return nil }
            return DocumentFontReference(postScriptName: fields[0].isEmpty ? nil : fields[0], familyName: fields[1].isEmpty ? nil : fields[1], styleName: fields[2].isEmpty ? nil : fields[2])
        }
        return (document.isEmpty ? nil : document, references)
    }
}

/// Apps without an automation surface. Listed honestly; no code path pretends otherwise.
struct DescriptorOnlyAdapter: IntegrationAdapter {
    var descriptor: IntegrationDescriptor
}

// MARK: - Registry

enum IntegrationCatalog {
    static let textEditPath = """
    tell application id "com.apple.TextEdit"
        if (count of windows) is 0 then return ""
        set d to document of front window
        set p to path of d
        if p is missing value then return "UNSAVED"
        return p
    end tell
    """

    static let wordPath = """
    tell application id "com.microsoft.Word"
        if (count of documents) is 0 then return ""
        set p to full name of active document
        if p does not contain ":" then return "UNSAVED"
        return POSIX path of p
    end tell
    """

    static let wordApply = """
    on run argv
        set fontName to item 1 of argv
        tell application id "com.microsoft.Word"
            if (count of documents) is 0 then error "No document is open in Word."
            set sel to selection
            if selection type of sel is not selection normal then error "Select some text in Word first. Fontwell only changes the current selection."
            set f to font object of sel
            set name of f to fontName
            set bold of f to (item 2 of argv is "1")
            set italic of f to (item 3 of argv is "1")
        end tell
        return "Applied to the selected text in Word."
    end run
    """

    static let powerPointPath = """
    tell application id "com.microsoft.Powerpoint"
        if (count of presentations) is 0 then return ""
        set p to full name of active presentation
        if p does not contain ":" and p does not start with "/" then return "UNSAVED"
        if p starts with "/" then return p
        return POSIX path of p
    end tell
    """

    static let powerPointApply = """
    on run argv
        set fontName to item 1 of argv
        tell application id "com.microsoft.Powerpoint"
            if (count of presentations) is 0 then error "No presentation is open in PowerPoint."
            set sel to selection of active window
            if selection type of sel is not selection type text then error "Select some text in PowerPoint first. Fontwell only changes the current selection."
            set font name of font of text range of sel to fontName
            set bold of font of text range of sel to (item 2 of argv is "1")
            set italic of font of text range of sel to (item 3 of argv is "1")
        end tell
        return "Applied to the selected text in PowerPoint."
    end run
    """

    static let excelPath = """
    tell application id "com.microsoft.Excel"
        if (count of workbooks) is 0 then return ""
        set p to full name of active workbook
        if p does not contain ":" and p does not start with "/" then return "UNSAVED"
        if p starts with "/" then return p
        return POSIX path of p
    end tell
    """

    static let excelApply = """
    on run argv
        set fontName to item 1 of argv
        tell application id "com.microsoft.Excel"
            if (count of workbooks) is 0 then error "No workbook is open in Excel."
            set f to font object of selection
            set name of f to fontName
            set bold of f to (item 2 of argv is "1")
            set italic of f to (item 3 of argv is "1")
        end tell
        return "Applied to the selected cells in Excel."
    end run
    """

    static func iWorkApply(bundle: String, appName: String) -> String {
        """
        on run argv
            set fontName to item 1 of argv
            tell application id "\(bundle)"
                if (count of documents) is 0 then error "No document is open in \(appName)."
                set sel to selection of front document
                if (count of sel) is 0 then error "Select one or more text boxes or shapes in \(appName) first."
                set changed to 0
                repeat with anItem in sel
                    try
                        set font of object text of anItem to fontName
                        set changed to changed + 1
                    end try
                end repeat
                if changed is 0 then error "The selection doesn't contain editable text."
                return "Applied to " & changed & " selected item(s) in \(appName)."
            end tell
        end run
        """
    }

    static let pixelmatorApply = """
    on run argv
        set fontName to item 1 of argv
        tell application id "com.apple.pixelmator"
            if (count of documents) is 0 then error "No image is open in Pixelmator Pro."
            set targets to (every text layer of front document whose selected is true)
            if (count of targets) is 0 then error "Select one or more text layers in Pixelmator Pro first."
            repeat with aLayer in targets
                set font of text content of aLayer to fontName
            end repeat
            return "Applied to " & (count of targets) & " selected text layer(s) in Pixelmator Pro."
        end tell
    end run
    """

    static let pixelmatorScan = """
    tell application id "com.apple.pixelmator"
        if (count of documents) is 0 then return ""
        set output to name of front document
        repeat with aLayer in (every text layer of front document)
            try
                set output to output & linefeed & (font of text content of aLayer)
            end try
        end repeat
        return output
    end tell
    """

    static let inDesignScan = """
    var doc = app.documents.length ? app.activeDocument : null;
    var out = [doc ? doc.name : ""];
    if (doc) {
      var fonts = doc.fonts.everyItem().getElements();
      for (var i = 0; i < fonts.length; i++) {
        var f = fonts[i];
        var status = (f.status == FontStatus.INSTALLED) ? "installed" : "missing";
        out.push([f.postscriptName, f.fontFamily, f.fontStyleName, status].join("\\t"));
      }
    }
    out.join("\\n");
    """

    static let inDesignApply = """
    var ps = arguments[0], family = arguments[1], style = arguments[2];
    if (!app.documents.length || !app.selection.length) { throw new Error("Select text in InDesign first."); }
    var target = app.selection[0];
    if (!target.hasOwnProperty("appliedFont")) { throw new Error("The selection doesn't contain text."); }
    target.appliedFont = family; target.fontStyle = style;
    "Applied to the selected text in InDesign.";
    """

    static let photoshopScan = """
    var out = [app.documents.length ? app.activeDocument.name : ""];
    function walk(layers) {
      for (var i = 0; i < layers.length; i++) {
        var l = layers[i];
        if (l.typename == "LayerSet") { walk(l.layers); continue; }
        if (l.kind == LayerKind.TEXT) { try { out.push([l.textItem.font, "", "", "unknown"].join("\\t")); } catch (e) {} }
      }
    }
    if (app.documents.length) { walk(app.activeDocument.layers); }
    out.join("\\n");
    """

    static let photoshopApply = """
    var ps = arguments[0];
    if (!app.documents.length) { throw new Error("No document is open in Photoshop."); }
    var layer = app.activeDocument.activeLayer;
    if (layer.kind != LayerKind.TEXT) { throw new Error("Select a text layer in Photoshop first."); }
    layer.textItem.font = ps;
    "Applied to the selected text layer in Photoshop.";
    """

    static let illustratorScan = """
    var out = [app.documents.length ? app.activeDocument.name : ""];
    if (app.documents.length) {
      var frames = app.activeDocument.textFrames;
      var seen = {};
      for (var i = 0; i < frames.length && i < 5000; i++) {
        try { var f = frames[i].textRange.characterAttributes.textFont; if (!seen[f.name]) { seen[f.name] = 1; out.push([f.name, f.family, f.style, "unknown"].join("\\t")); } } catch (e) {}
      }
    }
    out.join("\\n");
    """

    static let illustratorApply = """
    var ps = arguments[0];
    if (!app.documents.length || !app.selection) { throw new Error("Select text in Illustrator first."); }
    var font = app.textFonts.getByName(ps);
    var sel = app.selection;
    if (sel.typename == "TextRange") { sel.characterAttributes.textFont = font; }
    else { var n = 0; for (var i = 0; i < sel.length; i++) { if (sel[i].typename == "TextFrame") { sel[i].textRange.characterAttributes.textFont = font; n++; } } if (!n) { throw new Error("The selection doesn't contain text."); } }
    "Applied to the selected text in Illustrator.";
    """

    static func descriptors() -> [IntegrationDescriptor] {
        [
            IntegrationDescriptor(id: "textedit", name: "TextEdit", bundleIdentifiers: ["com.apple.TextEdit"], supportedVersions: "macOS 26+", capabilities: [.missingFonts], permission: .automation, mechanism: String(localized: "Apple Events for the document path, then reads the saved RTF font table."), limitations: String(localized: "Only saved RTF/RTFD documents. TextEdit has no scripting access to the text selection, so Apply Font isn't available."), verification: .implemented, documentExtensions: ["rtf", "rtfd"]),
            IntegrationDescriptor(id: "word", name: "Microsoft Word", bundleIdentifiers: ["com.microsoft.Word"], supportedVersions: "16.x", capabilities: [.missingFonts, .applyFont], permission: .automation, mechanism: String(localized: "Apple Events: document path + font of the current selection. Reads the saved .docx font table."), limitations: String(localized: "Missing-font detection uses the last saved .docx. Apply Font requires a text selection (not just a cursor)."), verification: .implemented, documentExtensions: ["docx"]),
            IntegrationDescriptor(id: "powerpoint", name: "Microsoft PowerPoint", bundleIdentifiers: ["com.microsoft.Powerpoint"], supportedVersions: "16.x", capabilities: [.missingFonts, .applyFont], permission: .automation, mechanism: String(localized: "Apple Events: presentation path + font of the selected text range. Reads the saved .pptx."), limitations: String(localized: "Theme placeholder fonts are resolved by PowerPoint and not reported. Apply Font requires selected text."), verification: .implemented, documentExtensions: ["pptx"]),
            IntegrationDescriptor(id: "excel", name: "Microsoft Excel", bundleIdentifiers: ["com.microsoft.Excel"], supportedVersions: "16.x", capabilities: [.missingFonts, .applyFont], permission: .automation, mechanism: String(localized: "Apple Events: workbook path + font of the selected cells. Reads the saved .xlsx styles."), limitations: String(localized: "Apply Font changes whole selected cells."), verification: .implemented, documentExtensions: ["xlsx"]),
            IntegrationDescriptor(id: "keynote", name: "Keynote", bundleIdentifiers: ["com.apple.Keynote"], supportedVersions: "14+", capabilities: [.applyFont], permission: .automation, mechanism: String(localized: "Apple Events: sets the font of the selected text boxes and shapes."), limitations: String(localized: "Applies to whole selected objects, not partial text. Keynote's file format is private, so missing-font detection is manual (Keynote shows its own warning)."), verification: .implemented),
            IntegrationDescriptor(id: "pages", name: "Pages", bundleIdentifiers: ["com.apple.Pages"], supportedVersions: "14+", capabilities: [.applyFont], permission: .automation, mechanism: String(localized: "Apple Events: sets the font of the selected text boxes and shapes."), limitations: String(localized: "Applies to whole selected objects. Body text selections aren't scriptable. Missing-font detection is manual."), verification: .implemented),
            IntegrationDescriptor(id: "numbers", name: "Numbers", bundleIdentifiers: ["com.apple.Numbers"], supportedVersions: "14+", capabilities: [.applyFont], permission: .automation, mechanism: String(localized: "Apple Events: sets the font of the selected text boxes and shapes."), limitations: String(localized: "Applies to selected objects. Missing-font detection is manual."), verification: .implemented),
            IntegrationDescriptor(id: "pixelmator", name: "Pixelmator Pro", bundleIdentifiers: ["com.apple.pixelmator", "com.pixelmatorteam.pixelmator.x"], supportedVersions: "3.x+", capabilities: [.missingFonts, .applyFont], permission: .automation, mechanism: String(localized: "Apple Events: reads and sets the font of text layers."), limitations: String(localized: "Top-level text layers only. Apply Font changes whole selected text layers."), verification: .implemented),
            IntegrationDescriptor(id: "figma", name: "Figma", bundleIdentifiers: ["com.figma.Desktop"], supportedVersions: "Desktop app", capabilities: [.missingFonts], permission: .plugin, mechanism: String(localized: "Fontwell Connector plug-in scans the file for missing fonts and sends them to Fontwell via a fontwell:// link."), limitations: String(localized: "Load the plug-in once from Integrations/FigmaPlugin (Plugins › Development › Import plugin from manifest). Figma needs a reload to see newly activated fonts."), verification: .implemented),
            IntegrationDescriptor(id: "affinity", name: "Affinity", bundleIdentifiers: ["com.canva.affinity", "com.seriflabs.affinitydesigner2", "com.seriflabs.affinityphoto2", "com.seriflabs.affinitypublisher2"], supportedVersions: "—", capabilities: [], permission: .none, mechanism: String(localized: "No public automation API or readable document format on macOS."), limitations: String(localized: "Use Affinity's own missing-font dialog, then search Fontwell for the listed names."), verification: .connectorRequired),
            IntegrationDescriptor(id: "indesign", name: "Adobe InDesign", bundleIdentifiers: ["com.adobe.InDesign"], supportedVersions: "2023+", capabilities: [.missingFonts, .applyFont], permission: .automation, mechanism: String(localized: "Apple Events `do javascript` (ExtendScript): reads document fonts with their installed status."), limitations: String(localized: "Also reads saved .idml files via Check Document."), verification: .implemented, documentExtensions: ["idml"]),
            IntegrationDescriptor(id: "incopy", name: "Adobe InCopy", bundleIdentifiers: ["com.adobe.InCopy"], supportedVersions: "2023+", capabilities: [.missingFonts], permission: .automation, mechanism: String(localized: "Apple Events `do javascript` (ExtendScript)."), limitations: String(localized: "Missing-font detection only."), verification: .implemented),
            IntegrationDescriptor(id: "photoshop", name: "Adobe Photoshop", bundleIdentifiers: ["com.adobe.Photoshop"], supportedVersions: "2023+", capabilities: [.missingFonts, .applyFont], permission: .automation, mechanism: String(localized: "Apple Events `do javascript` (ExtendScript): text layer fonts."), limitations: String(localized: "Apply Font changes the active text layer."), verification: .implemented),
            IntegrationDescriptor(id: "illustrator", name: "Adobe Illustrator", bundleIdentifiers: ["com.adobe.illustrator"], supportedVersions: "2023+", capabilities: [.missingFonts, .applyFont], permission: .automation, mechanism: String(localized: "Apple Events `do javascript` (ExtendScript): text frame fonts."), limitations: String(localized: "Reports the first font of each text frame."), verification: .implemented),
            IntegrationDescriptor(id: "aftereffects", name: "Adobe After Effects", bundleIdentifiers: ["com.adobe.AfterEffects"], supportedVersions: "—", capabilities: [], permission: .none, mechanism: String(localized: "Scripting requires a CEP/UXP panel; no stable Apple Event path."), limitations: String(localized: "A Fontwell panel would be required."), verification: .connectorRequired),
            IntegrationDescriptor(id: "animate", name: "Adobe Animate", bundleIdentifiers: ["com.adobe.Animate"], supportedVersions: "—", capabilities: [], permission: .none, mechanism: String(localized: "JSFL runs only from inside Animate."), limitations: String(localized: "A Fontwell extension would be required."), verification: .connectorRequired),
            IntegrationDescriptor(id: "sketch", name: "Sketch", bundleIdentifiers: ["com.bohemiancoding.sketch3"], supportedVersions: "70+", capabilities: [.missingFonts], permission: .documentParsing, mechanism: String(localized: "Reads font names from saved .sketch files (Check Document…)."), limitations: String(localized: "Sketch's scripting API runs inside Sketch; Fontwell reads the saved file instead."), verification: .manualCheckOnly, documentExtensions: ["sketch"]),
            IntegrationDescriptor(id: "quark", name: "QuarkXPress", bundleIdentifiers: ["com.quark.QuarkXPress"], supportedVersions: "—", capabilities: [], permission: .none, mechanism: String(localized: "Not implemented: the adapter needs verification against a licensed copy."), limitations: String(localized: "Use QuarkXPress's Usage dialog, then search Fontwell."), verification: .manualCheckOnly),
            IntegrationDescriptor(id: "omnigraffle", name: "OmniGraffle", bundleIdentifiers: ["com.omnigroup.OmniGraffle7"], supportedVersions: "—", capabilities: [], permission: .none, mechanism: String(localized: "Not implemented: requires verification against the app."), limitations: String(localized: "Manual check only."), verification: .manualCheckOnly),
            IntegrationDescriptor(id: "documents", name: String(localized: "Any saved document"), bundleIdentifiers: [], supportedVersions: "—", capabilities: [.missingFonts], permission: .documentParsing, mechanism: String(localized: "File › Check Document for Missing Fonts… reads RTF, DOCX, PPTX, XLSX, IDML, Sketch, PDF, SVG, HTML and CSS."), limitations: String(localized: "PDF fonts that are embedded are never reported as missing."), verification: .verified, documentExtensions: Array(DocumentFontParser.supportedExtensions)),
        ]
    }

    static func adapter(for descriptor: IntegrationDescriptor) -> any IntegrationAdapter {
        switch descriptor.id {
        case "textedit": DocumentPathAdapter(descriptor: descriptor, pathScript: textEditPath, applyScript: nil)
        case "word": DocumentPathAdapter(descriptor: descriptor, pathScript: wordPath, applyScript: wordApply)
        case "powerpoint": DocumentPathAdapter(descriptor: descriptor, pathScript: powerPointPath, applyScript: powerPointApply)
        case "excel": DocumentPathAdapter(descriptor: descriptor, pathScript: excelPath, applyScript: excelApply)
        case "keynote": SelectionFontAdapter(descriptor: descriptor, applyScript: iWorkApply(bundle: "com.apple.Keynote", appName: "Keynote"))
        case "pages": SelectionFontAdapter(descriptor: descriptor, applyScript: iWorkApply(bundle: "com.apple.Pages", appName: "Pages"))
        case "numbers": SelectionFontAdapter(descriptor: descriptor, applyScript: iWorkApply(bundle: "com.apple.Numbers", appName: "Numbers"))
        case "pixelmator": SelectionFontAdapter(descriptor: descriptor, applyScript: pixelmatorApply, scanScript: pixelmatorScan)
        case "indesign": ExtendScriptAdapter(descriptor: descriptor, scanJavaScript: inDesignScan, applyJavaScript: inDesignApply)
        case "incopy": ExtendScriptAdapter(descriptor: descriptor, scanJavaScript: inDesignScan, applyJavaScript: nil)
        case "photoshop": ExtendScriptAdapter(descriptor: descriptor, scanJavaScript: photoshopScan, applyJavaScript: photoshopApply)
        case "illustrator": ExtendScriptAdapter(descriptor: descriptor, scanJavaScript: illustratorScan, applyJavaScript: illustratorApply)
        default: DescriptorOnlyAdapter(descriptor: descriptor)
        }
    }
}
