import CoreConfig
import Foundation

public final class EventPipeline: @unchecked Sendable {
    private let lock = NSLock()
    private var _hyperkeyFilter: (any HyperkeyEventFilter)?
    private var _switcherInterceptor: (any ModalKeyInterceptor)?
    private var _globalShortcutHandler: (any HotkeyHandler)?
    private var _launcherHandler: (any HotkeyHandler)?
    private var _windowHandler: (any HotkeyHandler)?
    private var _dragObserver: (any MouseDragObserver)?
    private var _isRecordingShortcut = false
    private var _recordingKeyDownHandler: (@Sendable (KeyEvent) -> Bool)?

    public init() {}

    public var hyperkeyFilter: (any HyperkeyEventFilter)? {
        get { lock.withLock { _hyperkeyFilter } }
        set { lock.withLock { _hyperkeyFilter = newValue } }
    }

    public var switcherInterceptor: (any ModalKeyInterceptor)? {
        get { lock.withLock { _switcherInterceptor } }
        set { lock.withLock { _switcherInterceptor = newValue } }
    }

    public var globalShortcutHandler: (any HotkeyHandler)? {
        get { lock.withLock { _globalShortcutHandler } }
        set { lock.withLock { _globalShortcutHandler = newValue } }
    }

    public var launcherHandler: (any HotkeyHandler)? {
        get { lock.withLock { _launcherHandler } }
        set { lock.withLock { _launcherHandler = newValue } }
    }

    public var windowHandler: (any HotkeyHandler)? {
        get { lock.withLock { _windowHandler } }
        set { lock.withLock { _windowHandler = newValue } }
    }

    public var dragObserver: (any MouseDragObserver)? {
        get { lock.withLock { _dragObserver } }
        set { lock.withLock { _dragObserver = newValue } }
    }

    /// When true, Hyperkey modifier injection stays active while Switcher, Launcher, and Windows hotkeys pass through so bound shortcuts can be recorded.
    public var isRecordingShortcut: Bool {
        get { lock.withLock { _isRecordingShortcut } }
        set { lock.withLock { _isRecordingShortcut = newValue } }
    }

    /// Optional handler invoked on `.keyDown` during `isRecordingShortcut` after Hyperkey modifier injection.
    /// Returning `true` consumes the keyDown at the session event tap before WindowServer can trigger active macOS shortcuts.
    public var recordingKeyDownHandler: (@Sendable (KeyEvent) -> Bool)? {
        get { lock.withLock { _recordingKeyDownHandler } }
        set { lock.withLock { _recordingKeyDownHandler = newValue } }
    }

    public func processKeyEvent(_ event: KeyEvent) -> EventDisposition {
        if event.userData == CoreEventConstants.syntheticUserData {
            return .passThrough
        }

        let (hyperkey, switcher, globalShortcut, launcher, windows, recording, recordingHandler) = lock.withLock {
            (_hyperkeyFilter, _switcherInterceptor, _globalShortcutHandler, _launcherHandler, _windowHandler, _isRecordingShortcut, _recordingKeyDownHandler)
        }

        var currentEvent = event
        var modifiedFlags: ModifierFlags?

        if let hyperkey {
            switch hyperkey.handleKeyEvent(currentEvent) {
            case .consume:
                return .consume
            case .replaceModifiers(let updated):
                currentEvent.modifiers = updated
                modifiedFlags = updated
            case .passThrough:
                break
            }
        }

        if recording {
            if currentEvent.kind == .keyDown, let recordingHandler {
                if currentEvent.isAutoRepeat {
                    return .consume
                }
                if recordingHandler(currentEvent) {
                    return .consume
                }
            }
            if let modifiedFlags {
                return .replaceModifiers(modifiedFlags)
            }
            return .passThrough
        }

        if let switcher, switcher.handleKeyEvent(currentEvent) {
            return .consume
        }

        if currentEvent.kind == .keyDown {
            if let globalShortcut, globalShortcut.handleKeyDown(currentEvent) {
                return .consume
            }
            if let launcher, launcher.handleKeyDown(currentEvent) {
                return .consume
            }
            if let windows, windows.handleKeyDown(currentEvent) {
                return .consume
            }
        }

        if let modifiedFlags {
            return .replaceModifiers(modifiedFlags)
        }
        return .passThrough
    }

    public func processMouseEvent(_ event: MouseEvent) -> EventDisposition {
        if event.userData == CoreEventConstants.syntheticUserData {
            return .passThrough
        }

        let (hyperkey, dragObserver) = lock.withLock {
            (_hyperkeyFilter, _dragObserver)
        }

        hyperkey?.observeMouseEvent(event)
        dragObserver?.observeMouseEvent(event)

        if let hyperkey, hyperkey.isHyperHeld {
            return .replaceModifiers(event.modifiers.union(.hyper))
        }
        return .passThrough
    }

    /// Processes non-left-mouse pointer events (right/other mouse, move, scroll) for Hyperkey modifier injection
    /// without invoking the left-mouse window drag observer.
    public func processAuxiliaryMouseEvent(_ event: AuxiliaryMouseEvent) -> EventDisposition {
        if event.userData == CoreEventConstants.syntheticUserData {
            return .passThrough
        }

        let hyperkey = lock.withLock { _hyperkeyFilter }
        hyperkey?.observeAuxiliaryMouseEvent(event)

        if let hyperkey, hyperkey.isHyperHeld {
            return .replaceModifiers(event.modifiers.union(.hyper))
        }
        return .passThrough
    }

    /// Resets transient input state across all pipeline stages (e.g., on tap disable or Secure Input recovery)
    /// so stuck modifiers, modal switcher sessions, or active drags cannot wedge input.
    public func resetTransientState() {
        let (hyperkey, switcher, dragObserver) = lock.withLock {
            (_hyperkeyFilter, _switcherInterceptor, _dragObserver)
        }
        hyperkey?.resetTransientState()
        switcher?.resetTransientState()
        dragObserver?.resetTransientState()
    }

    /// Reconciles stateful pipeline stages against live session modifier flags (e.g., from `CGEventSource.flagsState`).
    public func reconcileModifiers(_ liveModifiers: ModifierFlags) {
        let (hyperkey, switcher) = lock.withLock {
            (_hyperkeyFilter, _switcherInterceptor)
        }
        hyperkey?.reconcileModifiers(liveModifiers)
        switcher?.reconcileModifiers(liveModifiers)
    }
}
