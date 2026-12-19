import Foundation

public struct EditorPersistedState: Codable, Equatable, Sendable {
    public var sidebarVisible: Bool
    public var sidebarWidth: Double
    public var showHiddenFiles: Bool
    public var fontSize: Double
    public var wordWrap: Bool
    public var openFilesInPanes: Bool

    public init(
        sidebarVisible: Bool = false,
        sidebarWidth: Double = 240,
        showHiddenFiles: Bool = false,
        fontSize: Double = 12.5,
        wordWrap: Bool = true,
        openFilesInPanes: Bool = true
    ) {
        self.sidebarVisible = sidebarVisible
        self.sidebarWidth = sidebarWidth
        self.showHiddenFiles = showHiddenFiles
        self.fontSize = fontSize
        self.wordWrap = wordWrap
        self.openFilesInPanes = openFilesInPanes
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.sidebarVisible = try container.decodeIfPresent(Bool.self, forKey: .sidebarVisible) ?? false
        self.sidebarWidth = try container.decodeIfPresent(Double.self, forKey: .sidebarWidth) ?? 240
        self.showHiddenFiles = try container.decodeIfPresent(Bool.self, forKey: .showHiddenFiles) ?? false
        self.fontSize = try container.decodeIfPresent(Double.self, forKey: .fontSize) ?? 12.5
        self.wordWrap = try container.decodeIfPresent(Bool.self, forKey: .wordWrap) ?? true
        self.openFilesInPanes = try container.decodeIfPresent(Bool.self, forKey: .openFilesInPanes) ?? true
    }
}

public final class EditorStateStore: @unchecked Sendable {
    public let stateFileURL: URL

    public init(stateFileURL: URL = EditorStateStore.defaultStateFileURL()) {
        self.stateFileURL = stateFileURL
    }

    public static func defaultStateFileURL(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        let base: URL
        if let raw = environment["XDG_CONFIG_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            base = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            base = homeDirectory.appendingPathComponent(".config", isDirectory: true)
        }
        return base
            .appendingPathComponent("editor", isDirectory: true)
            .appendingPathComponent("state.json", isDirectory: false)
    }

    public func load() -> EditorPersistedState {
        guard let data = try? Data(contentsOf: stateFileURL),
              let decoded = try? JSONDecoder().decode(EditorPersistedState.self, from: data) else {
            return EditorPersistedState()
        }
        return decoded
    }

    public func save(_ state: EditorPersistedState) throws {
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
