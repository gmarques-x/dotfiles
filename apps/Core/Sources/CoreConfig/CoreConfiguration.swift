import Foundation

public enum QuickTapAction: String, Codable, CaseIterable, Sendable {
    case none
    case escape
    case capsLock

    public var displayName: String {
        switch self {
        case .none: return "None"
        case .escape: return "Escape"
        case .capsLock: return "Toggle Caps Lock"
        }
    }
}

public struct GeneralConfig: Equatable, Codable, Sendable {
    public var launchAtLogin: Bool
    public var autoDisableConflictingMacOSShortcuts: Bool

    public init(
        launchAtLogin: Bool = false,
        autoDisableConflictingMacOSShortcuts: Bool = true
    ) {
        self.launchAtLogin = launchAtLogin
        self.autoDisableConflictingMacOSShortcuts = autoDisableConflictingMacOSShortcuts
    }

    private enum CodingKeys: String, CodingKey {
        case launchAtLogin
        case autoDisableConflictingMacOSShortcuts
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        self.autoDisableConflictingMacOSShortcuts =
            try container.decodeIfPresent(Bool.self, forKey: .autoDisableConflictingMacOSShortcuts) ?? true
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(launchAtLogin, forKey: .launchAtLogin)
        try container.encode(autoDisableConflictingMacOSShortcuts, forKey: .autoDisableConflictingMacOSShortcuts)
    }
}

public struct HyperkeyConfig: Equatable, Codable, Sendable {
    public static let quickTapThresholdMsRange = 50...1000

    public var enabled: Bool
    public var quickTapAction: QuickTapAction
    public var quickTapThresholdMs: Int

    public init(
        enabled: Bool = true,
        quickTapAction: QuickTapAction = .none,
        quickTapThresholdMs: Int = 200
    ) {
        self.enabled = enabled
        self.quickTapAction = quickTapAction
        self.quickTapThresholdMs = Self.clampQuickTapThreshold(quickTapThresholdMs)
    }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case quickTapAction
        case quickTapThresholdMs
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        if let rawAction = try container.decodeIfPresent(String.self, forKey: .quickTapAction) {
            self.quickTapAction = QuickTapAction(rawValue: rawAction) ?? .none
        } else {
            self.quickTapAction = .none
        }
        let rawThreshold = try container.decodeIfPresent(Int.self, forKey: .quickTapThresholdMs) ?? 200
        self.quickTapThresholdMs = Self.clampQuickTapThreshold(rawThreshold)
    }

    public static func clampQuickTapThreshold(_ value: Int) -> Int {
        min(max(value, quickTapThresholdMsRange.lowerBound), quickTapThresholdMsRange.upperBound)
    }
}

public struct WindowsConfig: Equatable, Codable, Sendable {
    public static let gapPxRange = 0...64

    public var enabled: Bool
    public var gapPx: Int
    public var dragSnapEnabled: Bool
    public var shortcuts: [WindowAction: KeyShortcut]

    public init(
        enabled: Bool = true,
        gapPx: Int = 0,
        dragSnapEnabled: Bool = true,
        shortcuts: [WindowAction: KeyShortcut] = WindowsConfig.defaultShortcuts
    ) {
        self.enabled = enabled
        self.gapPx = Self.clampGapPx(gapPx)
        self.dragSnapEnabled = dragSnapEnabled
        self.shortcuts = shortcuts
    }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case gapPx
        case dragSnapEnabled
        case shortcuts
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        let rawGap = try container.decodeIfPresent(Int.self, forKey: .gapPx) ?? 0
        self.gapPx = Self.clampGapPx(rawGap)
        self.dragSnapEnabled = try container.decodeIfPresent(Bool.self, forKey: .dragSnapEnabled) ?? true

        if let rawShortcuts = try container.decodeIfPresent([String: KeyShortcut].self, forKey: .shortcuts) {
            var filtered: [WindowAction: KeyShortcut] = [:]
            filtered.reserveCapacity(rawShortcuts.count)
            for (rawAction, shortcut) in rawShortcuts {
                if let action = WindowAction(rawValue: rawAction) {
                    filtered[action] = shortcut
                }
            }
            self.shortcuts = filtered
        } else {
            self.shortcuts = Self.defaultShortcuts
        }
    }

    public static func clampGapPx(_ value: Int) -> Int {
        min(max(value, gapPxRange.lowerBound), gapPxRange.upperBound)
    }

    public static var defaultShortcuts: [WindowAction: KeyShortcut] {
        var map: [WindowAction: KeyShortcut] = [:]
        let pairs: [(WindowAction, String)] = [
            (.leftHalf, "hyper+left"),
            (.rightHalf, "hyper+right"),
            (.topHalf, "hyper+up"),
            (.bottomHalf, "hyper+down"),
            (.topLeft, "hyper+u"),
            (.topRight, "hyper+i"),
            (.bottomLeft, "hyper+j"),
            (.bottomRight, "hyper+k"),
            (.leftThird, "hyper+d"),
            (.centerThird, "hyper+f"),
            (.rightThird, "hyper+g"),
            (.firstTwoThirds, "hyper+e"),
            (.lastTwoThirds, "hyper+r"),
            (.maximize, "hyper+return"),
            (.almostMaximize, "hyper+m"),
            (.center, "hyper+c"),
            (.makeSmaller, "hyper+-"),
            (.makeLarger, "hyper+="),
            (.restore, "hyper+delete"),
            (.previousDisplay, "hyper+,"),
            (.nextDisplay, "hyper+."),
            (.previousDesktop, "hyper+["),
            (.nextDesktop, "hyper+]")
        ]
        for (action, str) in pairs {
            if let shortcut = KeyShortcut(string: str) {
                map[action] = shortcut
            }
        }
        return map
    }
}

public struct LauncherBinding: Identifiable, Hashable, Codable, Sendable {
    public static let finderBundleIdentifier = "com.apple.finder"
    public static let finderAppPath = "/System/Library/CoreServices/Finder.app"
    private static let defaultFinderID = UUID(uuidString: "A1200000-0000-4000-8000-00000000F10E")!

    public var id: UUID
    public var shortcut: KeyShortcut?
    public var bundleIdentifier: String
    public var appPath: String
    public var appName: String
    public var toggleHide: Bool

    public var isPersistent: Bool {
        bundleIdentifier == Self.finderBundleIdentifier
    }

    public init(
        id: UUID = UUID(),
        shortcut: KeyShortcut? = nil,
        bundleIdentifier: String,
        appPath: String,
        appName: String,
        toggleHide: Bool = true
    ) {
        self.id = id
        self.shortcut = shortcut
        self.bundleIdentifier = bundleIdentifier
        self.appPath = appPath
        self.appName = appName
        self.toggleHide = toggleHide
    }

    public static func defaultFinderBinding() -> LauncherBinding {
        LauncherBinding(
            id: defaultFinderID,
            shortcut: nil,
            bundleIdentifier: finderBundleIdentifier,
            appPath: finderAppPath,
            appName: "Finder",
            toggleHide: true
        )
    }
}

public struct LauncherConfig: Equatable, Codable, Sendable {
    public var enabled: Bool
    public var bindings: [LauncherBinding]

    public init(enabled: Bool = true, bindings: [LauncherBinding] = []) {
        self.enabled = enabled
        self.bindings = Self.normalizedBindings(bindings)
    }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case bindings
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        let rawBindings = try container.decodeIfPresent([LauncherBinding].self, forKey: .bindings) ?? []
        self.bindings = Self.normalizedBindings(rawBindings)
    }

    public static func normalizedBindings(_ bindings: [LauncherBinding]) -> [LauncherBinding] {
        var result: [LauncherBinding] = []
        result.reserveCapacity(bindings.count + 1)
        var seenFinder = false

        for binding in bindings {
            if binding.bundleIdentifier == LauncherBinding.finderBundleIdentifier {
                guard !seenFinder else { continue }
                seenFinder = true
                result.append(binding)
            } else {
                result.append(binding)
            }
        }

        if !seenFinder {
            result.insert(LauncherBinding.defaultFinderBinding(), at: 0)
        }

        return result
    }
}

public struct SwitcherConfig: Equatable, Codable, Sendable {
    public static let thumbnailWidthRange = 120...600
    public static let maxColumnsRange = 1...12

    public var enabled: Bool
    public var includeOtherDesktops: Bool
    public var includeMinimized: Bool
    public var includeHidden: Bool
    public var includeWindowlessApps: Bool
    public var showAppIcons: Bool
    public var thumbnailWidth: Int
    public var maxColumns: Int

    public init(
        enabled: Bool = true,
        includeOtherDesktops: Bool = true,
        includeMinimized: Bool = true,
        includeHidden: Bool = false,
        includeWindowlessApps: Bool = true,
        showAppIcons: Bool = true,
        thumbnailWidth: Int = 260,
        maxColumns: Int = 5
    ) {
        self.enabled = enabled
        self.includeOtherDesktops = includeOtherDesktops
        self.includeMinimized = includeMinimized
        self.includeHidden = includeHidden
        self.includeWindowlessApps = includeWindowlessApps
        self.showAppIcons = showAppIcons
        self.thumbnailWidth = Self.clampThumbnailWidth(thumbnailWidth)
        self.maxColumns = Self.clampMaxColumns(maxColumns)
    }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case includeOtherDesktops
        case includeMinimized
        case includeHidden
        case includeWindowlessApps
        case showAppIcons
        case thumbnailWidth
        case maxColumns
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.includeOtherDesktops = try container.decodeIfPresent(Bool.self, forKey: .includeOtherDesktops) ?? true
        self.includeMinimized = try container.decodeIfPresent(Bool.self, forKey: .includeMinimized) ?? true
        self.includeHidden = try container.decodeIfPresent(Bool.self, forKey: .includeHidden) ?? false
        self.includeWindowlessApps = try container.decodeIfPresent(Bool.self, forKey: .includeWindowlessApps) ?? true
        self.showAppIcons = try container.decodeIfPresent(Bool.self, forKey: .showAppIcons) ?? true
        let rawWidth = try container.decodeIfPresent(Int.self, forKey: .thumbnailWidth) ?? 260
        self.thumbnailWidth = Self.clampThumbnailWidth(rawWidth)
        let rawColumns = try container.decodeIfPresent(Int.self, forKey: .maxColumns) ?? 5
        self.maxColumns = Self.clampMaxColumns(rawColumns)
    }

    public static func clampThumbnailWidth(_ value: Int) -> Int {
        min(max(value, thumbnailWidthRange.lowerBound), thumbnailWidthRange.upperBound)
    }

    public static func clampMaxColumns(_ value: Int) -> Int {
        min(max(value, maxColumnsRange.lowerBound), maxColumnsRange.upperBound)
    }
}

public struct CoreConfiguration: Equatable, Codable, Sendable {
    public var version: Int
    public var general: GeneralConfig
    public var hyperkey: HyperkeyConfig
    public var windows: WindowsConfig
    public var launcher: LauncherConfig
    public var switcher: SwitcherConfig

    public init(
        version: Int = 1,
        general: GeneralConfig = GeneralConfig(),
        hyperkey: HyperkeyConfig = HyperkeyConfig(),
        windows: WindowsConfig = WindowsConfig(),
        launcher: LauncherConfig = LauncherConfig(),
        switcher: SwitcherConfig = SwitcherConfig()
    ) {
        self.version = max(1, version)
        self.general = general
        self.hyperkey = hyperkey
        self.windows = windows
        self.launcher = launcher
        self.switcher = switcher
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case general
        case hyperkey
        case windows
        case launcher
        case switcher
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.version = max(1, try container.decodeIfPresent(Int.self, forKey: .version) ?? 1)
        self.general = try container.decodeIfPresent(GeneralConfig.self, forKey: .general) ?? GeneralConfig()
        self.hyperkey = try container.decodeIfPresent(HyperkeyConfig.self, forKey: .hyperkey) ?? HyperkeyConfig()
        self.windows = try container.decodeIfPresent(WindowsConfig.self, forKey: .windows) ?? WindowsConfig()
        self.launcher = try container.decodeIfPresent(LauncherConfig.self, forKey: .launcher) ?? LauncherConfig()
        self.switcher = try container.decodeIfPresent(SwitcherConfig.self, forKey: .switcher) ?? SwitcherConfig()
    }

    public static let `default` = CoreConfiguration()
}
