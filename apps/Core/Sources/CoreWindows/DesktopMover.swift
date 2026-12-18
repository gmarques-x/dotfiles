import AppKit
import ApplicationServices
import CoreConfig
import CoreEventEngine
import CoreGraphics
import Foundation
import os

private let desktopMoverLogger = Logger(subsystem: "com.dotfiles.core", category: "CoreWindows")

public final class DesktopMover: @unchecked Sendable {
    private struct SendableAXElement: @unchecked Sendable {
        let value: AXUIElement
    }

    private static let axMessagingTimeout: Float = 0.15
    private static let axHitTestTimeout: Float = 0.08

    private let queue = DispatchQueue(label: "com.dotfiles.core.desktopmover", qos: .userInteractive)

    public init() {}

    public static let draggableTitlebarRoles: Set<String> = [
        "AXWindow",
        "AXToolbar",
        "AXGroup",
        "AXStaticText"
    ]

    public static let interactiveTitlebarRoles: Set<String> = [
        "AXRadioButton",
        "AXButton",
        "AXTabGroup",
        "AXTextField",
        "AXSearchField",
        "AXMenuButton",
        "AXPopUpButton",
        "AXCheckBox",
        "AXComboBox",
        "AXLink"
    ]

    public static func isDraggableTitlebarHit(role: String?, parentRole: String?) -> Bool {
        guard let role, draggableTitlebarRoles.contains(role) else {
            return false
        }
        if let parentRole, interactiveTitlebarRoles.contains(parentRole) {
            return false
        }
        return true
    }

    public static func selectTitlebarGrabPoint(
        frame: CGRect,
        zoomButtonFrame: CGRect?,
        hitTest: (CGPoint) -> (role: String?, parentRole: String?)
    ) -> CGPoint? {
        guard frame.width >= 160, frame.height >= 60 else { return nil }

        let validZoomButton: CGRect?
        if let btn = zoomButtonFrame,
           btn.width > 0,
           btn.height > 0,
           btn.minY >= frame.minY - 2,
           btn.maxY <= frame.minY + 60 {
            validZoomButton = btn
        } else {
            validZoomButton = nil
        }

        let titlebarY: CGFloat
        let rawMinSafeX: CGFloat
        if let btn = validZoomButton {
            titlebarY = min(max(btn.midY, frame.minY + 8), frame.minY + 44)
            rawMinSafeX = max(frame.minX + 16, btn.maxX + 12)
        } else {
            titlebarY = frame.minY + 14
            rawMinSafeX = frame.minX + 96
        }

        let maxSafeX = frame.maxX - 16
        let minSafeX = min(rawMinSafeX, max(frame.minX + 16, maxSafeX - 8))

        func clampedX(_ x: CGFloat) -> CGFloat {
            min(max(x, minSafeX), maxSafeX)
        }

        let primaryXs: [CGFloat] = [
            clampedX(minSafeX + 4),
            clampedX(frame.maxX - 90),
            clampedX(frame.maxX - 48),
            clampedX(frame.minX + frame.width * 0.72),
            clampedX(frame.minX + frame.width * 0.28),
            clampedX(frame.midX),
            clampedX(frame.maxX - 24)
        ]

        let topRimY = frame.minY + 5
        var candidates: [CGPoint] = []
        candidates.reserveCapacity(10)

        func appendUnique(_ point: CGPoint) {
            guard !candidates.contains(where: { abs($0.x - point.x) < 4 && abs($0.y - point.y) < 3 }) else {
                return
            }
            candidates.append(point)
        }

        for x in primaryXs {
            appendUnique(CGPoint(x: x, y: titlebarY))
        }
        appendUnique(CGPoint(x: clampedX(frame.maxX - 90), y: topRimY))
        appendUnique(CGPoint(x: clampedX(frame.maxX - 48), y: topRimY))
        appendUnique(CGPoint(x: clampedX(frame.midX), y: topRimY))

        for point in candidates {
            let hit = hitTest(point)
            if isDraggableTitlebarHit(role: hit.role, parentRole: hit.parentRole) {
                return point
            }
        }

        // Safe margin fallback when AX hit testing cannot identify a specific titlebar element
        let fallbackX = clampedX(frame.maxX - 48)
        return CGPoint(x: fallbackX, y: titlebarY)
    }

    public static func safeTitlebarGrabPoint(
        for window: AXUIElement,
        frame: CGRect,
        appElement: AXUIElement
    ) -> CGPoint? {
        var pid: pid_t = 0
        if AXUIElementGetPid(appElement, &pid) == .success,
           pid == ProcessInfo.processInfo.processIdentifier {
            return nil
        }
        AXUIElementSetMessagingTimeout(window, axMessagingTimeout)
        AXUIElementSetMessagingTimeout(appElement, axHitTestTimeout)
        let zoomFrame = resolveTitlebarTrafficLightAnchor(for: window)
        return selectTitlebarGrabPoint(frame: frame, zoomButtonFrame: zoomFrame) { point in
            var hitRef: AXUIElement?
            guard AXUIElementCopyElementAtPosition(appElement, Float(point.x), Float(point.y), &hitRef) == .success,
                  let hit = hitRef else {
                return (nil, nil)
            }
            AXUIElementSetMessagingTimeout(hit, axHitTestTimeout)
            let role = readAXStringAttribute(kAXRoleAttribute as CFString, from: hit)
            var parentRole: String?
            var parentRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(hit, kAXParentAttribute as CFString, &parentRef) == .success,
               let rawParent = parentRef,
               CFGetTypeID(rawParent) == AXUIElementGetTypeID() {
                let parent = rawParent as! AXUIElement
                AXUIElementSetMessagingTimeout(parent, axHitTestTimeout)
                parentRole = readAXStringAttribute(kAXRoleAttribute as CFString, from: parent)
            }
            return (role, parentRole)
        }
    }

    /// Computes a safe Quartz titlebar grab point for one of Core's own `NSWindow`s on the main thread
    /// without invoking Accessibility APIs on `ownPID`.
    @MainActor
    public static func ownWindowTitlebarGrabPoint(
        for window: NSWindow,
        primaryScreenHeight: CGFloat
    ) -> CGPoint? {
        guard window.styleMask.contains(.titled) else { return nil }
        let frame = WindowGeometry.appKitToQuartz(rect: window.frame, primaryScreenHeight: primaryScreenHeight)
        guard frame.width >= 160, frame.height >= 60 else { return nil }

        var zoomQuartz: CGRect?
        if let zoomBtn = window.standardWindowButton(.zoomButton) {
            let rectInWindow = zoomBtn.convert(zoomBtn.bounds, to: nil)
            let rectOnScreen = window.convertToScreen(rectInWindow)
            let q = WindowGeometry.appKitToQuartz(rect: rectOnScreen, primaryScreenHeight: primaryScreenHeight)
            if q.width > 0, q.height > 0, q.minY >= frame.minY - 2, q.maxY <= frame.minY + 60 {
                zoomQuartz = q
            }
        }

        let titlebarY: CGFloat
        let minSafeX: CGFloat
        if let btn = zoomQuartz {
            titlebarY = min(max(btn.midY, frame.minY + 8), frame.minY + 44)
            // Keep clear of traffic lights and any NavigationSplitView sidebar toggle button beside them
            minSafeX = max(frame.minX + 16, btn.maxX + 48)
        } else {
            titlebarY = frame.minY + 14
            minSafeX = frame.minX + 120
        }
        let maxSafeX = frame.maxX - 24
        let clampedMinX = min(minSafeX, max(frame.minX + 16, maxSafeX - 8))
        let grabX = min(max(frame.maxX - 80, clampedMinX), maxSafeX)
        return CGPoint(x: grabX, y: titlebarY)
    }

    public func moveWindow(
        atGrabPoint grabPoint: CGPoint,
        action: WindowAction,
        onStatusMessage: (@Sendable (String) -> Void)?
    ) {
        guard let symbolicID = SymbolicHotkeysReader.symbolicID(for: action) else { return }
        queue.async {
            let hotkeys = SymbolicHotkeysReader.readSystemHotkeys()
            guard let hotkey = hotkeys[symbolicID], hotkey.enabled else {
                desktopMoverLogger.warning("Desktop move blocked: Mission Control symbolic hotkey \(symbolicID, privacy: .public) is disabled")
                onStatusMessage?(
                    "Enable “\(SymbolicHotkeysReader.displayName(for: symbolicID))” in System Settings → Keyboard → Keyboard Shortcuts → Mission Control."
                )
                return
            }
            Self.performSyntheticSpaceMove(grabPoint: grabPoint, hotkey: hotkey)
        }
    }

    public func moveWindow(
        window: AXUIElement,
        appElement: AXUIElement,
        frame: CGRect,
        action: WindowAction,
        onStatusMessage: (@Sendable (String) -> Void)?
    ) {
        guard let symbolicID = SymbolicHotkeysReader.symbolicID(for: action) else { return }
        var pid: pid_t = 0
        if AXUIElementGetPid(appElement, &pid) == .success,
           pid == ProcessInfo.processInfo.processIdentifier {
            return
        }
        let windowBox = SendableAXElement(value: window)
        let appBox = SendableAXElement(value: appElement)

        queue.async {
            let hotkeys = SymbolicHotkeysReader.readSystemHotkeys()
            guard let hotkey = hotkeys[symbolicID], hotkey.enabled else {
                desktopMoverLogger.warning("Desktop move blocked: Mission Control symbolic hotkey \(symbolicID, privacy: .public) is disabled")
                onStatusMessage?(
                    "Enable “\(SymbolicHotkeysReader.displayName(for: symbolicID))” in System Settings → Keyboard → Keyboard Shortcuts → Mission Control."
                )
                return
            }

            guard let grabPoint = Self.safeTitlebarGrabPoint(
                for: windowBox.value,
                frame: frame,
                appElement: appBox.value
            ) else {
                desktopMoverLogger.debug("Desktop move aborted: could not resolve titlebar grab point")
                return
            }

            Self.performSyntheticSpaceMove(grabPoint: grabPoint, hotkey: hotkey)
        }
    }

    private static func performSyntheticSpaceMove(grabPoint: CGPoint, hotkey: MissionControlHotkey) {
        let savedCursor = CGEvent(source: nil)?.location
        // Use .privateState so physical modifier keys held during the shortcut never bleed into the synthetic titlebar click
        let source = CGEventSource(stateID: .privateState)

        func tag(_ event: CGEvent?) -> CGEvent? {
            event?.setIntegerValueField(.eventSourceUserData, value: CoreEventConstants.syntheticUserData)
            return event
        }

        let mouseDown = tag(CGEvent(
            mouseEventSource: source,
            mouseType: .leftMouseDown,
            mouseCursorPosition: grabPoint,
            mouseButton: .left
        ))
        mouseDown?.flags = []
        mouseDown?.post(tap: .cghidEventTap)

        defer {
            let mouseUp = tag(CGEvent(
                mouseEventSource: source,
                mouseType: .leftMouseUp,
                mouseCursorPosition: grabPoint,
                mouseButton: .left
            ))
            mouseUp?.flags = []
            mouseUp?.post(tap: .cghidEventTap)
            if let savedCursor {
                CGWarpMouseCursorPosition(savedCursor)
            }
        }

        Thread.sleep(forTimeInterval: 0.045)

        Self.postSyntheticHotkey(hotkey, source: source)

        Thread.sleep(forTimeInterval: 0.14)
    }

    private static func postSyntheticHotkey(
        _ hotkey: MissionControlHotkey,
        source: CGEventSource? = CGEventSource(stateID: .privateState)
    ) {
        var flags = hotkey.modifiers.cgEventFlags
        if hotkey.hasFunctionKey {
            flags.insert(.maskSecondaryFn)
        }

        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: hotkey.keyCode, keyDown: true)
        keyDown?.setIntegerValueField(.eventSourceUserData, value: CoreEventConstants.syntheticUserData)
        keyDown?.flags = flags

        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: hotkey.keyCode, keyDown: false)
        keyUp?.setIntegerValueField(.eventSourceUserData, value: CoreEventConstants.syntheticUserData)
        keyUp?.flags = flags

        keyDown?.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.015)
        keyUp?.post(tap: .cghidEventTap)
    }

    private static func resolveTitlebarTrafficLightAnchor(for window: AXUIElement) -> CGRect? {
        if let zoom = readSubElementFrame(attribute: kAXZoomButtonAttribute as CFString, from: window) {
            return zoom
        }
        if let fullScreen = readSubElementFrame(attribute: kAXFullScreenButtonAttribute as CFString, from: window) {
            return fullScreen
        }
        if let close = readSubElementFrame(attribute: kAXCloseButtonAttribute as CFString, from: window) {
            // Expand past minimize + zoom traffic lights (~44pt to the right of close)
            return CGRect(x: close.minX, y: close.minY, width: close.width + 44, height: close.height)
        }
        return nil
    }

    private static func readSubElementFrame(attribute: CFString, from window: AXUIElement) -> CGRect? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, attribute, &ref) == .success,
              let raw = ref,
              CFGetTypeID(raw) == AXUIElementGetTypeID() else {
            return nil
        }
        let button = raw as! AXUIElement
        AXUIElementSetMessagingTimeout(button, axHitTestTimeout)
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(button, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(button, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRaw = posRef, CFGetTypeID(posRaw) == AXValueGetTypeID(),
              let sizeRaw = sizeRef, CFGetTypeID(sizeRaw) == AXValueGetTypeID() else {
            return nil
        }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posRaw as! AXValue, .cgPoint, &origin),
              AXValueGetValue(sizeRaw as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else {
            return nil
        }
        return CGRect(origin: origin, size: size)
    }

    private static func readAXStringAttribute(_ attribute: CFString, from element: AXUIElement) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &ref) == .success,
              let str = ref as? String else {
            return nil
        }
        return str
    }
}
