import CoreText
import Foundation

extension URL {
    /// A canonical file URL based on `realpath(3)`: symlinks in existing ancestors are resolved
    /// (so `/tmp/x` and `/private/tmp/x` compare equal) even when the file itself no longer
    /// exists, e.g. for deletions reported by FSEvents. Every path that enters the index goes
    /// through this so comparisons are consistent.
    var canonicalFileURL: URL {
        var existing = standardizedFileURL
        var trailing: [String] = []
        while !FileManager.default.fileExists(atPath: existing.path), existing.pathComponents.count > 1 {
            trailing.insert(existing.lastPathComponent, at: 0)
            existing = existing.deletingLastPathComponent()
        }
        var resolvedPath = existing.path
        if let real = realpath(existing.path, nil) {
            resolvedPath = String(cString: real)
            free(real)
        }
        var resolved = URL(fileURLWithPath: resolvedPath)
        for component in trailing { resolved.appendPathComponent(component) }
        return resolved
    }
}

/// A font file found on disk, with the cheap attributes used for change detection.
struct DiscoveredFile: Sendable, Hashable {
    var url: URL
    var location: FontLocation
    var size: Int64
    var modified: Date
}

/// Enumerates font files without opening them. Never mutates anything.
enum FontDiscovery {
    static let homeFonts = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Fonts", isDirectory: true)

    /// The standard macOS font locations, in priority order.
    static func systemRoots() -> [(url: URL, location: FontLocation)] {
        [
            (URL(fileURLWithPath: "/System/Library/Fonts", isDirectory: true), .system),
            (URL(fileURLWithPath: "/Library/Fonts", isDirectory: true), .computer),
            (homeFonts, .user),
            (URL(fileURLWithPath: "/Network/Library/Fonts", isDirectory: true), .computer),
        ]
    }

    static func isFontFile(_ url: URL) -> Bool {
        FontFormat.fontFileExtensions.contains(url.pathExtension.lowercased())
    }

    /// Classifies a path found outside Fontwell's own sources.
    static func location(forSystemPath path: String) -> FontLocation {
        if path.hasPrefix("/System/") { return .system }
        if path.hasPrefix("/Library/Fonts") || path.hasPrefix("/Network/Library/Fonts") { return .computer }
        if path.hasPrefix(homeFonts.path) { return .user }
        if path.contains("/Adobe/CoreSync/plugins/livetype/") { return .adobe }
        return .external
    }

    static let resourceKeys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .isPackageKey, .isHiddenKey]

    /// Recursively enumerates font files below `root`. Packages (including Fontwell libraries) are
    /// skipped unless `root` itself is the package, so libraries are only indexed by their owner.
    static func enumerate(root rawRoot: URL, location: FontLocation, includeHidden: Bool = false, isCancelled: () -> Bool = { false }) -> [DiscoveredFile] {
        // Canonicalize the root once; children then share its canonical prefix.
        let root = rawRoot.canonicalFileURL
        var result: [DiscoveredFile] = []
        var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !includeHidden { options.insert(.skipsHiddenFiles) }
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(resourceKeys), options: options, errorHandler: { _, _ in true }) else {
            return []
        }
        for case let url as URL in enumerator {
            if isCancelled() { break }
            autoreleasepool {
                guard isFontFile(url),
                      let values = try? url.resourceValues(forKeys: resourceKeys),
                      values.isRegularFile == true else { return }
                result.append(DiscoveredFile(url: url.canonicalFileURL, location: location, size: Int64(values.fileSize ?? 0), modified: values.contentModificationDate ?? .distantPast))
            }
        }
        return result
    }

    static func discovered(_ url: URL, location: FontLocation) -> DiscoveredFile? {
        guard let values = try? url.resourceValues(forKeys: resourceKeys), values.isRegularFile == true else { return nil }
        return DiscoveredFile(url: url.canonicalFileURL, location: location, size: Int64(values.fileSize ?? 0), modified: values.contentModificationDate ?? .distantPast)
    }

    /// Every font URL the font manager currently knows about (installed and registered by any
    /// process in this session).
    static func availableFontURLs() -> [URL] {
        (CTFontManagerCopyAvailableFontURLs() as? [URL]) ?? []
    }

    /// Discovers installed system fonts plus fonts registered by other apps from arbitrary
    /// locations. Paths inside `excludedPrefixes` (Fontwell's own libraries/folders/caches) are
    /// left to their owning source.
    static func discoverInstalled(excludedPrefixes: [String], available: [URL] = availableFontURLs(), isCancelled: () -> Bool = { false }) -> [DiscoveredFile] {
        var files: [DiscoveredFile] = []
        var seen = Set<String>()
        for (root, location) in systemRoots() where FileManager.default.fileExists(atPath: root.path) {
            for file in enumerate(root: root, location: location, isCancelled: isCancelled) where seen.insert(file.url.path).inserted {
                files.append(file)
            }
        }
        // Resolved once, and compared with a trailing slash so "Fonts" doesn't also cover "Fonts Old".
        let excludedRoots = excludedPrefixes.map { URL(fileURLWithPath: $0).canonicalFileURL.path + "/" }
        for url in available {
            let path = url.canonicalFileURL.path
            guard !seen.contains(path), !excludedRoots.contains(where: { path.hasPrefix($0) }) else { continue }
            let location = location(forSystemPath: path)
            // Adobe fonts are handled by the Adobe source.
            guard location != .adobe else { continue }
            if let file = discovered(url, location: location), seen.insert(path).inserted { files.append(file) }
        }
        return files
    }
}
