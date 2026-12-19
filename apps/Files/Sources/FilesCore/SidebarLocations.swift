import Foundation

public struct FavoriteItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var path: String
    public var customName: String?
    public var iconName: String?

    public init(id: UUID = UUID(), path: String, customName: String? = nil, iconName: String? = nil) {
        self.id = id
        self.path = Self.normalizePath(path)
        self.customName = customName
        self.iconName = iconName
    }

    public var url: URL {
        URL(fileURLWithPath: path, isDirectory: true)
    }

    public func displayName(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        if let customName, !customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return customName
        }
        let homePath = Self.normalizePath(homeDirectory.path)
        if path == homePath {
            return homeDirectory.lastPathComponent.isEmpty ? "Home" : homeDirectory.lastPathComponent
        }
        if path == "/" {
            return "Macintosh HD"
        }
        let last = url.lastPathComponent
        return last.isEmpty ? path : last
    }

    public func symbolName(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        if let iconName, !iconName.isEmpty {
            return iconName
        }
        let homePath = Self.normalizePath(homeDirectory.path)
        switch path {
        case homePath:
            return "house"
        case homePath + "/Desktop":
            return "menubar.dock.rectangle"
        case homePath + "/Documents":
            return "doc.text"
        case homePath + "/Downloads":
            return "arrow.down.circle"
        case homePath + "/Developer":
            return "hammer"
        case homePath + "/Notes":
            return "book"
        case homePath + "/Pictures":
            return "photo"
        case homePath + "/Music":
            return "music.note"
        case homePath + "/Movies":
            return "film"
        case "/Applications":
            return "app.badge"
        default:
            return "folder"
        }
    }

    public static func normalizePath(_ raw: String) -> String {
        let expanded = (raw as NSString).expandingTildeInPath
        let std = URL(fileURLWithPath: expanded).standardizedFileURL.path
        if std.count > 1, std.hasSuffix("/") {
            return String(std.dropLast())
        }
        return std
    }
}

public struct CloudStorageProvider: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let url: URL
    public let symbolName: String

    public init(id: String, name: String, url: URL, symbolName: String) {
        self.id = id
        self.name = name
        self.url = url
        self.symbolName = symbolName
    }
}

public enum SystemLocationKind: String, Equatable, Sendable {
    case bootDisk
    case externalVolume
    case network
    case trash
}

public struct SystemLocation: Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: SystemLocationKind
    public let name: String
    public let url: URL?
    public let symbolName: String
    public let isEjectable: Bool

    public init(
        id: String,
        kind: SystemLocationKind,
        name: String,
        url: URL?,
        symbolName: String,
        isEjectable: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.url = url
        self.symbolName = symbolName
        self.isEjectable = isEjectable
    }
}

public enum CloudStorageDiscovery {
    public static func discover(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) -> [CloudStorageProvider] {
        var providers: [CloudStorageProvider] = []
        var seenRealPaths = Set<String>()

        func appendIfDirectory(url: URL, name: String, symbol: String) {
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
                return
            }
            let real = url.resolvingSymlinksInPath().standardizedFileURL.path
            guard seenRealPaths.insert(real).inserted else { return }
            providers.append(CloudStorageProvider(id: real, name: name, url: url.standardizedFileURL, symbolName: symbol))
        }

        // iCloud Drive
        let iCloudURL = homeDirectory
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Mobile Documents", isDirectory: true)
            .appendingPathComponent("com~apple~CloudDocs", isDirectory: true)
        appendIfDirectory(url: iCloudURL, name: "iCloud Drive", symbol: "icloud")

        // ~/Library/CloudStorage/*
        let cloudStorageRoot = homeDirectory
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("CloudStorage", isDirectory: true)
        if let children = try? fileManager.contentsOfDirectory(
            at: cloudStorageRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            let sorted = children.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            for child in sorted {
                let rawName = child.lastPathComponent
                let (displayName, symbol) = formatProvider(rawName: rawName)
                appendIfDirectory(url: child, name: displayName, symbol: symbol)
            }
        }

        // Fallback ~/OneDrive and ~/OneDrive*
        if let homeChildren = try? fileManager.contentsOfDirectory(
            at: homeDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            let oneDrives = homeChildren
                .filter { $0.lastPathComponent.hasPrefix("OneDrive") }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            for url in oneDrives {
                let (displayName, symbol) = formatProvider(rawName: url.lastPathComponent)
                appendIfDirectory(url: url, name: displayName, symbol: symbol)
            }
        }

        return providers
    }

    public static func formatProvider(rawName: String) -> (name: String, symbol: String) {
        if rawName == "OneDrive" || rawName == "OneDrive-Personal" {
            return ("OneDrive", "cloud")
        }
        if rawName.hasPrefix("OneDrive-") {
            let suffix = String(rawName.dropFirst("OneDrive-".count))
                .replacingOccurrences(of: "-", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (suffix.isEmpty ? "OneDrive" : "OneDrive – \(suffix)", "cloud")
        }
        if rawName.hasPrefix("GoogleDrive-") {
            return ("Google Drive", "externaldrive.badge.icloud")
        }
        if rawName == "GoogleDrive" || rawName == "Google Drive" {
            return ("Google Drive", "externaldrive.badge.icloud")
        }
        if rawName == "Dropbox" || rawName.hasPrefix("Dropbox-") {
            return ("Dropbox", "shippingbox")
        }
        if rawName == "Box-Box" || rawName == "Box" {
            return ("Box", "archivebox")
        }
        if rawName.lowercased().contains("proton") {
            return ("Proton Drive", "lock.icloud")
        }
        return (rawName, "cloud")
    }
}

public enum SystemLocationDiscovery {
    public static func bootVolumeName(fileManager: FileManager = .default) -> String {
        let rootURL = URL(fileURLWithPath: "/", isDirectory: true)
        if let values = try? rootURL.resourceValues(forKeys: [.volumeLocalizedNameKey, .volumeNameKey]),
           let name = values.volumeLocalizedName ?? values.volumeName,
           !name.isEmpty {
            return name
        }
        return "Macintosh HD"
    }

    public static func discover(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) -> [SystemLocation] {
        var result: [SystemLocation] = []

        // Boot disk
        let rootURL = URL(fileURLWithPath: "/", isDirectory: true)
        result.append(SystemLocation(
            id: "system.boot",
            kind: .bootDisk,
            name: bootVolumeName(fileManager: fileManager),
            url: rootURL,
            symbolName: "internaldrive",
            isEjectable: false
        ))

        // External local volumes
        if let volumes = fileManager.mountedVolumeURLs(
            includingResourceValuesForKeys: [
                .volumeNameKey,
                .volumeLocalizedNameKey,
                .volumeIsLocalKey,
                .volumeIsEjectableKey,
                .volumeIsRemovableKey,
                .volumeIsInternalKey,
                .volumeIsBrowsableKey
            ],
            options: [.skipHiddenVolumes]
        ) {
            let rootReal = rootURL.resolvingSymlinksInPath().path
            let sorted = volumes.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            for vol in sorted {
                let real = vol.resolvingSymlinksInPath().path
                if real == rootReal || real == "/" { continue }
                guard let values = try? vol.resourceValues(forKeys: [
                    .volumeNameKey,
                    .volumeLocalizedNameKey,
                    .volumeIsLocalKey,
                    .volumeIsEjectableKey,
                    .volumeIsRemovableKey,
                    .volumeIsInternalKey,
                    .volumeIsBrowsableKey
                ]) else { continue }
                if values.volumeIsLocal == false { continue }
                if values.volumeIsBrowsable == false { continue }
                let name = values.volumeLocalizedName ?? values.volumeName ?? vol.lastPathComponent
                let ejectable = (values.volumeIsEjectable ?? false) || (values.volumeIsRemovable ?? false) || (values.volumeIsInternal == false)
                result.append(SystemLocation(
                    id: "volume.\(vol.path)",
                    kind: .externalVolume,
                    name: name,
                    url: vol,
                    symbolName: "externaldrive",
                    isEjectable: ejectable
                ))
            }
        }

        // Network (virtual view listing mounted shares + Bonjour servers)
        result.append(SystemLocation(
            id: "system.network",
            kind: .network,
            name: "Network",
            url: nil,
            symbolName: "network",
            isEjectable: false
        ))

        // Trash (no AirDrop per user request)
        let trashURL = homeDirectory.appendingPathComponent(".Trash", isDirectory: true)
        result.append(SystemLocation(
            id: "system.trash",
            kind: .trash,
            name: "Trash",
            url: trashURL,
            symbolName: "trash",
            isEjectable: false
        ))

        return result
    }
}
