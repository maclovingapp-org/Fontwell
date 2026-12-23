import Foundation

/// Discovers fonts that Adobe Creative Cloud has already synchronized to this Mac. Fontwell
/// never signs in to Adobe, never reads credentials and never contacts Adobe services. Adobe
/// fonts are activated and deactivated by Creative Cloud itself, so Fontwell shows them as a
/// read-only source.
struct AdobeFontsDiscovery: Sendable {
    enum Status: Sendable, Equatable {
        case creativeCloudNotFound
        case syncFolderMissing
        case noFonts
        case ready(count: Int)

        var title: String {
            switch self {
            case .creativeCloudNotFound: String(localized: "Creative Cloud isn't installed")
            case .syncFolderMissing: String(localized: "Font syncing is off")
            case .noFonts: String(localized: "No Adobe fonts are synced yet")
            case .ready(let count): String(localized: "\(count) synced font files")
            }
        }

        var explanation: String {
            switch self {
            case .creativeCloudNotFound:
                String(localized: "Install the Creative Cloud desktop app and sign in. Fonts you activate on fonts.adobe.com will then appear here automatically.")
            case .syncFolderMissing:
                String(localized: "Open Creative Cloud › Settings › Services and turn on Adobe Fonts. Fontwell reads only the fonts Creative Cloud has already synced.")
            case .noFonts:
                String(localized: "Activate fonts on fonts.adobe.com or in the Creative Cloud app. They'll appear here once they finish syncing.")
            case .ready:
                String(localized: "Adobe Fonts are managed by Creative Cloud. You can preview, search and tag them here; turn them on or off in Creative Cloud.")
            }
        }
    }

    var home: URL = FileManager.default.homeDirectoryForCurrentUser

    var coreSyncRoot: URL { home.appendingPathComponent("Library/Application Support/Adobe/CoreSync/plugins/livetype", isDirectory: true) }
    var fontsDirectory: URL { coreSyncRoot.appendingPathComponent(".r", isDirectory: true) }
    var entitlementsURL: URL { coreSyncRoot.appendingPathComponent("c/entitlements.xml") }

    func creativeCloudInstalled() -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: "/Applications/Adobe Creative Cloud") || fm.fileExists(atPath: "/Applications/Utilities/Adobe Creative Cloud") || fm.fileExists(atPath: home.appendingPathComponent("Library/Application Support/Adobe/CoreSync").path)
    }

    func discover() -> (status: Status, files: [DiscoveredFile]) {
        guard creativeCloudInstalled() else { return (.creativeCloudNotFound, []) }
        guard FileManager.default.fileExists(atPath: fontsDirectory.path) else { return (.syncFolderMissing, []) }
        let files = FontDiscovery.enumerate(root: fontsDirectory, location: .adobe, includeHidden: true)
        return (files.isEmpty ? .noFonts : .ready(count: files.count), files)
    }

    /// Parses Creative Cloud's entitlement list to recover display names for synced fonts. Only
    /// used for friendlier labels; fonts are always identified from their own files.
    static func parseEntitlements(_ data: Data) -> [String: String] {
        final class Delegate: NSObject, XMLParserDelegate {
            var result: [String: String] = [:]
            var currentElement = ""
            var currentID: String?
            var currentName: String?
            var buffer = ""
            func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
                currentElement = elementName
                buffer = ""
                if elementName == "font" { currentID = nil; currentName = nil }
            }
            func parser(_ parser: XMLParser, foundCharacters string: String) { buffer += string }
            func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
                let value = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                switch elementName {
                case "id": if currentID == nil { currentID = value }
                case "fullName": currentName = value
                case "font": if let id = currentID, let name = currentName { result[id] = name }
                default: break
                }
                buffer = ""
            }
        }
        let parser = XMLParser(data: data)
        let delegate = Delegate()
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false
        parser.parse()
        return delegate.result
    }
}
