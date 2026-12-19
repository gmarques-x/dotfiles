import Foundation

public struct EditorFileNode: Identifiable, Equatable, Sendable {
    public let id: String
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let isPackage: Bool
    public let isHidden: Bool
    public let isSymlink: Bool
    public let symlinkTarget: String?
    public let isBrokenSymlink: Bool

    public var isExpandable: Bool { isDirectory && !isPackage }

    public func displaySymlinkTarget(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        guard let symlinkTarget, !symlinkTarget.isEmpty else { return nil }
        let home = Self.standardize(homeDirectory).path
        if symlinkTarget == home { return "~" }
        if symlinkTarget.hasPrefix(home + "/") {
            return "~" + String(symlinkTarget.dropFirst(home.count))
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
        isBrokenSymlink: Bool = false
    ) {
        let std = Self.standardize(url)
        self.id = std.path
        self.url = std
        self.name = name
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.isHidden = isHidden
        self.isSymlink = isSymlink
        self.symlinkTarget = symlinkTarget
        self.isBrokenSymlink = isBrokenSymlink
    }

    public static func standardize(_ url: URL) -> URL {
        let path = url.standardizedFileURL.path
        if path.count > 1, path.hasSuffix("/") {
            return URL(fileURLWithPath: String(path.dropLast()))
        }
        return URL(fileURLWithPath: path)
    }
}

public struct EditorVisibleTreeRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let node: EditorFileNode
    public let depth: Int
    public let isExpanded: Bool
    public let isLoading: Bool
    public let ancestorHasMoreSiblings: [Bool]

    public init(
        node: EditorFileNode,
        depth: Int,
        isExpanded: Bool,
        isLoading: Bool,
        ancestorHasMoreSiblings: [Bool]
    ) {
        self.id = node.id
        self.node = node
        self.depth = depth
        self.isExpanded = isExpanded
        self.isLoading = isLoading
        self.ancestorHasMoreSiblings = ancestorHasMoreSiblings
    }
}

public enum EditorFileTreeService {
    private static let resourceKeys: Set<URLResourceKey> = [
        .nameKey,
        .isDirectoryKey,
        .isPackageKey,
        .isHiddenKey,
        .isSymbolicLinkKey
    ]

    public static func listDirectory(_ url: URL, includeHidden: Bool = false) throws -> [EditorFileNode] {
        let fm = FileManager.default
        let logicalDir = EditorFileNode.standardize(url)
        let resolvedDir = logicalDir.resolvingSymlinksInPath()
        let options: FileManager.DirectoryEnumerationOptions = includeHidden ? [] : [.skipsHiddenFiles]
        let items = try fm.contentsOfDirectory(
            at: resolvedDir,
            includingPropertiesForKeys: Array(resourceKeys),
            options: options
        )

        var nodes: [EditorFileNode] = []
        nodes.reserveCapacity(items.count)

        for itemURL in items {
            let values = try? itemURL.resourceValues(forKeys: resourceKeys)
            let name = values?.name ?? itemURL.lastPathComponent
            let isHidden = (values?.isHidden ?? false) || name.hasPrefix(".")
            if !includeHidden && isHidden { continue }

            let isSymlink = values?.isSymbolicLink ?? false
            var isDir = values?.isDirectory ?? false
            var isPackage = values?.isPackage ?? false
            var symlinkTarget: String?
            var isBrokenSymlink = false
            if isSymlink {
                symlinkTarget = try? fm.destinationOfSymbolicLink(atPath: itemURL.path)
                var targetIsDir: ObjCBool = false
                let exists = fm.fileExists(atPath: itemURL.path, isDirectory: &targetIsDir)
                isBrokenSymlink = !exists
                if exists {
                    let targetURL = itemURL.resolvingSymlinksInPath()
                    if let targetValues = try? targetURL.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) {
                        isDir = targetValues.isDirectory ?? targetIsDir.boolValue
                        isPackage = targetValues.isPackage ?? false
                    } else {
                        isDir = targetIsDir.boolValue
                    }
                }
            }

            let logicalItemURL = logicalDir.appendingPathComponent(itemURL.lastPathComponent)
            nodes.append(EditorFileNode(
                url: logicalItemURL,
                name: name,
                isDirectory: isDir,
                isPackage: isPackage,
                isHidden: isHidden,
                isSymlink: isSymlink,
                symlinkTarget: symlinkTarget,
                isBrokenSymlink: isBrokenSymlink
            ))
        }

        return nodes.sorted { lhs, rhs in
            if lhs.isExpandable != rhs.isExpandable { return lhs.isExpandable }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    public static func flattenTree(
        rootEntries: [EditorFileNode],
        childrenByPath: [String: [EditorFileNode]],
        expandedPaths: Set<String>,
        loadingPaths: Set<String>
    ) -> [EditorVisibleTreeRow] {
        var rows: [EditorVisibleTreeRow] = []

        func appendLevel(_ entries: [EditorFileNode], depth: Int, flags: [Bool]) {
            let count = entries.count
            for (idx, node) in entries.enumerated() {
                let hasMore = idx < count - 1
                let isExpanded = node.isExpandable && expandedPaths.contains(node.id)
                let isLoading = node.isExpandable && loadingPaths.contains(node.id)
                rows.append(EditorVisibleTreeRow(
                    node: node,
                    depth: depth,
                    isExpanded: isExpanded,
                    isLoading: isLoading,
                    ancestorHasMoreSiblings: flags
                ))
                if isExpanded, let children = childrenByPath[node.id] {
                    appendLevel(children, depth: depth + 1, flags: flags + [hasMore])
                }
            }
        }

        appendLevel(rootEntries, depth: 0, flags: [])
        return rows
    }

    /// Returns ordered ancestor folder paths strictly between `rootURL` and `fileURL` (including `fileURL`'s parent if nested under `rootURL`).
    public static func ancestorPaths(from rootURL: URL, to fileURL: URL) -> [String] {
        let rootPath = EditorFileNode.standardize(rootURL).path
        let filePath = EditorFileNode.standardize(fileURL).path
        guard filePath != rootPath else { return [] }

        let parentPath = EditorFileNode.standardize(fileURL.deletingLastPathComponent()).path
        if parentPath == rootPath { return [] }

        let prefix = rootPath == "/" ? "/" : rootPath + "/"
        guard parentPath.hasPrefix(prefix) else { return [] }

        let relative = String(parentPath.dropFirst(prefix.count))
        let parts = relative.split(separator: "/").map(String.init)
        var current = EditorFileNode.standardize(rootURL)
        var result: [String] = []
        for part in parts {
            current = current.appendingPathComponent(part, isDirectory: true)
            result.append(EditorFileNode.standardize(current).path)
        }
        return result
    }
}
