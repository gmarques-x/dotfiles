import CoreConfig
import CoreGraphics
import Foundation

public struct WindowSnapshot: Identifiable, Equatable, Sendable {
    public let windowID: UInt32
    public let pid: Int32
    public let bundleIdentifier: String
    public let appName: String
    public let title: String
    public let frame: CGRect
    public var isMinimized: Bool
    public var isHidden: Bool
    public let isOnOtherDesktop: Bool
    public let spaceIndex: Int?

    public var id: String { "w-\(windowID)" }

    public init(
        windowID: UInt32,
        pid: Int32,
        bundleIdentifier: String,
        appName: String,
        title: String,
        frame: CGRect,
        isMinimized: Bool,
        isHidden: Bool,
        isOnOtherDesktop: Bool,
        spaceIndex: Int?
    ) {
        self.windowID = windowID
        self.pid = pid
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.title = title
        self.frame = frame
        self.isMinimized = isMinimized
        self.isHidden = isHidden
        self.isOnOtherDesktop = isOnOtherDesktop
        self.spaceIndex = spaceIndex
    }
}

public struct AppSnapshot: Identifiable, Equatable, Sendable {
    public let pid: Int32
    public let bundleIdentifier: String
    public let appName: String
    public var isHidden: Bool

    public var id: String { "a-\(pid)" }

    public init(pid: Int32, bundleIdentifier: String, appName: String, isHidden: Bool) {
        self.pid = pid
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.isHidden = isHidden
    }
}

public enum SwitcherItem: Identifiable, Equatable, Sendable {
    case window(WindowSnapshot)
    case windowlessApp(AppSnapshot)

    public var id: String {
        switch self {
        case .window(let w): return w.id
        case .windowlessApp(let a): return a.id
        }
    }

    public var pid: Int32 {
        switch self {
        case .window(let w): return w.pid
        case .windowlessApp(let a): return a.pid
        }
    }

    public var bundleIdentifier: String {
        switch self {
        case .window(let w): return w.bundleIdentifier
        case .windowlessApp(let a): return a.bundleIdentifier
        }
    }

    public var appName: String {
        switch self {
        case .window(let w): return w.appName
        case .windowlessApp(let a): return a.appName
        }
    }

    public var isHidden: Bool {
        switch self {
        case .window(let w): return w.isHidden
        case .windowlessApp(let a): return a.isHidden
        }
    }
}

public enum SpaceMembershipResolver {
    public static func isOnOtherDesktop(
        windowSpaces: [UInt64],
        activeSpaces: Set<UInt64>,
        isMinimized: Bool,
        isHidden: Bool
    ) -> Bool {
        guard !isMinimized, !isHidden, !windowSpaces.isEmpty, !activeSpaces.isEmpty else {
            return false
        }
        return !windowSpaces.contains(where: { activeSpaces.contains($0) })
    }
}

public struct SwitcherState: Equatable, Sendable {
    public var items: [SwitcherItem]
    public var selectedIndex: Int
    public var isVisible: Bool

    public var selectedItem: SwitcherItem? {
        guard items.indices.contains(selectedIndex) else { return nil }
        return items[selectedIndex]
    }

    public init(items: [SwitcherItem] = [], selectedIndex: Int = 0, isVisible: Bool = false) {
        self.items = items
        self.selectedIndex = items.isEmpty ? 0 : min(max(0, selectedIndex), items.count - 1)
        self.isVisible = isVisible && !items.isEmpty
    }

    /// Computes the initial selected card index when the switcher opens.
    /// - When going forward (`Cmd+Tab`), selects index `1` (the previously active item) if index `0`
    ///   represents the currently active window/app; otherwise selects index `0` (e.g. when Core's
    ///   own Settings window or an excluded app was frontmost).
    /// - When going backward (`Cmd+Shift+Tab`), selects the last item.
    public static func initialSelectionIndex(
        for sortedItems: [SwitcherItem],
        activeItemID: String?,
        activePID: Int32?,
        backward: Bool
    ) -> Int {
        guard sortedItems.count > 1 else { return 0 }
        if backward {
            return sortedItems.count - 1
        }
        guard let first = sortedItems.first else { return 0 }
        let isFirstCurrent: Bool
        if let activeItemID {
            if first.id == activeItemID {
                isFirstCurrent = true
            } else if let activePID, activeItemID == "a-\(activePID)" && first.pid == activePID {
                isFirstCurrent = true
            } else {
                isFirstCurrent = false
            }
        } else if let activePID {
            isFirstCurrent = (first.pid == activePID)
        } else {
            isFirstCurrent = true
        }
        return isFirstCurrent ? 1 : 0
    }

    public mutating func moveSelection(delta: Int) {
        guard !items.isEmpty else {
            selectedIndex = 0
            return
        }
        selectedIndex = ((selectedIndex + delta) % items.count + items.count) % items.count
    }

    public mutating func moveGrid(rowDelta: Int, columns: Int) {
        guard !items.isEmpty else { return }
        let cols = max(1, columns)
        let target = selectedIndex + rowDelta * cols
        if items.indices.contains(target) {
            selectedIndex = target
        } else if rowDelta > 0 {
            selectedIndex = items.count - 1
        } else if rowDelta < 0 {
            selectedIndex = 0
        }
    }

    @discardableResult
    public mutating func removeItem(id: String) -> Bool {
        guard let idx = items.firstIndex(where: { $0.id == id }) else {
            return false
        }
        items.remove(at: idx)
        if items.isEmpty {
            selectedIndex = 0
            isVisible = false
        } else if selectedIndex >= items.count {
            selectedIndex = items.count - 1
        } else if idx < selectedIndex {
            selectedIndex = max(0, selectedIndex - 1)
        }
        return true
    }

    /// Toggles minimized state for a window item, returning the new `isMinimized` value (or nil if not a window).
    /// Removes the item from state if it became minimized and `includeMinimized` is false.
    @discardableResult
    public mutating func toggleMinimized(id: String, includeMinimized: Bool) -> Bool? {
        guard let idx = items.firstIndex(where: { $0.id == id }),
              case .window(var win) = items[idx] else {
            return nil
        }
        win.isMinimized.toggle()
        if win.isMinimized && !includeMinimized {
            removeItem(id: id)
        } else {
            items[idx] = .window(win)
        }
        return win.isMinimized
    }

    /// Marks all items (windows and windowless apps) belonging to `pid` as hidden.
    /// Returns `true` if at least one item matched `pid`.
    @discardableResult
    public mutating func markHidden(pid: Int32) -> Bool {
        var matched = false
        for idx in items.indices where items[idx].pid == pid {
            matched = true
            switch items[idx] {
            case .window(var win):
                if !win.isHidden {
                    win.isHidden = true
                    items[idx] = .window(win)
                }
            case .windowlessApp(var app):
                if !app.isHidden {
                    app.isHidden = true
                    items[idx] = .windowlessApp(app)
                }
            }
        }
        return matched
    }
}

public final class SwitcherMRUTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var nextTick: UInt64 = 1
    private var itemTicks: [String: UInt64] = [:]
    private var lastAppTicks: [Int32: UInt64] = [:]
    private var unresolvedAppTicks: [Int32: UInt64] = [:]

    public init() {}

    public func recordFocus(itemID: String) {
        if itemID.hasPrefix("a-"), let pid = Int32(itemID.dropFirst(2)) {
            recordAppFocus(pid: pid)
            return
        }
        lock.withLock {
            let tick = allocateTickLocked()
            itemTicks[itemID] = tick
            pruneLockedIfNeeded()
        }
    }

    public func recordWindowFocus(windowID: UInt32, pid: Int32) {
        lock.withLock {
            let tick = allocateTickLocked()
            itemTicks["w-\(windowID)"] = tick
            lastAppTicks[pid] = tick
            unresolvedAppTicks.removeValue(forKey: pid)
            pruneLockedIfNeeded()
        }
    }

    public func recordAppFocus(pid: Int32) {
        lock.withLock {
            let tick = allocateTickLocked()
            itemTicks["a-\(pid)"] = tick
            lastAppTicks[pid] = tick
            unresolvedAppTicks[pid] = tick
            pruneLockedIfNeeded()
        }
    }

    public func recordItemFocus(_ item: SwitcherItem) {
        switch item {
        case .window(let win):
            recordWindowFocus(windowID: win.windowID, pid: win.pid)
        case .windowlessApp(let app):
            recordAppFocus(pid: app.pid)
        }
    }

    public func sort(_ items: [SwitcherItem]) -> [SwitcherItem] {
        let (itemSnapshot, appSnapshot, unresolvedSnapshot): ([String: UInt64], [Int32: UInt64], [Int32: UInt64]) = lock.withLock {
            (itemTicks, lastAppTicks, unresolvedAppTicks)
        }

        // For any PID with an unresolved app-level focus (e.g. windowless -> new window or AX failure),
        // grant that tick to at most ONE discovered window of that PID (the first in discovery order)
        // and only if no window of that PID already has an equal or newer direct window tick.
        var maxWindowTickByPID: [Int32: UInt64] = [:]
        for item in items {
            if case .window(let win) = item, let tick = itemSnapshot[win.id] {
                maxWindowTickByPID[win.pid] = max(maxWindowTickByPID[win.pid] ?? 0, tick)
            }
        }
        var inheritedWindowIDByPID: [Int32: String] = [:]
        for item in items {
            if case .window(let win) = item,
               inheritedWindowIDByPID[win.pid] == nil,
               let unresolvedTick = unresolvedSnapshot[win.pid],
               unresolvedTick > (maxWindowTickByPID[win.pid] ?? 0) {
                inheritedWindowIDByPID[win.pid] = win.id
            }
        }

        let effectiveTicks: [UInt64] = items.map { item in
            switch item {
            case .window(let win):
                if let direct = itemSnapshot[win.id] {
                    return direct
                }
                if inheritedWindowIDByPID[win.pid] == win.id,
                   let inherited = unresolvedSnapshot[win.pid] {
                    return inherited
                }
                return 0
            case .windowlessApp(let app):
                return max(itemSnapshot[app.id] ?? 0, appSnapshot[app.pid] ?? 0)
            }
        }

        return items.enumerated().sorted { lhs, rhs in
            let lTick = effectiveTicks[lhs.offset]
            let rTick = effectiveTicks[rhs.offset]
            if lTick != rTick {
                return lTick > rTick
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    private func allocateTickLocked() -> UInt64 {
        let tick = nextTick
        nextTick &+= 1
        if nextTick == 0 {
            nextTick = 1
        }
        return tick
    }

    private func pruneLockedIfNeeded() {
        if itemTicks.count > 512 {
            let keep = itemTicks.sorted { $0.value > $1.value }.prefix(256)
            itemTicks = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        if lastAppTicks.count > 256 {
            let keep = lastAppTicks.sorted { $0.value > $1.value }.prefix(128)
            lastAppTicks = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        if unresolvedAppTicks.count > 256 {
            let keep = unresolvedAppTicks.sorted { $0.value > $1.value }.prefix(128)
            unresolvedAppTicks = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
    }
}

public enum SwitcherFilter {
    public static func filter(_ items: [SwitcherItem], config: SwitcherConfig) -> [SwitcherItem] {
        items.filter { item in
            switch item {
            case .window(let win):
                if !config.includeOtherDesktops && win.isOnOtherDesktop { return false }
                if !config.includeMinimized && win.isMinimized { return false }
                if !config.includeHidden && win.isHidden { return false }
                return true
            case .windowlessApp(let app):
                if !config.includeWindowlessApps { return false }
                if !config.includeHidden && app.isHidden { return false }
                return true
            }
        }
    }
}

/// Suppresses pointer hover selection until the cursor genuinely moves beyond `threshold` points
/// from the anchor recorded when the HUD opens or when keyboard navigation steps.
public struct HoverDeadzoneGate: Equatable, Sendable {
    public let threshold: CGFloat
    public private(set) var anchor: CGPoint?
    public private(set) var isHoverEnabled: Bool

    public init(threshold: CGFloat = 6.0) {
        self.threshold = max(0, threshold)
        self.anchor = nil
        self.isHoverEnabled = false
    }

    public mutating func suppressUntilMove(from pointerLocation: CGPoint) {
        anchor = pointerLocation
        isHoverEnabled = false
    }

    @discardableResult
    public mutating func evaluate(pointerLocation: CGPoint) -> Bool {
        if isHoverEnabled {
            return true
        }
        guard let anchor else {
            self.anchor = pointerLocation
            return false
        }
        let distance = hypot(pointerLocation.x - anchor.x, pointerLocation.y - anchor.y)
        if distance > threshold {
            isHoverEnabled = true
            return true
        }
        return false
    }
}

/// Per-window throttle for opportunistic focus-time thumbnail pre-warming.
public struct ThumbnailWarmThrottler: Sendable {
    public let minInterval: TimeInterval
    private var lastWarmedAt: [UInt32: TimeInterval] = [:]

    public init(minInterval: TimeInterval = 0.8) {
        self.minInterval = max(0, minInterval)
    }

    public mutating func shouldWarm(windowID: UInt32, now: TimeInterval) -> Bool {
        if let last = lastWarmedAt[windowID], (now - last) + 1e-9 < minInterval {
            return false
        }
        if lastWarmedAt.count > 128 {
            lastWarmedAt = lastWarmedAt.filter { (now - $0.value) < max(minInterval * 10, 30) }
        }
        lastWarmedAt[windowID] = now
        return true
    }
}

/// Normalized presentation text, badge state, and VoiceOver description for a Switcher card.
public struct SwitcherCardPresentation: Equatable, Sendable {
    public let primaryTitle: String
    public let secondaryTitle: String
    public let isSecondaryMuted: Bool
    public let badgeText: String?
    public let accessibilityLabel: String

    public init(item: SwitcherItem) {
        let trimmedApp = item.appName.trimmingCharacters(in: .whitespacesAndNewlines)
        let primary = trimmedApp.isEmpty ? "App" : trimmedApp
        self.primaryTitle = primary

        switch item {
        case .window(let win):
            let trimmedTitle = win.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedTitle.isEmpty {
                self.secondaryTitle = "Untitled"
                self.isSecondaryMuted = true
            } else if trimmedTitle.caseInsensitiveCompare(primary) == .orderedSame {
                self.secondaryTitle = "Main window"
                self.isSecondaryMuted = true
            } else {
                self.secondaryTitle = trimmedTitle
                self.isSecondaryMuted = false
            }

            if win.isMinimized {
                self.badgeText = "Minimized"
            } else if win.isOnOtherDesktop {
                self.badgeText = win.spaceIndex.map { "Desktop \($0)" } ?? "Other Desktop"
            } else if win.isHidden {
                self.badgeText = "Hidden"
            } else {
                self.badgeText = nil
            }

        case .windowlessApp(let app):
            self.secondaryTitle = "No open windows"
            self.isSecondaryMuted = true
            self.badgeText = app.isHidden ? "Hidden" : nil
        }

        var parts = [primary, self.secondaryTitle]
        if let badge = self.badgeText {
            parts.append(badge)
        }
        self.accessibilityLabel = parts.joined(separator: ", ")
    }

    /// Spoken VoiceOver announcement including 1-based position when multiple cards are present.
    public func announcement(index: Int, total: Int) -> String {
        guard total > 1, index >= 0, index < total else {
            return accessibilityLabel
        }
        return "\(accessibilityLabel), \(index + 1) of \(total)"
    }
}

public struct SwitcherFooterShortcut: Identifiable, Equatable, Sendable {
    public let id: String
    public let key: String
    public let spokenKey: String
    public let label: String
    public let isEnabled: Bool

    public var accessibilityLabel: String {
        isEnabled ? "\(spokenKey), \(label)" : "\(spokenKey), \(label), unavailable"
    }

    public init(id: String, key: String, spokenKey: String? = nil, label: String, isEnabled: Bool) {
        self.id = id
        self.key = key
        self.spokenKey = spokenKey ?? key
        self.label = label
        self.isEnabled = isEnabled
    }
}

public enum SwitcherFooterHints {
    public static func hints(
        for selectedItem: SwitcherItem?,
        layout: KeyboardLayoutSnapshot? = nil
    ) -> [SwitcherFooterShortcut] {
        shortcuts(for: selectedItem, layout: layout)
    }

    public static func shortcuts(
        for selectedItem: SwitcherItem?,
        layout: KeyboardLayoutSnapshot? = nil
    ) -> [SwitcherFooterShortcut] {
        let isWindow: Bool
        let isMinimizedWindow: Bool
        if case .window(let win) = selectedItem {
            isWindow = true
            isMinimizedWindow = win.isMinimized
        } else {
            isWindow = false
            isMinimizedWindow = false
        }
        let hasSelection = selectedItem != nil
        let resolvedLayout = layout ?? KeyboardLayoutResolver.shared.currentSnapshot

        let closeKey = KeyShortcut.displaySymbol(forKeyCode: 13, layout: resolvedLayout)
        let quitKey = KeyShortcut.displaySymbol(forKeyCode: 12, layout: resolvedLayout)
        let hideKey = KeyShortcut.displaySymbol(forKeyCode: 4, layout: resolvedLayout)
        let minimizeKey = KeyShortcut.displaySymbol(forKeyCode: 46, layout: resolvedLayout)

        return [
            SwitcherFooterShortcut(id: "switch", key: "⇥", spokenKey: "Tab", label: "Switch", isEnabled: true),
            SwitcherFooterShortcut(id: "close", key: closeKey, spokenKey: closeKey, label: "Close", isEnabled: isWindow),
            SwitcherFooterShortcut(id: "quit", key: quitKey, spokenKey: quitKey, label: "Quit", isEnabled: hasSelection),
            SwitcherFooterShortcut(id: "hide", key: hideKey, spokenKey: hideKey, label: "Hide", isEnabled: hasSelection),
            SwitcherFooterShortcut(
                id: "minimize",
                key: minimizeKey,
                spokenKey: minimizeKey,
                label: isMinimizedWindow ? "Restore" : "Minimize",
                isEnabled: isWindow
            ),
            SwitcherFooterShortcut(id: "cancel", key: "⎋", spokenKey: "Escape", label: "Cancel", isEnabled: true)
        ]
    }
}

/// Shared layout geometry for `SwitcherHUDView`, `SwitcherHUDPanel`, and grid arrow navigation.
/// Enforces concentric corner radii (`cardCornerRadius == previewCornerRadius + cardPadding`)
/// and prevents wide grids from overflowing horizontally on compact displays.
public struct SwitcherHUDLayoutMetrics: Equatable, Sendable {
    public static let hudPadding: CGFloat = 16
    /// Concentric HUD shell radius (`cardCornerRadius + cardPadding == 20pt`).
    public static let hudCornerRadius: CGFloat = cardCornerRadius + cardPadding
    public static let gridSpacing: CGFloat = 14
    public static let gridInset: CGFloat = 4
    public static let cardPadding: CGFloat = 6
    /// Concentric card radius (`previewCornerRadius + cardPadding == 14pt`).
    public static let cardCornerRadius: CGFloat = previewCornerRadius + cardPadding
    public static let previewCornerRadius: CGFloat = 8
    public static let thumbnailCornerRadius: CGFloat = 5
    public static let cardFooterSpacing: CGFloat = 8
    public static let cardFooterHeight: CGFloat = 32
    public static let minFooterWidth: CGFloat = 288

    public let cardWidth: CGFloat
    public let previewWidth: CGFloat
    public let previewHeight: CGFloat
    public let cardHeight: CGFloat
    public let columnCount: Int
    public let rowCount: Int
    public let gridWidth: CGFloat
    public let footerWidth: CGFloat
    public let estimatedGridHeight: CGFloat
    public let maxScrollHeight: CGFloat
    public let scrollHeight: CGFloat
    public let hasVerticalOverflow: Bool

    public init(
        itemCount: Int,
        configuredThumbnailWidth: Int,
        configuredMaxColumns: Int,
        maxPanelWidth: CGFloat,
        maxPanelHeight: CGFloat,
        showScreenRecordingWarning: Bool = false
    ) {
        let clampedCardWidth = CGFloat(max(180, min(360, configuredThumbnailWidth)))
        self.cardWidth = clampedCardWidth
        self.previewWidth = clampedCardWidth - Self.cardPadding * 2
        self.previewHeight = round(self.previewWidth * 0.625)
        self.cardHeight = self.previewHeight + Self.cardFooterSpacing + Self.cardFooterHeight + Self.cardPadding * 2

        let usableGridWidth = max(clampedCardWidth, maxPanelWidth - (Self.hudPadding + Self.gridInset) * 2)
        let maxFittingColumns = max(1, Int(floor((usableGridWidth + Self.gridSpacing) / (clampedCardWidth + Self.gridSpacing))))
        let requestedColumns = max(1, configuredMaxColumns)
        let effectiveItemCount = max(1, itemCount)
        let cols = max(1, min(requestedColumns, maxFittingColumns, effectiveItemCount))
        self.columnCount = cols

        let rows = max(1, Int(ceil(Double(effectiveItemCount) / Double(cols))))
        self.rowCount = rows

        let computedGridWidth = CGFloat(cols) * clampedCardWidth
            + CGFloat(max(0, cols - 1)) * Self.gridSpacing
            + Self.gridInset * 2
        self.gridWidth = computedGridWidth
        self.footerWidth = max(computedGridWidth, Self.minFooterWidth)

        let computedGridHeight = CGFloat(rows) * self.cardHeight
            + CGFloat(max(0, rows - 1)) * Self.gridSpacing
            + Self.gridInset * 2
        self.estimatedGridHeight = computedGridHeight

        let footerAllowance: CGFloat = showScreenRecordingWarning ? 148 : 96
        let computedMaxScroll = min(560, max(self.cardHeight + Self.gridInset * 2, maxPanelHeight - footerAllowance))
        self.maxScrollHeight = computedMaxScroll
        self.hasVerticalOverflow = computedGridHeight > computedMaxScroll
        self.scrollHeight = min(computedGridHeight, computedMaxScroll)
    }
}
