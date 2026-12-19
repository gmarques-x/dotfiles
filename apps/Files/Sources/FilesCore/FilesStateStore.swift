import Foundation

public struct SavedNetworkShare: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var address: String

    public init(id: UUID = UUID(), name: String, address: String) {
        self.id = id
        self.address = Self.normalizeAddress(address)
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = trimmedName.isEmpty ? Self.derivedName(for: self.address) : trimmedName
    }

    public static func normalizeAddress(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") && trimmed.count > 8 {
            trimmed.removeLast()
        }
        return trimmed
    }

    public static func derivedName(for address: String) -> String {
        guard let url = URL(string: address) else { return address }
        let pathComponent = url.lastPathComponent
        if !pathComponent.isEmpty && pathComponent != "/" {
            return pathComponent
        }
        return url.host ?? address
    }
}

public struct FilesPersistedState: Codable, Equatable, Sendable {
    public var favorites: [FavoriteItem]
    public var savedNetworkShares: [SavedNetworkShare]
    public var showHiddenFiles: Bool
    public var sortKey: FileSortKey
    public var sortAscending: Bool
    public var foldersFirst: Bool
    public var sidebarVisible: Bool
    public var sidebarWidth: Double

    enum CodingKeys: String, CodingKey {
        case favorites
        case savedNetworkShares
        case showHiddenFiles
        case sortKey
        case sortAscending
        case foldersFirst
        case sidebarVisible
        case sidebarWidth
    }

    public init(
        favorites: [FavoriteItem],
        savedNetworkShares: [SavedNetworkShare] = [],
        showHiddenFiles: Bool = false,
        sortKey: FileSortKey = .name,
        sortAscending: Bool = true,
        foldersFirst: Bool = true,
        sidebarVisible: Bool = true,
        sidebarWidth: Double = 220
    ) {
        self.favorites = favorites
        self.savedNetworkShares = savedNetworkShares
        self.showHiddenFiles = showHiddenFiles
        self.sortKey = sortKey
        self.sortAscending = sortAscending
        self.foldersFirst = foldersFirst
        self.sidebarVisible = sidebarVisible
        self.sidebarWidth = sidebarWidth
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.favorites = try container.decodeIfPresent([FavoriteItem].self, forKey: .favorites) ?? []
        self.savedNetworkShares = try container.decodeIfPresent([SavedNetworkShare].self, forKey: .savedNetworkShares) ?? []
        self.showHiddenFiles = try container.decodeIfPresent(Bool.self, forKey: .showHiddenFiles) ?? false
        self.sortKey = try container.decodeIfPresent(FileSortKey.self, forKey: .sortKey) ?? .name
        self.sortAscending = try container.decodeIfPresent(Bool.self, forKey: .sortAscending) ?? true
        self.foldersFirst = try container.decodeIfPresent(Bool.self, forKey: .foldersFirst) ?? true
        self.sidebarVisible = try container.decodeIfPresent(Bool.self, forKey: .sidebarVisible) ?? true
        self.sidebarWidth = try container.decodeIfPresent(Double.self, forKey: .sidebarWidth) ?? 220
    }

    public static func defaultFavorites(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) -> [FavoriteItem] {
        let candidates: [(url: URL, customName: String?)] = [
            (homeDirectory, nil),
            (homeDirectory.appendingPathComponent("Desktop"), "Desktop"),
            (homeDirectory.appendingPathComponent("Documents"), "Documents"),
            (homeDirectory.appendingPathComponent("Downloads"), "Downloads"),
            (URL(fileURLWithPath: "/Applications"), "Applications"),
            (homeDirectory.appendingPathComponent("Developer"), "Developer"),
            (homeDirectory.appendingPathComponent("Notes"), "Notes")
        ]
        var items: [FavoriteItem] = []
        for candidate in candidates {
            var isDir: ObjCBool = false
            if fileManager.fileExists(atPath: candidate.url.path, isDirectory: &isDir), isDir.boolValue {
                items.append(FavoriteItem(path: candidate.url.path, customName: candidate.customName))
            }
        }
        return items
    }

    public static func defaultState(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) -> FilesPersistedState {
        FilesPersistedState(favorites: defaultFavorites(homeDirectory: homeDirectory, fileManager: fileManager))
    }

    public mutating func addFavorite(url: URL, customName: String? = nil) -> Bool {
        let normalized = FavoriteItem.normalizePath(url.path)
        guard !favorites.contains(where: { FavoriteItem.normalizePath($0.path) == normalized }) else {
            return false
        }
        favorites.append(FavoriteItem(path: normalized, customName: customName))
        return true
    }

    public mutating func removeFavorite(id: UUID) {
        favorites.removeAll { $0.id == id }
    }

    public mutating func moveFavorite(id: UUID, before targetID: UUID?) {
        guard let sourceIndex = favorites.firstIndex(where: { $0.id == id }) else { return }
        let moved = favorites.remove(at: sourceIndex)
        guard let targetID, let targetIndex = favorites.firstIndex(where: { $0.id == targetID }) else {
            favorites.append(moved)
            return
        }
        favorites.insert(moved, at: targetIndex)
    }

    public mutating func moveFavorites(from offsets: IndexSet, to destination: Int) {
        let sortedOffsets = offsets.sorted()
        let moving = sortedOffsets.map { favorites[$0] }
        let removedBeforeDestination = sortedOffsets.filter { $0 < destination }.count
        for index in sortedOffsets.reversed() {
            favorites.remove(at: index)
        }
        let insertIndex = max(0, min(favorites.count, destination - removedBeforeDestination))
        favorites.insert(contentsOf: moving, at: insertIndex)
    }

    @discardableResult
    public mutating func addSavedNetworkShare(name: String, address: String) -> Bool {
        let normalized = SavedNetworkShare.normalizeAddress(address)
        guard !normalized.isEmpty else { return false }
        guard !savedNetworkShares.contains(where: { SavedNetworkShare.normalizeAddress($0.address).lowercased() == normalized.lowercased() }) else {
            return false
        }
        savedNetworkShares.append(SavedNetworkShare(name: name, address: normalized))
        return true
    }

    public mutating func removeSavedNetworkShare(id: UUID) {
        savedNetworkShares.removeAll { $0.id == id }
    }
}

public final class FilesStateStore: @unchecked Sendable {
    public let stateFileURL: URL

    public init(stateFileURL: URL = FilesStateStore.defaultStateFileURL()) {
        self.stateFileURL = stateFileURL
    }

    public static func defaultStateFileURL(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        let configBase: URL
        if let raw = environment["XDG_CONFIG_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            configBase = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            configBase = homeDirectory.appendingPathComponent(".config", isDirectory: true)
        }
        return configBase
            .appendingPathComponent("files", isDirectory: true)
            .appendingPathComponent("state.json", isDirectory: false)
    }

    public func load(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) -> FilesPersistedState {
        guard let data = try? Data(contentsOf: stateFileURL),
              let decoded = try? JSONDecoder().decode(FilesPersistedState.self, from: data) else {
            return FilesPersistedState.defaultState(homeDirectory: homeDirectory, fileManager: fileManager)
        }
        return decoded
    }

    public func save(_ state: FilesPersistedState) throws {
        let fm = FileManager.default
        let dir = stateFileURL.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)

        let tempURL = dir.appendingPathComponent(".state.\(UUID().uuidString).tmp")
        try data.write(to: tempURL, options: [.atomic])
        if fm.fileExists(atPath: stateFileURL.path) {
            _ = try fm.replaceItemAt(stateFileURL, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: stateFileURL)
        }
    }
}
