import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

public protocol SwitcherWindowDiscovering: Sendable {
    func discoverItems() -> [SwitcherItem]
    func focusedWindowID(forPID pid: Int32?) -> UInt32?
}

public final class WindowDiscoveryService: SwitcherWindowDiscovering, @unchecked Sendable {
    public init() {}

    public func discoverItems() -> [SwitcherItem] {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let runningApps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != ownPID
        }
        let appByPID: [Int32: NSRunningApplication] = Dictionary(
            uniqueKeysWithValues: runningApps.map { ($0.processIdentifier, $0) }
        )

        let activeSpaces = PrivateWindowSPI.activeSpaceIDs()
        let spaceIndexMap = PrivateWindowSPI.userSpaceIndexMap()

        // 1. Enumerate windows via CGWindowListCopyWindowInfo (covers all Spaces)
        let cgOptions: CGWindowListOption = [.excludeDesktopElements]
        let rawList = (CGWindowListCopyWindowInfo(cgOptions, kCGNullWindowID) as? [[String: Any]]) ?? []

        var seenWindowIDs = Set<UInt32>()
        var pidsWithWindows = Set<Int32>()
        var items: [SwitcherItem] = []

        // Collect AX minimized windows & titles per regular app with tight messaging timeout
        var axInfoByWindowID: [UInt32: (title: String, isMinimized: Bool)] = [:]
        for app in runningApps {
            let pid = app.processIdentifier
            let axApp = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(axApp, 0.12)
            var windowsRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsRef) == .success,
                  let axWindows = windowsRef as? [AXUIElement] else {
                continue
            }
            for win in axWindows {
                AXUIElementSetMessagingTimeout(win, 0.10)
                guard let wid = PrivateWindowSPI.windowID(for: win) else { continue }
                var titleRef: CFTypeRef?
                var minRef: CFTypeRef?
                let title = (AXUIElementCopyAttributeValue(win, kAXTitleAttribute as CFString, &titleRef) == .success)
                    ? (titleRef as? String ?? "")
                    : ""
                let isMinimized = (AXUIElementCopyAttributeValue(win, kAXMinimizedAttribute as CFString, &minRef) == .success)
                    ? ((minRef as? NSNumber)?.boolValue ?? false)
                    : false
                axInfoByWindowID[wid] = (title, isMinimized)
            }
        }

        for dict in rawList {
            guard let layer = (dict[kCGWindowLayer as String] as? NSNumber)?.intValue, layer == 0,
                  let pid = (dict[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let app = appByPID[pid],
                  let wid = (dict[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  !seenWindowIDs.contains(wid) else {
                continue
            }

            var bounds = CGRect.zero
            if let boundsDict = dict[kCGWindowBounds as String] as? NSDictionary {
                CGRectMakeWithDictionaryRepresentation(boundsDict, &bounds)
            }
            if bounds.width < 60 || bounds.height < 60 {
                continue
            }

            let cgTitle = (dict[kCGWindowName as String] as? String) ?? ""
            let axMeta = axInfoByWindowID[wid]
            let title = !cgTitle.isEmpty ? cgTitle : (axMeta?.title ?? "")
            let isMinimized = axMeta?.isMinimized ?? false
            let isOnScreen = (dict[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false

            let isOtherDesktop: Bool
            let spaceIndex: Int?
            if let spaces = PrivateWindowSPI.spaceIDs(for: wid), !spaces.isEmpty {
                if !activeSpaces.isEmpty {
                    isOtherDesktop = SpaceMembershipResolver.isOnOtherDesktop(
                        windowSpaces: spaces,
                        activeSpaces: activeSpaces,
                        isMinimized: isMinimized,
                        isHidden: app.isHidden
                    )
                } else {
                    isOtherDesktop = !isOnScreen && !isMinimized && !app.isHidden
                }
                spaceIndex = spaces.compactMap { spaceIndexMap[$0] }.first
            } else {
                isOtherDesktop = !isOnScreen && !isMinimized && !app.isHidden
                spaceIndex = nil
            }

            if title.isEmpty && !isOnScreen && !isMinimized && spaceIndex == nil {
                continue
            }

            seenWindowIDs.insert(wid)
            pidsWithWindows.insert(pid)

            let snapshot = WindowSnapshot(
                windowID: wid,
                pid: pid,
                bundleIdentifier: app.bundleIdentifier ?? "",
                appName: app.localizedName ?? "App",
                title: title,
                frame: bounds,
                isMinimized: isMinimized,
                isHidden: app.isHidden,
                isOnOtherDesktop: isOtherDesktop,
                spaceIndex: spaceIndex
            )
            items.append(.window(snapshot))
        }

        // 2. Append running regular apps with zero discovered windows
        for app in runningApps where !pidsWithWindows.contains(app.processIdentifier) {
            let snapshot = AppSnapshot(
                pid: app.processIdentifier,
                bundleIdentifier: app.bundleIdentifier ?? "",
                appName: app.localizedName ?? "App",
                isHidden: app.isHidden
            )
            items.append(.windowlessApp(snapshot))
        }

        return items
    }

    public func focusedWindowID() -> UInt32? {
        focusedWindowID(forPID: nil)
    }

    /// Resolves the focused window ID for `pid` (or the current frontmost application when `pid` is nil).
    /// Queries `AXUIElementCreateApplication(pid)` directly instead of relying solely on system-wide
    /// `kAXFocusedApplicationAttribute`, which fails (`-25204`) for Chromium/Electron apps (Chrome,
    /// VS Code) and some macOS system states.
    public func focusedWindowID(forPID pid: Int32?) -> UInt32? {
        Self.resolveFocusedWindowID(
            preferredPID: pid,
            systemFocusedWindowID: { Self.systemWideFocusedWindowID() },
            frontmostPID: { NSWorkspace.shared.frontmostApplication?.processIdentifier },
            axWindowIDForPID: { Self.axFocusedWindowID(forPID: $0) },
            cgWindowIDForPID: { Self.cgFrontmostWindowID(forPID: $0) }
        )
    }

    public static func resolveFocusedWindowID(
        preferredPID: Int32?,
        systemFocusedWindowID: () -> UInt32?,
        frontmostPID: () -> Int32?,
        axWindowIDForPID: (Int32) -> UInt32?,
        cgWindowIDForPID: (Int32) -> UInt32?
    ) -> UInt32? {
        if let targetPID = preferredPID ?? frontmostPID(), targetPID > 0 {
            if let axWID = axWindowIDForPID(targetPID) {
                return axWID
            }
            return cgWindowIDForPID(targetPID)
        }
        return systemFocusedWindowID()
    }

    private static func systemWideFocusedWindowID() -> UInt32? {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.12)
        var appRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedApplicationAttribute as CFString, &appRef) == .success,
              let appElement = appRef,
              CFGetTypeID(appElement) == AXUIElementGetTypeID() else {
            return nil
        }
        return axFocusedWindowID(forAppElement: appElement as! AXUIElement)
    }

    private static func axFocusedWindowID(forPID pid: Int32) -> UInt32? {
        guard pid > 0, pid != ProcessInfo.processInfo.processIdentifier else {
            return nil
        }
        let axApp = AXUIElementCreateApplication(pid)
        return axFocusedWindowID(forAppElement: axApp)
    }

    private static func axFocusedWindowID(forAppElement axApp: AXUIElement) -> UInt32? {
        var pid: pid_t = 0
        if AXUIElementGetPid(axApp, &pid) == .success,
           pid == ProcessInfo.processInfo.processIdentifier {
            return nil
        }
        AXUIElementSetMessagingTimeout(axApp, 0.12)

        for attr in [kAXFocusedWindowAttribute as CFString, kAXMainWindowAttribute as CFString] {
            var winRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, attr, &winRef) == .success,
               let winElement = winRef,
               CFGetTypeID(winElement) == AXUIElementGetTypeID(),
               let wid = PrivateWindowSPI.windowID(for: winElement as! AXUIElement) {
                return wid
            }
        }

        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let rawWindows = windowsRef as? [AnyObject] else {
            return nil
        }

        for rawWindow in rawWindows {
            guard CFGetTypeID(rawWindow) == AXUIElementGetTypeID() else { continue }
            let candidate = rawWindow as! AXUIElement
            AXUIElementSetMessagingTimeout(candidate, 0.08)

            var minimizedRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(candidate, kAXMinimizedAttribute as CFString, &minimizedRef) == .success,
               let num = minimizedRef as? NSNumber,
               num.boolValue {
                continue
            }

            var subroleRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(candidate, kAXSubroleAttribute as CFString, &subroleRef) == .success,
               let subrole = subroleRef as? String,
               subrole != (kAXStandardWindowSubrole as String) {
                continue
            }

            if let wid = PrivateWindowSPI.windowID(for: candidate) {
                return wid
            }
        }

        return nil
    }

    private static func cgFrontmostWindowID(forPID pid: Int32) -> UInt32? {
        let cgOptions: CGWindowListOption = [.excludeDesktopElements]
        let rawList = (CGWindowListCopyWindowInfo(cgOptions, kCGNullWindowID) as? [[String: Any]]) ?? []
        let spaceIndexMap = PrivateWindowSPI.userSpaceIndexMap()

        var fallbackOffscreenWID: UInt32?
        for dict in rawList {
            guard let layer = (dict[kCGWindowLayer as String] as? NSNumber)?.intValue, layer == 0,
                  let ownerPID = (dict[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, ownerPID == pid,
                  let wid = (dict[kCGWindowNumber as String] as? NSNumber)?.uint32Value else {
                continue
            }

            var bounds = CGRect.zero
            if let boundsDict = dict[kCGWindowBounds as String] as? NSDictionary {
                CGRectMakeWithDictionaryRepresentation(boundsDict, &bounds)
            }
            if bounds.width < 60 || bounds.height < 60 {
                continue
            }

            let isOnScreen = (dict[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false
            if isOnScreen {
                return wid
            }

            if fallbackOffscreenWID == nil {
                let title = (dict[kCGWindowName as String] as? String) ?? ""
                let spaceIndex = PrivateWindowSPI.spaceIDs(for: wid)?.compactMap { spaceIndexMap[$0] }.first
                if !title.isEmpty || spaceIndex != nil {
                    fallbackOffscreenWID = wid
                }
            }
        }
        return fallbackOffscreenWID
    }
}
