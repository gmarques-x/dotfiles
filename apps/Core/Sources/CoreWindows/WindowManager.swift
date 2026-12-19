import AppKit
import ApplicationServices
import CoreConfig
import CoreEventEngine
import DotfilesUI
import Foundation
import os

private let windowsLogger = Logger(subsystem: "com.dotfiles.core", category: "CoreWindows")

public final class WindowManager: HotkeyHandler, MouseDragObserver, @unchecked Sendable {
    private struct SendableAXElement: @unchecked Sendable {
        let value: AXUIElement
    }

    private struct DragSnapSyncState {
        var isDraggingWindow = false
        var candidateAction: WindowAction?
        var suppressedForCurrentDrag = false
    }

    private enum DragTrackMode {
        case idle
        case pendingHitTest
        case tracking(window: SendableAXElement, appElement: SendableAXElement, key: String, initialFrame: CGRect)
        case ignored
    }

    internal struct DragUpdateCoalescer: Sendable {
        private(set) var pendingLocation: CGPoint?
        private(set) var isInFlight: Bool = false

        mutating func recordWhilePending(_ location: CGPoint) {
            pendingLocation = location
        }

        mutating func beginDrainingIfPending() -> Bool {
            guard pendingLocation != nil, !isInFlight else { return false }
            isInFlight = true
            return true
        }

        mutating func enqueue(_ location: CGPoint) -> Bool {
            pendingLocation = location
            guard !isInFlight else { return false }
            isInFlight = true
            return true
        }

        mutating func takeNext() -> CGPoint? {
            guard let next = pendingLocation else {
                isInFlight = false
                return nil
            }
            pendingLocation = nil
            return next
        }

        mutating func reset() {
            pendingLocation = nil
            isInFlight = false
        }
    }

    private static let axMessagingTimeout: Float = 0.15
    private static let axMutationTimeout: Float = 0.25
    private static let axHitTestTimeout: Float = 0.08

    public static let maxTitlebarBandHeight: CGFloat = 64

    public static let nonDraggableHitRoles: Set<String> = DesktopMover.interactiveTitlebarRoles.union([
        "AXTextArea",
        "AXScrollBar",
        "AXSlider",
        "AXImage",
        "AXTable",
        "AXList",
        "AXOutline",
        "AXMenu",
        "AXMenuItem",
        "AXMenuBar",
        "AXMenuBarItem",
        "AXDockItem"
    ])

    private let lock = NSLock()
    private let axQueue = DispatchQueue(label: "com.dotfiles.core.windows.ax", qos: .userInteractive)
    private var config: WindowsConfig
    private var undoStack = WindowUndoStack()
    private let desktopMover = DesktopMover()
    private var dragSyncState = DragSnapSyncState()
    private var dragGeneration: UInt64 = 0
    private var isMouseDown = false
    private var dragTrackMode: DragTrackMode = .idle
    private var dragCoalescer = DragUpdateCoalescer()
    private var lastDisplayedAction: WindowAction?
    private var lastDisplayedRect: CGRect?
    private var cachedScreens: [ScreenFrame] = []
    private var cachedPrimaryScreenHeight: CGFloat?
    private var isOwnAppActive = false
    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?
    nonisolated(unsafe) private var appTerminateObserver: NSObjectProtocol?
    nonisolated(unsafe) private var appActiveObserver: NSObjectProtocol?
    nonisolated(unsafe) private var appResignObserver: NSObjectProtocol?

    // Preview overlay (MainActor-owned)
    @MainActor private var overlay: SnapPreviewOverlay?
    @MainActor private var currentTheme: DotfilesThemePalette = .everforestDark

    private var _onStatusMessage: (@Sendable (String) -> Void)?

    public var onStatusMessage: (@Sendable (String) -> Void)? {
        get { lock.withLock { _onStatusMessage } }
        set { lock.withLock { _onStatusMessage = newValue } }
    }

    public init(config: WindowsConfig) {
        self.config = config
        if Thread.isMainThread {
            refreshScreenFramesCacheOnMain()
            lock.withLock { isOwnAppActive = MainActor.assumeIsolated { NSApp?.isActive ?? false } }
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.refreshScreenFramesCacheOnMain()
                let active = NSApp?.isActive ?? false
                self.lock.withLock { self.isOwnAppActive = active }
            }
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshScreenFramesCacheOnMain()
        }
        appActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.lock.withLock { self?.isOwnAppActive = true }
        }
        appResignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.lock.withLock { self?.isOwnAppActive = false }
        }
        appTerminateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            guard let self,
                  let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            let pid = app.processIdentifier
            guard pid > 0 else { return }
            self.lock.withLock {
                self.undoStack.evict(pid: pid)
            }
        }
    }

    deinit {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        if let appTerminateObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appTerminateObserver)
        }
        if let appActiveObserver {
            NotificationCenter.default.removeObserver(appActiveObserver)
        }
        if let appResignObserver {
            NotificationCenter.default.removeObserver(appResignObserver)
        }
    }

    public func updateConfig(_ newConfig: WindowsConfig) {
        lock.withLock {
            config = newConfig
        }
        if !newConfig.enabled || !newConfig.dragSnapEnabled {
            resetTransientState()
        }
    }

    public func updateTheme(_ palette: DotfilesThemePalette) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.currentTheme = palette
            self.overlay?.updateTheme(palette)
        }
    }

    public func resetTransientState() {
        lock.withLock {
            dragGeneration &+= 1
            isMouseDown = false
            dragTrackMode = .idle
            dragCoalescer.reset()
            lastDisplayedAction = nil
            lastDisplayedRect = nil
            dragSyncState = DragSnapSyncState()
        }
        DispatchQueue.main.async { [weak self] in
            self?.overlay?.hide()
        }
    }

    public func handleKeyDown(_ event: KeyEvent) -> Bool {
        if event.isAutoRepeat { return false }

        let currentConfig = lock.withLock { config }
        guard currentConfig.enabled else { return false }

        // Escape (keyCode 53, no modifiers) cancels an active drag-snap candidate
        if event.keyCode == 53 && event.modifiers.isEmpty {
            let cancelled = lock.withLock { () -> Bool in
                guard dragSyncState.isDraggingWindow, dragSyncState.candidateAction != nil else {
                    return false
                }
                dragSyncState.candidateAction = nil
                dragSyncState.suppressedForCurrentDrag = true
                lastDisplayedAction = nil
                lastDisplayedRect = nil
                return true
            }
            if cancelled {
                DispatchQueue.main.async { [weak self] in
                    self?.overlay?.hide()
                }
                return true
            }
        }

        let shortcut = KeyShortcut(keyCode: event.keyCode, modifiers: event.modifiers)
        guard let matchedAction = currentConfig.shortcuts.first(where: { $0.value == shortcut })?.key else {
            return false
        }

        axQueue.async { [weak self] in
            self?.performOnAXQueue(matchedAction)
        }
        return true
    }

    public func observeMouseEvent(_ event: MouseEvent) {
        let currentConfig = lock.withLock { config }
        guard currentConfig.enabled, currentConfig.dragSnapEnabled else { return }

        switch event.kind {
        case .leftMouseDown:
            let gen: UInt64 = lock.withLock {
                dragGeneration &+= 1
                isMouseDown = true
                dragTrackMode = .pendingHitTest
                dragCoalescer.reset()
                lastDisplayedAction = nil
                lastDisplayedRect = nil
                dragSyncState = DragSnapSyncState()
                return dragGeneration
            }
            axQueue.async { [weak self] in
                self?.beginTitlebarHitTest(at: event.location, generation: gen)
            }
        case .leftMouseDragged:
            let dispatchGen: UInt64? = lock.withLock {
                guard isMouseDown, !dragSyncState.suppressedForCurrentDrag else { return nil }
                switch dragTrackMode {
                case .idle, .ignored:
                    return nil
                case .pendingHitTest:
                    dragCoalescer.recordWhilePending(event.location)
                    return nil
                case .tracking:
                    guard dragCoalescer.enqueue(event.location) else { return nil }
                    return dragGeneration
                }
            }
            if let gen = dispatchGen {
                axQueue.async { [weak self] in
                    self?.drainCoalescedDragUpdates(generation: gen)
                }
            }
        case .leftMouseUp:
            let outcome: (action: WindowAction?, wasDragging: Bool, wasSuppressed: Bool) = lock.withLock {
                let result = (
                    dragSyncState.candidateAction,
                    dragSyncState.isDraggingWindow,
                    dragSyncState.suppressedForCurrentDrag
                )
                dragGeneration &+= 1
                isMouseDown = false
                dragTrackMode = .idle
                dragCoalescer.reset()
                lastDisplayedAction = nil
                lastDisplayedRect = nil
                dragSyncState = DragSnapSyncState()
                return result
            }
            DispatchQueue.main.async { [weak self] in
                self?.overlay?.hide()
            }
            if outcome.wasDragging, !outcome.wasSuppressed, let action = outcome.action {
                axQueue.async { [weak self] in
                    self?.performOnAXQueue(action)
                }
            }
        }
    }

    public func perform(_ action: WindowAction) {
        axQueue.async { [weak self] in
            self?.performOnAXQueue(action)
        }
    }

    /// Selects an eligible own-process window for native main-thread AppKit manipulation
    /// (visible, standard titled & resizable, non-panel, non-sheet, non-fullscreen).
    @MainActor
    public static func eligibleOwnWindow(
        keyWindow: NSWindow?,
        mainWindow: NSWindow?
    ) -> NSWindow? {
        for candidate in [keyWindow, mainWindow].compactMap({ $0 }) {
            guard candidate.isVisible,
                  !(candidate is NSPanel),
                  candidate.sheetParent == nil,
                  candidate.styleMask.contains(.titled),
                  candidate.styleMask.contains(.resizable),
                  !candidate.styleMask.contains(.fullScreen) else {
                continue
            }
            return candidate
        }
        return nil
    }

    /// Applies a window-management action natively to one of Core's own `NSWindow`s on the main thread,
    /// avoiding unsafe background-queue AX calls on `ownPID`.
    @MainActor
    @discardableResult
    public func performOnOwnWindow(_ action: WindowAction, window: NSWindow) -> Bool {
        refreshScreenFramesCacheOnMain()
        let (screens, maybePrimaryHeight) = screenSnapshot()
        guard !screens.isEmpty, let primaryHeight = maybePrimaryHeight else {
            return false
        }

        if action.isDesktopAction {
            guard let grabPoint = DesktopMover.ownWindowTitlebarGrabPoint(
                for: window,
                primaryScreenHeight: primaryHeight
            ) else {
                return false
            }
            desktopMover.moveWindow(
                atGrabPoint: grabPoint,
                action: action,
                onStatusMessage: onStatusMessage
            )
            return true
        }

        let currentQuartz = WindowGeometry.appKitToQuartz(
            rect: window.frame,
            primaryScreenHeight: primaryHeight
        )
        let windowKey = "own:\(window.windowNumber)"

        if action == .restore {
            guard let prior = lock.withLock({ undoStack.pop(windowKey: windowKey) }) else {
                return false
            }
            let appKitPrior = WindowGeometry.quartzToAppKit(rect: prior, primaryScreenHeight: primaryHeight)
            window.setFrame(appKitPrior, display: true, animate: false)
            return true
        }

        let screenIdx = screenIndex(containing: currentQuartz, in: screens)
        let currentScreen = screens[screenIdx]

        if action == .nextDisplay || action == .previousDisplay {
            guard screens.count > 1 else { return false }
            let delta = action == .nextDisplay ? 1 : -1
            let nextIdx = (screenIdx + delta + screens.count) % screens.count
            let target = WindowGeometry.moveFrame(
                currentQuartz,
                from: currentScreen.visibleFrame,
                to: screens[nextIdx].visibleFrame
            )
            lock.withLock { undoStack.record(windowKey: windowKey, frame: currentQuartz) }
            let appKitTarget = WindowGeometry.quartzToAppKit(rect: target, primaryScreenHeight: primaryHeight)
            window.setFrame(appKitTarget, display: true, animate: false)
            return true
        }

        let currentConfig = lock.withLock { config }
        guard let target = WindowGeometry.targetFrame(
            for: action,
            currentFrame: currentQuartz,
            visibleFrame: currentScreen.visibleFrame,
            gap: CGFloat(currentConfig.gapPx)
        ) else {
            return false
        }

        if target != currentQuartz {
            lock.withLock { undoStack.record(windowKey: windowKey, frame: currentQuartz) }
        }
        let appKitTarget = WindowGeometry.quartzToAppKit(rect: target, primaryScreenHeight: primaryHeight)
        window.setFrame(appKitTarget, display: true, animate: false)
        return true
    }

    private func performOnAXQueue(_ action: WindowAction) {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ownActive = lock.withLock { isOwnAppActive }
        let frontIsOwn = NSWorkspace.shared.frontmostApplication?.processIdentifier == ownPID
        if ownActive || frontIsOwn {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if NSApp?.isActive == true,
                   let ownWindow = Self.eligibleOwnWindow(
                       keyWindow: NSApp?.keyWindow,
                       mainWindow: NSApp?.mainWindow
                   ) {
                    _ = self.performOnOwnWindow(action, window: ownWindow)
                    return
                }
                self.axQueue.async { [weak self] in
                    self?.performExternalOnAXQueue(action)
                }
            }
            return
        }
        performExternalOnAXQueue(action)
    }

    private func performExternalOnAXQueue(_ action: WindowAction) {
        guard AXIsProcessTrusted() else {
            windowsLogger.warning("Window action \(action.rawValue, privacy: .public) skipped: Accessibility permission not granted")
            onStatusMessage?("Grant Accessibility permission in Settings → Permissions to manage windows.")
            return
        }
        guard let info = focusedWindowInfo() else {
            windowsLogger.debug("Window action \(action.rawValue, privacy: .public) skipped: no focused window resolved")
            return
        }
        guard WindowMoveGuard.canManipulate(
            isFullScreen: info.isFullScreen,
            isPositionSettable: info.isPositionSettable
        ) else {
            return
        }

        let currentConfig = lock.withLock { config }

        if action.isDesktopAction {
            desktopMover.moveWindow(
                window: info.element,
                appElement: info.appElement,
                frame: info.frame,
                action: action,
                onStatusMessage: onStatusMessage
            )
            return
        }

        if action == .restore {
            if let prior = lock.withLock({ undoStack.pop(windowKey: info.key) }) {
                applyFrame(prior, to: info.element, appElement: info.appElement)
            }
            return
        }

        let (screens, _) = screenSnapshot()
        guard !screens.isEmpty else { return }
        let screenIdx = screenIndex(containing: info.frame, in: screens)
        let currentScreen = screens[screenIdx]

        if action == .nextDisplay || action == .previousDisplay {
            guard screens.count > 1 else { return }
            let delta = action == .nextDisplay ? 1 : -1
            let nextIdx = (screenIdx + delta + screens.count) % screens.count
            let target = WindowGeometry.moveFrame(
                info.frame,
                from: currentScreen.visibleFrame,
                to: screens[nextIdx].visibleFrame
            )
            lock.withLock { undoStack.record(windowKey: info.key, frame: info.frame) }
            applyFrame(target, to: info.element, appElement: info.appElement)
            return
        }

        guard let target = WindowGeometry.targetFrame(
            for: action,
            currentFrame: info.frame,
            visibleFrame: currentScreen.visibleFrame,
            gap: CGFloat(currentConfig.gapPx)
        ) else {
            return
        }

        if target != info.frame {
            lock.withLock { undoStack.record(windowKey: info.key, frame: info.frame) }
        }
        applyFrame(target, to: info.element, appElement: info.appElement)
    }

    // MARK: - Drag-to-edge

    public static func isTitlebarHit(
        point: CGPoint,
        windowFrame: CGRect,
        role: String?,
        subrole: String? = nil,
        parentRole: String? = nil
    ) -> Bool {
        if let role, nonDraggableHitRoles.contains(role) {
            return false
        }
        if let parentRole, DesktopMover.interactiveTitlebarRoles.contains(parentRole) {
            return false
        }
        if role == "AXTitleBar" || subrole == "AXTitleBar" {
            return true
        }
        guard windowFrame.width > 0, windowFrame.height > 0 else {
            return false
        }
        let horizontalHit = point.x >= windowFrame.minX - 2 && point.x <= windowFrame.maxX + 2
        let verticalBandMax = min(windowFrame.maxY, windowFrame.minY + maxTitlebarBandHeight)
        let verticalHit = point.y >= windowFrame.minY - 2 && point.y <= verticalBandMax
        return horizontalHit && verticalHit
    }

    internal func setDragSnapStateForTesting(
        isDraggingWindow: Bool,
        candidateAction: WindowAction?,
        suppressedForCurrentDrag: Bool = false
    ) {
        lock.withLock {
            dragSyncState.isDraggingWindow = isDraggingWindow
            dragSyncState.candidateAction = candidateAction
            dragSyncState.suppressedForCurrentDrag = suppressedForCurrentDrag
        }
    }

    internal var dragSnapStateForTesting: (isDraggingWindow: Bool, candidateAction: WindowAction?, suppressedForCurrentDrag: Bool) {
        lock.withLock {
            (dragSyncState.isDraggingWindow, dragSyncState.candidateAction, dragSyncState.suppressedForCurrentDrag)
        }
    }

    private func beginTitlebarHitTest(at point: CGPoint, generation: UInt64) {
        let stillPending = lock.withLock {
            generation == dragGeneration && isMouseDown
        }
        guard stillPending, AXIsProcessTrusted() else {
            lock.withLock {
                if generation == dragGeneration {
                    dragTrackMode = .ignored
                    dragCoalescer.reset()
                }
            }
            return
        }

        guard let info = titlebarHitWindowInfo(at: point) else {
            lock.withLock {
                if generation == dragGeneration {
                    dragTrackMode = .ignored
                    dragCoalescer.reset()
                }
            }
            return
        }

        let shouldDrain: Bool = lock.withLock {
            guard generation == dragGeneration, isMouseDown, !dragSyncState.suppressedForCurrentDrag else {
                return false
            }
            dragTrackMode = .tracking(
                window: SendableAXElement(value: info.element),
                appElement: SendableAXElement(value: info.appElement),
                key: info.key,
                initialFrame: info.frame
            )
            return dragCoalescer.beginDrainingIfPending()
        }

        if shouldDrain {
            drainCoalescedDragUpdates(generation: generation)
        }
    }

    private func drainCoalescedDragUpdates(generation: UInt64) {
        while true {
            let step: (location: CGPoint, window: SendableAXElement, initialFrame: CGRect, alreadyDragging: Bool)? = lock.withLock {
                guard generation == dragGeneration,
                      isMouseDown,
                      !dragSyncState.suppressedForCurrentDrag,
                      case .tracking(let window, _, _, let initialFrame) = dragTrackMode,
                      let location = dragCoalescer.takeNext() else {
                    if generation == dragGeneration {
                        dragCoalescer.reset()
                    }
                    return nil
                }
                return (location, window, initialFrame, dragSyncState.isDraggingWindow)
            }
            guard let step else { return }

            if !step.alreadyDragging {
                guard let currentFrame = readFrame(of: step.window.value) else {
                    continue
                }
                let movedOrigin = hypot(
                    currentFrame.minX - step.initialFrame.minX,
                    currentFrame.minY - step.initialFrame.minY
                ) > 3
                let sameSize = abs(currentFrame.width - step.initialFrame.width) < 1
                    && abs(currentFrame.height - step.initialFrame.height) < 1
                if !sameSize {
                    // Resizing from top edge rather than moving the window; stop tracking this drag.
                    lock.withLock {
                        if generation == dragGeneration {
                            dragTrackMode = .ignored
                            dragCoalescer.reset()
                        }
                    }
                    return
                }
                if movedOrigin {
                    lock.withLock {
                        if generation == dragGeneration {
                            dragSyncState.isDraggingWindow = true
                        }
                    }
                } else {
                    continue
                }
            }

            let (screens, primaryHeight) = screenSnapshot()
            guard let primaryHeight,
                  let screen = WindowGeometry.screen(containing: step.location, in: screens) else {
                clearDragCandidateAndHideOverlay(generation: generation)
                continue
            }

            if let action = DragSnapDetector.detectAction(
                at: step.location,
                in: screen.visibleFrame,
                fullFrame: screen.fullFrame
            ) {
                let gap = CGFloat(lock.withLock { config.gapPx })
                if let rect = WindowGeometry.targetFrame(
                    for: action,
                    currentFrame: step.initialFrame,
                    visibleFrame: screen.visibleFrame,
                    gap: gap
                ) {
                    let shouldShow: Bool = lock.withLock {
                        guard generation == dragGeneration,
                              isMouseDown,
                              !dragSyncState.suppressedForCurrentDrag else {
                            return false
                        }
                        dragSyncState.candidateAction = action
                        let changed = (lastDisplayedAction != action || lastDisplayedRect != rect)
                        lastDisplayedAction = action
                        lastDisplayedRect = rect
                        return changed
                    }
                    if shouldShow {
                        DispatchQueue.main.async { [weak self] in
                            self?.showOverlayIfCurrent(
                                generation: generation,
                                quartzRect: rect,
                                primaryScreenHeight: primaryHeight,
                                actionTitle: action.displayName
                            )
                        }
                    }
                    continue
                }
            }

            clearDragCandidateAndHideOverlay(generation: generation)
        }
    }

    private func clearDragCandidateAndHideOverlay(generation: UInt64) {
        let shouldHide: Bool = lock.withLock {
            guard generation == dragGeneration else { return false }
            dragSyncState.candidateAction = nil
            let hadOverlay = (lastDisplayedAction != nil || lastDisplayedRect != nil)
            lastDisplayedAction = nil
            lastDisplayedRect = nil
            return hadOverlay
        }
        if shouldHide {
            DispatchQueue.main.async { [weak self] in
                self?.overlay?.hide()
            }
        }
    }

    @MainActor
    private func showOverlayIfCurrent(
        generation: UInt64,
        quartzRect: CGRect,
        primaryScreenHeight: CGFloat,
        actionTitle: String
    ) {
        let isStillValid = lock.withLock {
            generation == dragGeneration && isMouseDown && !dragSyncState.suppressedForCurrentDrag
        }
        guard isStillValid else {
            overlay?.hide()
            return
        }
        if overlay == nil {
            overlay = SnapPreviewOverlay(theme: currentTheme)
        }
        overlay?.show(
            quartzRect: quartzRect,
            primaryScreenHeight: primaryScreenHeight,
            actionTitle: actionTitle
        )
    }

    // MARK: - Accessibility Helpers

    private static func applyAXTimeout(_ element: AXUIElement, seconds: Float = axMessagingTimeout) {
        AXUIElementSetMessagingTimeout(element, seconds)
    }

    private static func readAXStringAttribute(_ attribute: CFString, from element: AXUIElement) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &ref) == .success,
              let str = ref as? String else {
            return nil
        }
        return str
    }

    public struct HitTestWindowEntry: Sendable, Equatable {
        public let ownerPID: pid_t
        public let layer: Int
        public let alpha: Double
        public let bounds: CGRect

        public init(ownerPID: pid_t, layer: Int, alpha: Double, bounds: CGRect) {
            self.ownerPID = ownerPID
            self.layer = layer
            self.alpha = alpha
            self.bounds = bounds
        }
    }

    /// Resolves the remote application PID owning the topmost visible normal-layer window at `point`.
    /// Returns `nil` when the topmost window belongs to `ownPID` or is a non-normal layer (menus,
    /// popovers, HUD overlays, Dock, menu bar) so background `axQueue` threads never invoke
    /// `AXUIElementCopyElementAtPosition` in-process against AppKit/SwiftUI.
    public static func resolveDraggableTargetPID(
        at point: CGPoint,
        in windows: [HitTestWindowEntry],
        ownPID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) -> pid_t? {
        for window in windows {
            guard window.alpha > 0.01,
                  window.layer >= 0,
                  window.bounds.width > 0,
                  window.bounds.height > 0,
                  window.bounds.contains(point) else {
                continue
            }
            guard window.layer == 0,
                  window.ownerPID > 0,
                  window.ownerPID != ownPID else {
                return nil
            }
            return window.ownerPID
        }
        return nil
    }

    private static func onScreenHitTestWindows() -> [HitTestWindowEntry] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let rawList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        var entries: [HitTestWindowEntry] = []
        entries.reserveCapacity(rawList.count)
        for dict in rawList {
            guard let ownerPID = (dict[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let layer = (dict[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  let boundsDict = dict[kCGWindowBounds as String] as? NSDictionary else {
                continue
            }
            let alpha = (dict[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
            var bounds = CGRect.zero
            guard CGRectMakeWithDictionaryRepresentation(boundsDict, &bounds) else {
                continue
            }
            entries.append(HitTestWindowEntry(
                ownerPID: ownerPID,
                layer: layer,
                alpha: alpha,
                bounds: bounds
            ))
        }
        return entries
    }

    private func titlebarHitWindowInfo(at point: CGPoint) -> FocusedWindowInfo? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        guard let targetPID = Self.resolveDraggableTargetPID(
            at: point,
            in: Self.onScreenHitTestWindows(),
            ownPID: ownPID
        ) else {
            return nil
        }

        // Query the remote application's AXUIElement directly (never systemWide) so HIServices
        // cannot short-circuit into Core's own AppKit hierarchy on this background queue.
        let targetApp = AXUIElementCreateApplication(targetPID)
        Self.applyAXTimeout(targetApp, seconds: Self.axHitTestTimeout)

        var hitRef: AXUIElement?
        guard AXUIElementCopyElementAtPosition(targetApp, Float(point.x), Float(point.y), &hitRef) == .success,
              let hit = hitRef else {
            return nil
        }
        Self.applyAXTimeout(hit, seconds: Self.axHitTestTimeout)

        let role = Self.readAXStringAttribute(kAXRoleAttribute as CFString, from: hit)
        if let role, Self.nonDraggableHitRoles.contains(role) {
            return nil
        }

        let subrole = Self.readAXStringAttribute(kAXSubroleAttribute as CFString, from: hit)
        var parentRole: String?
        if role == "AXStaticText" || role == "AXGroup" || role == nil {
            if let parent = Self.copyAXElementAttribute(kAXParentAttribute as CFString, from: hit, timeout: Self.axHitTestTimeout) {
                parentRole = Self.readAXStringAttribute(kAXRoleAttribute as CFString, from: parent)
                if let parentRole, DesktopMover.interactiveTitlebarRoles.contains(parentRole) {
                    return nil
                }
            }
        }

        let axWindow: AXUIElement
        if role == "AXWindow" {
            axWindow = hit
        } else if let owningWindow = Self.copyAXElementAttribute(kAXWindowAttribute as CFString, from: hit, timeout: Self.axMessagingTimeout) {
            axWindow = owningWindow
        } else {
            return nil
        }
        Self.applyAXTimeout(axWindow, seconds: Self.axMessagingTimeout)

        guard let frame = readFrame(of: axWindow) else {
            return nil
        }
        guard Self.isTitlebarHit(
            point: point,
            windowFrame: frame,
            role: role,
            subrole: subrole,
            parentRole: parentRole
        ) else {
            return nil
        }

        var fsRef: CFTypeRef?
        let isFullScreen: Bool
        if AXUIElementCopyAttributeValue(axWindow, "AXFullScreen" as CFString, &fsRef) == .success,
           let num = fsRef as? NSNumber {
            isFullScreen = num.boolValue
        } else {
            isFullScreen = false
        }

        var settable: DarwinBoolean = false
        let isPositionSettable = AXUIElementIsAttributeSettable(axWindow, kAXPositionAttribute as CFString, &settable) == .success && settable.boolValue

        guard WindowMoveGuard.canManipulate(isFullScreen: isFullScreen, isPositionSettable: isPositionSettable) else {
            return nil
        }

        var pid: pid_t = 0
        AXUIElementGetPid(axWindow, &pid)
        guard pid > 0, pid != ownPID else { return nil }

        let appElement = AXUIElementCreateApplication(pid)
        Self.applyAXTimeout(appElement, seconds: Self.axMessagingTimeout)
        let key = "\(pid)-\(CFHash(axWindow))"
        return FocusedWindowInfo(
            appElement: appElement,
            element: axWindow,
            frame: frame,
            key: key,
            isFullScreen: isFullScreen,
            isPositionSettable: isPositionSettable
        )
    }

    /// Resolves the target application AX element by preferring `systemFocusedApp()`,
    /// falling back to `AXUIElementCreateApplication(pid)` from `frontmostPID()` when
    /// `kAXFocusedApplicationAttribute` fails (e.g. `-25204` on Chromium / Electron apps).
    /// Always rejects `ownPID` so background `axQueue` threads never invoke in-process AppKit AX.
    public static func resolveTargetAppElement(
        systemFocusedApp: () -> AXUIElement?,
        frontmostPID: () -> pid_t?,
        ownPID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) -> AXUIElement? {
        if let focusedApp = systemFocusedApp() {
            var focusedPID: pid_t = 0
            AXUIElementGetPid(focusedApp, &focusedPID)
            if focusedPID > 0, focusedPID != ownPID {
                applyAXTimeout(focusedApp)
                return focusedApp
            }
        }
        guard let pid = frontmostPID(), pid > 0, pid != ownPID else {
            return nil
        }
        let app = AXUIElementCreateApplication(pid)
        applyAXTimeout(app)
        return app
    }

    internal static func withEnhancedUIDisabled(
        read: () -> Bool,
        write: (Bool) -> Void,
        perform: () -> Void
    ) {
        let wasEnabled = read()
        if wasEnabled {
            write(false)
        }
        defer {
            if wasEnabled {
                write(true)
            }
        }
        perform()
    }

    private struct FocusedWindowInfo {
        let appElement: AXUIElement
        let element: AXUIElement
        let frame: CGRect
        let key: String
        let isFullScreen: Bool
        let isPositionSettable: Bool
    }

    private static func systemFocusedAppElement() -> AXUIElement? {
        let systemWide = AXUIElementCreateSystemWide()
        applyAXTimeout(systemWide)
        var appValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedApplicationAttribute as CFString,
            &appValue
        ) == .success,
              let raw = appValue,
              CFGetTypeID(raw) == AXUIElementGetTypeID() else {
            return nil
        }
        let app = raw as! AXUIElement
        applyAXTimeout(app)
        return app
    }

    private static func copyAXElementAttribute(
        _ attribute: CFString,
        from element: AXUIElement,
        timeout: Float = axMessagingTimeout
    ) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let raw = value,
              CFGetTypeID(raw) == AXUIElementGetTypeID() else {
            return nil
        }
        let child = raw as! AXUIElement
        applyAXTimeout(child, seconds: timeout)
        return child
    }

    private func resolveTargetWindow(for appElement: AXUIElement) -> (window: AXUIElement, frame: CGRect)? {
        Self.applyAXTimeout(appElement)
        if let focused = Self.copyAXElementAttribute(kAXFocusedWindowAttribute as CFString, from: appElement),
           let frame = readFrame(of: focused) {
            return (focused, frame)
        }
        if let main = Self.copyAXElementAttribute(kAXMainWindowAttribute as CFString, from: appElement),
           let frame = readFrame(of: main) {
            return (main, frame)
        }

        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let rawWindows = windowsRef as? [AnyObject] else {
            return nil
        }

        for rawWindow in rawWindows {
            guard CFGetTypeID(rawWindow) == AXUIElementGetTypeID() else { continue }
            let candidate = rawWindow as! AXUIElement
            Self.applyAXTimeout(candidate, seconds: Self.axHitTestTimeout)

            var minimizedRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(candidate, kAXMinimizedAttribute as CFString, &minimizedRef) == .success,
               let num = minimizedRef as? NSNumber,
               num.boolValue {
                continue
            }

            var subroleRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(candidate, kAXSubroleAttribute as CFString, &subroleRef) == .success,
                  let subrole = subroleRef as? String,
                  subrole == (kAXStandardWindowSubrole as String),
                  let frame = readFrame(of: candidate) else {
                continue
            }
            Self.applyAXTimeout(candidate)
            return (candidate, frame)
        }

        return nil
    }

    private func focusedWindowInfo() -> FocusedWindowInfo? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let primaryApp = Self.resolveTargetAppElement(
            systemFocusedApp: { Self.systemFocusedAppElement() },
            frontmostPID: { NSWorkspace.shared.frontmostApplication?.processIdentifier },
            ownPID: ownPID
        )

        var resolvedApp = primaryApp
        var resolvedPair = primaryApp.flatMap { resolveTargetWindow(for: $0) }

        // If kAXFocusedApplicationAttribute succeeded but yielded no usable window,
        // retry against NSWorkspace.shared.frontmostApplication when its PID differs.
        if resolvedPair == nil,
           let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier,
           frontPID > 0,
           frontPID != ownPID {
            var primaryPID: pid_t = 0
            if let primaryApp {
                AXUIElementGetPid(primaryApp, &primaryPID)
            }
            if primaryPID != frontPID {
                let fallbackApp = AXUIElementCreateApplication(frontPID)
                Self.applyAXTimeout(fallbackApp)
                if let fallbackPair = resolveTargetWindow(for: fallbackApp) {
                    resolvedApp = fallbackApp
                    resolvedPair = fallbackPair
                }
            }
        }

        guard let appElement = resolvedApp,
              let (axWindow, frame) = resolvedPair else {
            return nil
        }
        Self.applyAXTimeout(appElement)
        Self.applyAXTimeout(axWindow)

        var fsRef: CFTypeRef?
        let isFullScreen: Bool
        if AXUIElementCopyAttributeValue(axWindow, "AXFullScreen" as CFString, &fsRef) == .success,
           let num = fsRef as? NSNumber {
            isFullScreen = num.boolValue
        } else {
            isFullScreen = false
        }

        var settable: DarwinBoolean = false
        let isPositionSettable = AXUIElementIsAttributeSettable(axWindow, kAXPositionAttribute as CFString, &settable) == .success && settable.boolValue

        var pid: pid_t = 0
        AXUIElementGetPid(axWindow, &pid)
        let key = "\(pid)-\(CFHash(axWindow))"
        return FocusedWindowInfo(
            appElement: appElement,
            element: axWindow,
            frame: frame,
            key: key,
            isFullScreen: isFullScreen,
            isPositionSettable: isPositionSettable
        )
    }

    private func readFrame(of window: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef, CFGetTypeID(posVal) == AXValueGetTypeID(),
              let sizeVal = sizeRef, CFGetTypeID(sizeVal) == AXValueGetTypeID() else {
            return nil
        }

        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posVal as! AXValue, .cgPoint, &origin),
              AXValueGetValue(sizeVal as! AXValue, .cgSize, &size) else {
            return nil
        }
        return CGRect(origin: origin, size: size)
    }

    public func applyFrame(_ rect: CGRect, to window: AXUIElement, appElement: AXUIElement) {
        Self.applyAXTimeout(appElement, seconds: Self.axMutationTimeout)
        Self.applyAXTimeout(window, seconds: Self.axMutationTimeout)
        let enhancedUIKey = "AXEnhancedUserInterface" as CFString

        Self.withEnhancedUIDisabled(
            read: {
                var enhancedRef: CFTypeRef?
                guard AXUIElementCopyAttributeValue(appElement, enhancedUIKey, &enhancedRef) == .success,
                      let num = enhancedRef as? NSNumber else {
                    return false
                }
                return num.boolValue
            },
            write: { enabled in
                AXUIElementSetAttributeValue(
                    appElement,
                    enhancedUIKey,
                    enabled ? kCFBooleanTrue : kCFBooleanFalse
                )
            },
            perform: {
                var origin = rect.origin
                var size = rect.size

                if let sizeVal = AXValueCreate(.cgSize, &size) {
                    AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeVal)
                }
                if let posVal = AXValueCreate(.cgPoint, &origin) {
                    AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posVal)
                }
                // Follow-up size + position pass handles cross-display and aspect/grid-constrained windows
                if let sizeVal = AXValueCreate(.cgSize, &size) {
                    AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeVal)
                }
                if let posVal = AXValueCreate(.cgPoint, &origin) {
                    AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posVal)
                }
            }
        )
    }

    private func refreshScreenFramesCacheOnMain() {
        let screens = NSScreen.screens
        let primaryHeight = screens.first?.frame.height
        let frames: [ScreenFrame]
        if let primaryHeight {
            frames = screens.map { screen in
                ScreenFrame(
                    fullFrame: WindowGeometry.appKitToQuartz(rect: screen.frame, primaryScreenHeight: primaryHeight),
                    visibleFrame: WindowGeometry.appKitToQuartz(rect: screen.visibleFrame, primaryScreenHeight: primaryHeight)
                )
            }
        } else {
            frames = []
        }
        lock.withLock {
            cachedScreens = frames
            cachedPrimaryScreenHeight = primaryHeight
        }
    }

    private func screenSnapshot() -> (screens: [ScreenFrame], primaryHeight: CGFloat?) {
        let cached = lock.withLock { (cachedScreens, cachedPrimaryScreenHeight) }
        if !cached.0.isEmpty {
            return cached
        }
        if Thread.isMainThread {
            refreshScreenFramesCacheOnMain()
        } else {
            DispatchQueue.main.sync {
                self.refreshScreenFramesCacheOnMain()
            }
        }
        return lock.withLock { (cachedScreens, cachedPrimaryScreenHeight) }
    }

    private func screenIndex(containing rect: CGRect, in screens: [ScreenFrame]) -> Int {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        if let idx = screens.firstIndex(where: { $0.fullFrame.contains(center) }) {
            return idx
        }
        var bestIdx = 0
        var bestArea: CGFloat = -1
        for (idx, screen) in screens.enumerated() {
            let inter = rect.intersection(screen.fullFrame)
            let area = inter.isNull ? 0 : inter.width * inter.height
            if area > bestArea {
                bestArea = area
                bestIdx = idx
            }
        }
        return bestIdx
    }
}
