import Foundation

public struct BreadcrumbSegment: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let url: URL
    public let isHome: Bool
    public let isSystemRoot: Bool

    public init(id: String, title: String, url: URL, isHome: Bool = false, isSystemRoot: Bool = false) {
        self.id = id
        self.title = title
        self.url = url
        self.isHome = isHome
        self.isSystemRoot = isSystemRoot
    }
}

public enum BreadcrumbBuilder {
    public static func segments(
        for url: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        bootVolumeName: String = "Macintosh HD"
    ) -> [BreadcrumbSegment] {
        let normalizedURL = normalize(url)
        let normalizedHome = normalize(homeDirectory)
        let trashURL = normalize(normalizedHome.appendingPathComponent(".Trash", isDirectory: true))

        let path = normalizedURL.path
        let homePath = normalizedHome.path
        let trashPath = trashURL.path

        if path == trashPath {
            return [BreadcrumbSegment(id: trashPath, title: "Trash", url: trashURL)]
        }

        if path == homePath || path.hasPrefix(homePath + "/") {
            var result: [BreadcrumbSegment] = [
                BreadcrumbSegment(id: homePath, title: "~", url: normalizedHome, isHome: true)
            ]
            if path != homePath {
                let relative = String(path.dropFirst(homePath.count + 1))
                let parts = relative.split(separator: "/").map(String.init)
                var current = normalizedHome
                for part in parts {
                    current = current.appendingPathComponent(part, isDirectory: true)
                    result.append(BreadcrumbSegment(id: current.path, title: part, url: current))
                }
            }
            return result
        }

        let rootURL = URL(fileURLWithPath: "/", isDirectory: true)
        var result: [BreadcrumbSegment] = [
            BreadcrumbSegment(id: "/", title: bootVolumeName, url: rootURL, isSystemRoot: true)
        ]

        if path != "/" {
            let parts = path.split(separator: "/").map(String.init)
            var current = rootURL
            for part in parts {
                current = current.appendingPathComponent(part, isDirectory: true)
                result.append(BreadcrumbSegment(id: current.path, title: part, url: current))
            }
        }

        return result
    }

    private static func normalize(_ url: URL) -> URL {
        let path = url.standardizedFileURL.path
        if path.count > 1, path.hasSuffix("/") {
            return URL(fileURLWithPath: String(path.dropLast()), isDirectory: true)
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}

public enum PathResolver {
    public static func resolve(
        input: String,
        relativeTo currentDirectory: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return currentDirectory.standardizedFileURL
        }

        let expanded: String
        if trimmed == "~" {
            expanded = homeDirectory.path
        } else if trimmed.hasPrefix("~/") {
            let suffix = String(trimmed.dropFirst(2))
            expanded = homeDirectory.appendingPathComponent(suffix).path
        } else if trimmed.hasPrefix("/") {
            expanded = trimmed
        } else {
            expanded = currentDirectory.appendingPathComponent(trimmed).path
        }

        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        let path = url.path
        if path.count > 1, path.hasSuffix("/") {
            return URL(fileURLWithPath: String(path.dropLast()), isDirectory: true)
        }
        return url
    }
}
