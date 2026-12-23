import Foundation

/// Gathers and inspects files for the import sheet. Folders are walked recursively and their
/// structure is kept so nested sets can mirror it. Parsing and hashing run with bounded
/// concurrency off the main actor; one corrupt file never aborts the batch.
enum ImportPreparer {
    struct Source: Sendable {
        var url: URL
        var folderPath: String? = nil
        var rootFolderName: String? = nil
    }

    /// Expands dropped URLs into font file sources. With `sniffExtensionless`, files without a
    /// font extension are included when their signature is a known font container (used by the
    /// migration assistant for vaults that store fonts without extensions).
    static func sources(from urls: [URL], sniffExtensionless: Bool = false) -> [Source] {
        var result: [Source] = []
        let fm = FileManager.default
        for url in urls {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue {
                let rootName = url.deletingPathExtension().lastPathComponent
                // Compare resolved paths so symlinked roots (e.g. /var → /private/var) keep the
                // correct relative folder structure.
                let basePath = url.resolvingSymlinksInPath().standardizedFileURL.path
                guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { continue }
                for case let fileURL as URL in enumerator {
                    guard (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                    let isFont = FontDiscovery.isFontFile(fileURL) || (sniffExtensionless && fileURL.pathExtension.isEmpty && SFNTContainer.detect(fileAt: fileURL) != .unknown)
                    guard isFont else { continue }
                    let directoryPath = fileURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
                    let relativeDirectory = directoryPath.hasPrefix(basePath) ? String(directoryPath.dropFirst(basePath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/")) : ""
                    result.append(Source(url: fileURL, folderPath: relativeDirectory.isEmpty ? nil : relativeDirectory, rootFolderName: rootName))
                }
            } else if FontDiscovery.isFontFile(url) || SFNTContainer.detect(fileAt: url) != .unknown {
                result.append(Source(url: url, folderPath: nil, rootFolderName: nil))
            }
        }
        return result
    }

    static func inspect(_ source: Source) -> ImportCandidate {
        let inspection = FontInspector.inspect(url: source.url)
        let size = (try? source.url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        let hash = try? FileHasher.sha256(of: source.url)
        return ImportCandidate(
            sourceURL: source.url,
            folderPath: source.folderPath,
            rootFolderName: source.rootFolderName,
            format: inspection.format,
            sha256: hash,
            size: size,
            faces: inspection.faces.map { LibraryFaceInfo(faceIndex: $0.faceIndex, postScriptName: $0.postScriptName, familyName: $0.familyName, styleName: $0.styleName, version: $0.version) },
            issue: inspection.issue ?? (hash == nil ? .unreadable : nil)
        )
    }

    static func prepare(_ urls: [URL], sniffExtensionless: Bool = false, progress: (@Sendable (Int, Int) -> Void)? = nil) async -> [ImportCandidate] {
        let sources = Self.sources(from: urls, sniffExtensionless: sniffExtensionless)
        let limit = max(2, min(8, ProcessInfo.processInfo.activeProcessorCount))
        var results: [ImportCandidate] = []
        results.reserveCapacity(sources.count)
        await withTaskGroup(of: ImportCandidate.self) { group in
            var iterator = sources.makeIterator()
            var running = 0
            while running < limit, let next = iterator.next() {
                group.addTask { inspect(next) }
                running += 1
            }
            while let candidate = await group.next() {
                results.append(candidate)
                progress?(results.count, sources.count)
                if Task.isCancelled { group.cancelAll(); break }
                if let next = iterator.next() { group.addTask { inspect(next) } }
            }
        }
        return results.sorted { $0.sourceURL.path.localizedStandardCompare($1.sourceURL.path) == .orderedAscending }
    }
}
