import ApplicationServices
import CoreFoundation
import Darwin
import Foundation
import os

internal final class RemoteTokenProbeCache: @unchecked Sendable {
    private struct Key: Hashable {
        let pid: pid_t
        let windowID: CGWindowID
    }

    private let lock = NSLock()
    private let maxEntries: Int
    private var storage: [Key: UInt64] = [:]
    private var insertionOrder: [Key] = []

    init(maxEntries: Int = 256) {
        self.maxEntries = max(1, maxEntries)
    }

    var count: Int {
        lock.withLock { storage.count }
    }

    func elementID(for pid: pid_t, windowID: CGWindowID) -> UInt64? {
        lock.withLock { storage[Key(pid: pid, windowID: windowID)] }
    }

    func setElementID(_ elementID: UInt64, for pid: pid_t, windowID: CGWindowID) {
        lock.withLock {
            let key = Key(pid: pid, windowID: windowID)
            if storage[key] == nil {
                insertionOrder.append(key)
            }
            storage[key] = elementID
            while storage.count > maxEntries, !insertionOrder.isEmpty {
                let oldest = insertionOrder.removeFirst()
                storage.removeValue(forKey: oldest)
            }
        }
    }

    func remove(pid: pid_t, windowID: CGWindowID) {
        lock.withLock {
            let key = Key(pid: pid, windowID: windowID)
            storage.removeValue(forKey: key)
            insertionOrder.removeAll { $0 == key }
        }
    }
}

public enum PrivateWindowSPI {
    private static let logger = Logger(subsystem: "com.dotfiles.core", category: "CoreSwitcher")
    private static let tokenCache = RemoteTokenProbeCache(maxEntries: 256)
    internal static let defaultMaxRemoteTokenProbes: UInt64 = 256
    internal static let defaultRemoteTokenTimeBudget: TimeInterval = 0.12

    private typealias AXUIElementGetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private typealias AXUIElementCreateWithRemoteTokenFn = @convention(c) (CFData) -> Unmanaged<AXUIElement>?
    private typealias CGSMainConnectionIDFn = @convention(c) () -> UInt32
    private typealias CGSGetActiveSpaceFn = @convention(c) (UInt32) -> UInt64
    private typealias CGSCopySpacesForWindowsFn = @convention(c) (UInt32, Int32, CFArray) -> Unmanaged<CFArray>?
    private typealias CGSCopyManagedDisplaySpacesFn = @convention(c) (UInt32) -> Unmanaged<CFArray>?

    nonisolated(unsafe) private static let axHandle = dlopen(
        "/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices",
        RTLD_LAZY
    )
    nonisolated(unsafe) private static let skyLightHandle = dlopen(
        "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
        RTLD_LAZY
    )

    private static func load<T>(_ handle: UnsafeMutableRawPointer?, _ symbol: String, as type: T.Type) -> T? {
        guard let handle, let sym = dlsym(handle, symbol) else { return nil }
        return unsafeBitCast(sym, to: type)
    }

    private static let axGetWindowFn: AXUIElementGetWindowFn? = load(axHandle, "_AXUIElementGetWindow", as: AXUIElementGetWindowFn.self)
    private static let axCreateWithTokenFn: AXUIElementCreateWithRemoteTokenFn? = load(axHandle, "_AXUIElementCreateWithRemoteToken", as: AXUIElementCreateWithRemoteTokenFn.self)
    private static let cgsMainConnectionIDFn: CGSMainConnectionIDFn? = load(skyLightHandle, "CGSMainConnectionID", as: CGSMainConnectionIDFn.self)
    private static let cgsGetActiveSpaceFn: CGSGetActiveSpaceFn? = load(skyLightHandle, "CGSGetActiveSpace", as: CGSGetActiveSpaceFn.self)
    private static let cgsCopySpacesForWindowsFn: CGSCopySpacesForWindowsFn? = load(skyLightHandle, "CGSCopySpacesForWindows", as: CGSCopySpacesForWindowsFn.self)
    private static let cgsCopyManagedDisplaySpacesFn: CGSCopyManagedDisplaySpacesFn? = load(skyLightHandle, "CGSCopyManagedDisplaySpaces", as: CGSCopyManagedDisplaySpacesFn.self)

    public static func windowID(for element: AXUIElement) -> CGWindowID? {
        guard let fn = axGetWindowFn else { return nil }
        var wid: CGWindowID = 0
        guard fn(element, &wid) == .success, wid != 0 else { return nil }
        return wid
    }

    /// Returns the set of currently active Space IDs across ALL connected displays (handling "Displays have separate Spaces").
    public static func activeSpaceIDs() -> Set<UInt64> {
        var active = Set<UInt64>()
        if let connFn = cgsMainConnectionIDFn,
           let copyFn = cgsCopyManagedDisplaySpacesFn,
           let displays = copyFn(connFn())?.takeRetainedValue() as? [[String: Any]] {
            for display in displays {
                if let current = display["Current Space"] as? [String: Any],
                   let idNum = current["id64"] as? NSNumber ?? current["ManagedSpaceID"] as? NSNumber {
                    let sid = idNum.uint64Value
                    if sid != 0 {
                        active.insert(sid)
                    }
                }
            }
        }
        if active.isEmpty,
           let connFn = cgsMainConnectionIDFn,
           let activeFn = cgsGetActiveSpaceFn {
            let sid = activeFn(connFn())
            if sid != 0 {
                active.insert(sid)
            }
        }
        return active
    }

    /// Returns mapping from CGS Space ID to 1-based user Desktop index.
    public static func userSpaceIndexMap() -> [UInt64: Int] {
        guard let connFn = cgsMainConnectionIDFn,
              let copyFn = cgsCopyManagedDisplaySpacesFn else {
            return [:]
        }
        let cid = connFn()
        guard let displays = copyFn(cid)?.takeRetainedValue() as? [[String: Any]] else {
            return [:]
        }

        var map: [UInt64: Int] = [:]
        var nextIndex = 1
        for display in displays {
            guard let spaces = display["Spaces"] as? [[String: Any]] else { continue }
            for space in spaces {
                let spaceType = (space["type"] as? NSNumber)?.intValue ?? 0
                if spaceType == 0, let idNum = space["id64"] as? NSNumber ?? space["ManagedSpaceID"] as? NSNumber {
                    map[idNum.uint64Value] = nextIndex
                    nextIndex += 1
                }
            }
        }
        return map
    }

    public static func spaceIDs(for windowID: CGWindowID) -> [UInt64]? {
        guard let connFn = cgsMainConnectionIDFn,
              let copyFn = cgsCopySpacesForWindowsFn else {
            return nil
        }
        let cid = connFn()
        let arr = [NSNumber(value: windowID)] as CFArray
        // mask 0x7 = all spaces (current + other + fullscreen)
        guard let spaces = copyFn(cid, 0x7, arr)?.takeRetainedValue() as? [NSNumber] else {
            return nil
        }
        return spaces.map(\.uint64Value)
    }

    /// Bounded, cached remote-token lookup so off-Space AX resolution never stalls the switcher action queue.
    internal static func probeRemoteToken<Element>(
        pid: pid_t,
        windowID: CGWindowID,
        cache: RemoteTokenProbeCache,
        maxProbeCount: UInt64 = defaultMaxRemoteTokenProbes,
        timeBudgetSeconds: TimeInterval = defaultRemoteTokenTimeBudget,
        now: () -> TimeInterval = { CFAbsoluteTimeGetCurrent() },
        probe: (UInt64) -> (element: Element?, error: AXError, matchedWindowID: CGWindowID)
    ) -> Element? {
        let cachedID = cache.elementID(for: pid, windowID: windowID)
        if let cachedID {
            let result = probe(cachedID)
            if result.error == .success, result.matchedWindowID == windowID, let element = result.element {
                return element
            }
            if result.error == .cannotComplete || result.error == .apiDisabled {
                return nil
            }
            cache.remove(pid: pid, windowID: windowID)
        }

        let deadline = now() + max(0, timeBudgetSeconds)
        for elementID: UInt64 in 0..<maxProbeCount {
            if elementID == cachedID { continue }
            if now() >= deadline {
                logger.debug("Remote AX token probe hit time budget (\(timeBudgetSeconds, format: .fixed(precision: 3))s) for pid=\(pid) wid=\(windowID) at elementID=\(elementID)")
                break
            }
            let result = probe(elementID)
            if result.error == .success, result.matchedWindowID == windowID, let element = result.element {
                cache.setElementID(elementID, for: pid, windowID: windowID)
                return element
            }
            if result.error == .cannotComplete || result.error == .apiDisabled {
                break
            }
        }
        return nil
    }

    /// Best-effort lookup of an AXUIElement for a window, including windows on other Spaces via `_AXUIElementCreateWithRemoteToken`.
    /// Sets a tight AX messaging timeout and bounded cached remote-token probe so an unresponsive app never stalls.
    public static func findAXWindow(windowID: CGWindowID, pid: pid_t, expectedTitle: String? = nil) -> AXUIElement? {
        guard pid > 0, pid != ProcessInfo.processInfo.processIdentifier else {
            return nil
        }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.15)

        var windowsRef: CFTypeRef?
        let copyResult = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef)
        if copyResult == .cannotComplete {
            return nil
        }
        if copyResult == .success, let windows = windowsRef as? [AXUIElement] {
            for win in windows {
                AXUIElementSetMessagingTimeout(win, 0.15)
                if Self.windowID(for: win) == windowID {
                    return win
                }
            }
            if let expectedTitle, !expectedTitle.isEmpty {
                for win in windows {
                    var titleRef: CFTypeRef?
                    if AXUIElementCopyAttributeValue(win, kAXTitleAttribute as CFString, &titleRef) == .success,
                       (titleRef as? String) == expectedTitle {
                        return win
                    }
                }
            }
        }

        // Off-Space windows often appear on kAXFocusedWindowAttribute / kAXMainWindowAttribute even
        // when kAXWindowsAttribute only returns current-Space windows; check these before probing remote tokens.
        for attr in [kAXFocusedWindowAttribute as CFString, kAXMainWindowAttribute as CFString] {
            var winRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(appElement, attr, &winRef) == .success,
               let rawWin = winRef,
               CFGetTypeID(rawWin) == AXUIElementGetTypeID() {
                let candidate = rawWin as! AXUIElement
                AXUIElementSetMessagingTimeout(candidate, 0.15)
                if Self.windowID(for: candidate) == windowID {
                    return candidate
                }
            }
        }

        // Bounded, cached remote-token probe (SIP-safe technique) for off-Space windows.
        guard let createFn = axCreateWithTokenFn, let getWindowFn = axGetWindowFn else {
            return nil
        }
        var tokenData = Data(count: 20)
        tokenData.replaceSubrange(0..<4, with: withUnsafeBytes(of: pid) { Data($0) })
        tokenData.replaceSubrange(4..<8, with: withUnsafeBytes(of: Int32(0)) { Data($0) })
        tokenData.replaceSubrange(8..<12, with: withUnsafeBytes(of: Int32(0x636F636F)) { Data($0) })

        return probeRemoteToken(
            pid: pid,
            windowID: windowID,
            cache: tokenCache
        ) { elementID in
            tokenData.replaceSubrange(12..<20, with: withUnsafeBytes(of: elementID) { Data($0) })
            guard let element = createFn(tokenData as CFData)?.takeRetainedValue() else {
                return (nil, .failure, 0)
            }
            AXUIElementSetMessagingTimeout(element, 0.03)
            var wid: CGWindowID = 0
            let err = getWindowFn(element, &wid)
            return (element, err, wid)
        }
    }
}
