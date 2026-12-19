import Foundation
import UniformTypeIdentifiers

public enum FileSortKey: String, Codable, CaseIterable, Sendable {
    case name
    case modifiedDate
    case size
    case kind

    public var label: String {
        switch self {
        case .name: return "Name"
        case .modifiedDate: return "Modified"
        case .size: return "Size"
        case .kind: return "Kind"
        }
    }
}

public struct FileEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let isPackage: Bool
    public let isHidden: Bool
    public let isSymlink: Bool
    public let symlinkTarget: String?
    public let isBrokenSymlink: Bool
    public let size: Int64?
    public let modifiedDate: Date?
    public let contentTypeDescription: String

    public var isExpandable: Bool {
        isDirectory && !isPackage
    }

    public func displaySymlinkTarget(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> String? {
        guard let symlinkTarget, !symlinkTarget.isEmpty else { return nil }
        let homePath = Self.standardize(homeDirectory).path
        if symlinkTarget == homePath {
            return "~"
        }
        if symlinkTarget.hasPrefix(homePath + "/") {
            return "~" + String(symlinkTarget.dropFirst(homePath.count))
        }
        return symlinkTarget
    }

    public init(
        url: URL,
        name: String,
        isDirectory: Bool,
        isPackage: Bool = false,
        isHidden: Bool = false,
        isSymlink: Bool = false,
        symlinkTarget: String? = nil,
        isBrokenSymlink: Bool = false,
        size: Int64? = nil,
        modifiedDate: Date? = nil,
        contentTypeDescription: String = ""
    ) {
        let stdURL = Self.standardize(url)
        self.id = stdURL.path
        self.url = stdURL
        self.name = name
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.isHidden = isHidden
        self.isSymlink = isSymlink
        self.symlinkTarget = symlinkTarget
        self.isBrokenSymlink = isBrokenSymlink
        self.size = size
        self.modifiedDate = modifiedDate
        self.contentTypeDescription = contentTypeDescription
    }

    public static func standardize(_ url: URL) -> URL {
        let path = url.standardizedFileURL.path
        if path.count > 1, path.hasSuffix("/") {
            return URL(fileURLWithPath: String(path.dropLast()))
        }
        return URL(fileURLWithPath: path)
    }
}

public struct VisibleTreeRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let entry: FileEntry
    public let depth: Int
    public let isExpanded: Bool
    public let isLoading: Bool
    public let ancestorHasMoreSiblings: [Bool]

    public init(
        entry: FileEntry,
        depth: Int,
        isExpanded: Bool,
        isLoading: Bool,
        ancestorHasMoreSiblings: [Bool]
    ) {
        self.id = entry.id
        self.entry = entry
        self.depth = depth
        self.isExpanded = isExpanded
        self.isLoading = isLoading
        self.ancestorHasMoreSiblings = ancestorHasMoreSiblings
    }
}

public enum FileOperationError: LocalizedError, Sendable {
    case invalidName(String)
    case destinationExists(String)
    case operationFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .invalidName(msg): return msg
        case let .destinationExists(name): return "An item named “\(name)” already exists."
        case let .operationFailed(msg): return msg
        }
    }
}

public enum FileTreeService {
    private static let resourceKeys: Set<URLResourceKey> = [
        .nameKey,
        .isDirectoryKey,
        .isPackageKey,
        .isHiddenKey,
        .isSymbolicLinkKey,
        .fileSizeKey,
        .contentModificationDateKey,
        .localizedTypeDescriptionKey,
        .contentTypeKey
    ]

    public static func listDirectory(
        _ url: URL,
        includeHidden: Bool = false,
        sortKey: FileSortKey = .name,
        ascending: Bool = true,
        foldersFirst: Bool = true
    ) throws -> [FileEntry] {
        let fm = FileManager.default
        let logicalDir = FileEntry.standardize(url)
        let resolvedDir = logicalDir.resolvingSymlinksInPath()
        let options: FileManager.DirectoryEnumerationOptions = includeHidden ? [] : [.skipsHiddenFiles]
        let items = try fm.contentsOfDirectory(
            at: resolvedDir,
            includingPropertiesForKeys: Array(resourceKeys),
            options: options
        )

        var entries: [FileEntry] = []
        entries.reserveCapacity(items.count)

        for itemURL in items {
            let values = try? itemURL.resourceValues(forKeys: resourceKeys)
            let name = values?.name ?? itemURL.lastPathComponent
            let isHidden = (values?.isHidden ?? false) || name.hasPrefix(".")
            if !includeHidden && isHidden {
                continue
            }
            let isSymlink = values?.isSymbolicLink ?? false
            var isDir = values?.isDirectory ?? false
            var isPackage = values?.isPackage ?? false
            var symlinkTarget: String?
            var isBrokenSymlink = false
            // Read symlink destination and follow symlinks when determining if target is a directory or package.
            if isSymlink {
                symlinkTarget = try? fm.destinationOfSymbolicLink(atPath: itemURL.path)
                var targetIsDir: ObjCBool = false
                let targetExists = fm.fileExists(atPath: itemURL.path, isDirectory: &targetIsDir)
                isBrokenSymlink = !targetExists
                if targetExists {
                    let targetURL = itemURL.resolvingSymlinksInPath()
                    if let targetValues = try? targetURL.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) {
                        isDir = targetValues.isDirectory ?? targetIsDir.boolValue
                        isPackage = targetValues.isPackage ?? false
                    } else {
                        isDir = targetIsDir.boolValue
                    }
                }
            }
            let size: Int64? = (isDir && !isPackage) ? nil : values?.fileSize.map(Int64.init)
            let typeDesc = values?.localizedTypeDescription ?? values?.contentType?.localizedDescription ?? (isDir ? "Folder" : "File")
            let logicalItemURL = logicalDir.appendingPathComponent(itemURL.lastPathComponent)

            entries.append(FileEntry(
                url: logicalItemURL,
                name: name,
                isDirectory: isDir,
                isPackage: isPackage,
                isHidden: isHidden,
                isSymlink: isSymlink,
                symlinkTarget: symlinkTarget,
                isBrokenSymlink: isBrokenSymlink,
                size: size,
                modifiedDate: values?.contentModificationDate,
                contentTypeDescription: typeDesc
            ))
        }

        return sortEntries(entries, sortKey: sortKey, ascending: ascending, foldersFirst: foldersFirst)
    }

    public static func searchRecursive(
        in rootURL: URL,
        query: String,
        includeHidden: Bool = false,
        maxResults: Int = 500,
        isCancelled: @Sendable () -> Bool = { false }
    ) -> (entries: [FileEntry], reachedLimit: Bool) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, maxResults > 0 else {
            return ([], false)
        }
        let lowerQuery = trimmed.lowercased()
        let matchRelativePath = lowerQuery.contains("/")

        let fm = FileManager.default
        let logicalRoot = FileEntry.standardize(rootURL)
        let resolvedRoot = logicalRoot.resolvingSymlinksInPath()
        let resolvedRootPath = FileEntry.standardize(resolvedRoot).path
        let options: FileManager.DirectoryEnumerationOptions = includeHidden
            ? [.skipsPackageDescendants]
            : [.skipsPackageDescendants, .skipsHiddenFiles]

        guard let enumerator = fm.enumerator(
            at: resolvedRoot,
            includingPropertiesForKeys: Array(resourceKeys),
            options: options,
            errorHandler: { _, _ in true }
        ) else {
            return ([], false)
        }

        var results: [FileEntry] = []
        var reachedLimit = false
        var visited = 0

        for case let itemURL as URL in enumerator {
            visited += 1
            if visited % 128 == 0 && isCancelled() {
                return ([], false)
            }

            let values = try? itemURL.resourceValues(forKeys: resourceKeys)
            let name = values?.name ?? itemURL.lastPathComponent
            let isHidden = (values?.isHidden ?? false) || name.hasPrefix(".")
            if !includeHidden && isHidden {
                continue
            }

            let resolvedItemPath = FileEntry.standardize(itemURL).path
            let relativePath: String
            if resolvedItemPath.hasPrefix(resolvedRootPath + "/") {
                relativePath = String(resolvedItemPath.dropFirst(resolvedRootPath.count + 1))
            } else if resolvedRootPath == "/" && resolvedItemPath.hasPrefix("/") {
                relativePath = String(resolvedItemPath.dropFirst())
            } else {
                relativePath = name
            }

            let matches = matchRelativePath
                ? relativePath.lowercased().contains(lowerQuery)
                : name.lowercased().contains(lowerQuery)
            guard matches else { continue }

            let isSymlink = values?.isSymbolicLink ?? false
            var isDir = values?.isDirectory ?? false
            var isPackage = values?.isPackage ?? false
            var symlinkTarget: String?
            var isBrokenSymlink = false
            if isSymlink {
                symlinkTarget = try? fm.destinationOfSymbolicLink(atPath: itemURL.path)
                var targetIsDir: ObjCBool = false
                let targetExists = fm.fileExists(atPath: itemURL.path, isDirectory: &targetIsDir)
                isBrokenSymlink = !targetExists
                if targetExists {
                    let targetURL = itemURL.resolvingSymlinksInPath()
                    if let targetValues = try? targetURL.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) {
                        isDir = targetValues.isDirectory ?? targetIsDir.boolValue
                        isPackage = targetValues.isPackage ?? false
                    } else {
                        isDir = targetIsDir.boolValue
                    }
                }
            }

            let logicalItemURL = logicalRoot.appendingPathComponent(relativePath)
            let size: Int64? = (isDir && !isPackage) ? nil : values?.fileSize.map(Int64.init)
            let typeDesc = values?.localizedTypeDescription ?? values?.contentType?.localizedDescription ?? (isDir ? "Folder" : "File")

            results.append(FileEntry(
                url: logicalItemURL,
                name: name,
                isDirectory: isDir,
                isPackage: isPackage,
                isHidden: isHidden,
                isSymlink: isSymlink,
                symlinkTarget: symlinkTarget,
                isBrokenSymlink: isBrokenSymlink,
                size: size,
                modifiedDate: values?.contentModificationDate,
                contentTypeDescription: typeDesc
            ))

            if results.count >= maxResults {
                reachedLimit = true
                break
            }
        }

        if isCancelled() {
            return ([], false)
        }

        results.sort { lhs, rhs in
            let lName = lhs.name.lowercased()
            let rName = rhs.name.lowercased()
            let lExact = lName == lowerQuery
            let rExact = rName == lowerQuery
            if lExact != rExact { return lExact }
            let lPrefix = lName.hasPrefix(lowerQuery)
            let rPrefix = rName.hasPrefix(lowerQuery)
            if lPrefix != rPrefix { return lPrefix }
            let lDepth = lhs.id.split(separator: "/").count
            let rDepth = rhs.id.split(separator: "/").count
            if lDepth != rDepth { return lDepth < rDepth }
            let nameCmp = lhs.name.localizedStandardCompare(rhs.name)
            if nameCmp != .orderedSame { return nameCmp == .orderedAscending }
            return lhs.id.localizedStandardCompare(rhs.id) == .orderedAscending
        }

        return (results, reachedLimit)
    }

    public static func sortEntries(
        _ entries: [FileEntry],
        sortKey: FileSortKey,
        ascending: Bool,
        foldersFirst: Bool
    ) -> [FileEntry] {
        entries.sorted { lhs, rhs in
            if foldersFirst {
                let lhsFolder = lhs.isDirectory && !lhs.isPackage
                let rhsFolder = rhs.isDirectory && !rhs.isPackage
                if lhsFolder != rhsFolder {
                    return lhsFolder
                }
            }

            let comparison: ComparisonResult
            switch sortKey {
            case .name:
                comparison = lhs.name.localizedStandardCompare(rhs.name)
            case .modifiedDate:
                let lDate = lhs.modifiedDate ?? .distantPast
                let rDate = rhs.modifiedDate ?? .distantPast
                if lDate == rDate {
                    comparison = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    comparison = lDate < rDate ? .orderedAscending : .orderedDescending
                }
            case .size:
                let lSize = lhs.size ?? -1
                let rSize = rhs.size ?? -1
                if lSize == rSize {
                    comparison = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    comparison = lSize < rSize ? .orderedAscending : .orderedDescending
                }
            case .kind:
                let kindCmp = lhs.contentTypeDescription.localizedStandardCompare(rhs.contentTypeDescription)
                comparison = kindCmp == .orderedSame ? lhs.name.localizedStandardCompare(rhs.name) : kindCmp
            }

            if comparison == .orderedSame {
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            return ascending ? comparison == .orderedAscending : comparison == .orderedDescending
        }
    }

    public static func flattenTree(
        rootEntries: [FileEntry],
        childrenByPath: [String: [FileEntry]],
        expandedPaths: Set<String>,
        loadingPaths: Set<String>,
        filterQuery: String = ""
    ) -> [VisibleTreeRow] {
        let query = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var rows: [VisibleTreeRow] = []

        func appendLevel(entries: [FileEntry], depth: Int, ancestorFlags: [Bool]) {
            let count = entries.count
            for (index, entry) in entries.enumerated() {
                let hasMore = index < (count - 1)
                let isExpanded = entry.isExpandable && expandedPaths.contains(entry.id)
                let isLoading = entry.isExpandable && loadingPaths.contains(entry.id)

                if query.isEmpty {
                    rows.append(VisibleTreeRow(
                        entry: entry,
                        depth: depth,
                        isExpanded: isExpanded,
                        isLoading: isLoading,
                        ancestorHasMoreSiblings: ancestorFlags
                    ))
                    if isExpanded, let children = childrenByPath[entry.id] {
                        appendLevel(entries: children, depth: depth + 1, ancestorFlags: ancestorFlags + [hasMore])
                    }
                } else {
                    let matchesSelf = entry.name.lowercased().contains(query)
                    if isExpanded, let children = childrenByPath[entry.id] {
                        let startCount = rows.count
                        let placeholderIndex = rows.count
                        rows.append(VisibleTreeRow(
                            entry: entry,
                            depth: depth,
                            isExpanded: isExpanded,
                            isLoading: isLoading,
                            ancestorHasMoreSiblings: ancestorFlags
                        ))
                        appendLevel(entries: children, depth: depth + 1, ancestorFlags: ancestorFlags + [hasMore])
                        let addedChildren = rows.count > startCount + 1
                        if !matchesSelf && !addedChildren {
                            rows.remove(at: placeholderIndex)
                        }
                    } else if matchesSelf {
                        rows.append(VisibleTreeRow(
                            entry: entry,
                            depth: depth,
                            isExpanded: isExpanded,
                            isLoading: isLoading,
                            ancestorHasMoreSiblings: ancestorFlags
                        ))
                    }
                }
            }
        }

        appendLevel(entries: rootEntries, depth: 0, ancestorFlags: [])
        return rows
    }

    public static func uniqueURL(forDesiredURL url: URL, fileManager: FileManager = .default) -> URL {
        if !fileManager.fileExists(atPath: url.path) {
            return url
        }
        let parent = url.deletingLastPathComponent()
        let ext = url.pathExtension
        let stem = ext.isEmpty ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        var counter = 2
        while counter < 10_000 {
            let candidateName = ext.isEmpty ? "\(stem) \(counter)" : "\(stem) \(counter).\(ext)"
            let candidate = parent.appendingPathComponent(candidateName)
            if !fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
            counter += 1
        }
        return url
    }

    @discardableResult
    public static func createFolder(in parent: URL, name: String) throws -> URL {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..", !trimmed.contains("/"), !trimmed.contains(":") else {
            throw FileOperationError.invalidName(
                (trimmed == "." || trimmed == "..")
                    ? "Folder name cannot be “.” or “..”."
                    : "Folder name cannot be empty or contain “/” or “:”."
            )
        }
        let target = parent.appendingPathComponent(trimmed, isDirectory: true)
        if FileManager.default.fileExists(atPath: target.path) {
            throw FileOperationError.destinationExists(trimmed)
        }
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        return target
    }

    @discardableResult
    public static func renameItem(at url: URL, to newName: String) throws -> URL {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..", !trimmed.contains("/"), !trimmed.contains(":") else {
            throw FileOperationError.invalidName(
                (trimmed == "." || trimmed == "..")
                    ? "Name cannot be “.” or “..”."
                    : "Name cannot be empty or contain “/” or “:”."
            )
        }
        let target = url.deletingLastPathComponent().appendingPathComponent(trimmed)
        if target.path == url.path {
            return url
        }
        let fm = FileManager.default
        let isCaseOnlyRename = target.deletingLastPathComponent().path == url.deletingLastPathComponent().path
            && target.lastPathComponent.lowercased() == url.lastPathComponent.lowercased()
        if !isCaseOnlyRename && fm.fileExists(atPath: target.path) {
            throw FileOperationError.destinationExists(trimmed)
        }
        try fm.moveItem(at: url, to: target)
        return target
    }

    @discardableResult
    public static func copyItems(_ sources: [URL], to destinationDir: URL) throws -> [URL] {
        let fm = FileManager.default
        var results: [URL] = []
        for src in sources {
            let desired = destinationDir.appendingPathComponent(src.lastPathComponent)
            let dest = uniqueURL(forDesiredURL: desired, fileManager: fm)
            try fm.copyItem(at: src, to: dest)
            results.append(dest)
        }
        return results
    }

    @discardableResult
    public static func moveItems(_ sources: [URL], to destinationDir: URL) throws -> [URL] {
        let fm = FileManager.default
        let destPath = FileEntry.standardize(destinationDir).path
        var results: [URL] = []
        for src in sources {
            let stdSrc = FileEntry.standardize(src)
            if stdSrc.deletingLastPathComponent().path == destPath {
                results.append(stdSrc)
                continue
            }
            if destPath == stdSrc.path || destPath.hasPrefix(stdSrc.path + "/") {
                throw FileOperationError.operationFailed("Cannot move “\(src.lastPathComponent)” into itself.")
            }
            let desired = destinationDir.appendingPathComponent(src.lastPathComponent)
            if fm.fileExists(atPath: desired.path) {
                throw FileOperationError.destinationExists(src.lastPathComponent)
            }
            try fm.moveItem(at: src, to: desired)
            results.append(desired)
        }
        return results
    }

    @discardableResult
    public static func duplicateItems(_ sources: [URL]) throws -> [URL] {
        let fm = FileManager.default
        var created: [URL] = []
        for src in sources {
            let parent = src.deletingLastPathComponent()
            let ext = src.pathExtension
            let stem = ext.isEmpty ? src.lastPathComponent : src.deletingPathExtension().lastPathComponent
            let baseCopyName = ext.isEmpty ? "\(stem) copy" : "\(stem) copy.\(ext)"
            let dest = uniqueURL(forDesiredURL: parent.appendingPathComponent(baseCopyName), fileManager: fm)
            try fm.copyItem(at: src, to: dest)
            created.append(dest)
        }
        return created
    }

    public static func trashItems(_ urls: [URL]) throws {
        let fm = FileManager.default
        for url in urls {
            try fm.trashItem(at: url, resultingItemURL: nil)
        }
    }

    public static func emptyTrash(
        trashURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
    ) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: trashURL.path) else { return }
        let contents = try fm.contentsOfDirectory(at: trashURL, includingPropertiesForKeys: nil, options: [])
        for item in contents {
            try fm.removeItem(at: item)
        }
    }

    public static func trashItemCount(
        trashURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
    ) -> Int {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: trashURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        return contents.count
    }

    public static func areOnSameVolume(_ lhs: URL, _ rhs: URL) -> Bool {
        let lv = (try? lhs.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        let rv = (try? rhs.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        if let lv, let rv {
            return lv.isEqual(rv)
        }
        return true
    }
}
