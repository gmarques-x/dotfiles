import CoreConfig
import CoreGraphics
import Foundation
import os

internal final class EventTapHandle: @unchecked Sendable {
    let machPort: CFMachPort?
    let runLoopSource: CFRunLoopSource
    private let lock = NSLock()
    private var invalidated = false
    private let enableHandler: @Sendable (Bool) -> Void
    private let invalidateHandler: @Sendable () -> Void

    init(machPort: CFMachPort, runLoopSource: CFRunLoopSource) {
        self.machPort = machPort
        self.runLoopSource = runLoopSource
        nonisolated(unsafe) let port = machPort
        self.enableHandler = { enabled in
            CGEvent.tapEnable(tap: port, enable: enabled)
        }
        self.invalidateHandler = {
            CFMachPortInvalidate(port)
        }
    }

    init(
        runLoopSource: CFRunLoopSource,
        enableHandler: @escaping @Sendable (Bool) -> Void,
        invalidateHandler: @escaping @Sendable () -> Void
    ) {
        self.machPort = nil
        self.runLoopSource = runLoopSource
        self.enableHandler = enableHandler
        self.invalidateHandler = invalidateHandler
    }

    func setEnabled(_ enabled: Bool) {
        let shouldCall = lock.withLock { !invalidated }
        guard shouldCall else { return }
        enableHandler(enabled)
    }

    func invalidate() {
        let shouldInvalidate = lock.withLock { () -> Bool in
            guard !invalidated else { return false }
            invalidated = true
            return true
        }
        guard shouldInvalidate else { return }
        invalidateHandler()
    }
}

internal typealias EventTapFactory = @Sendable (
    _ mask: CGEventMask,
    _ callback: CGEventTapCallBack,
    _ userInfo: UnsafeMutableRawPointer?
) -> EventTapHandle?

public final class EventTapController: @unchecked Sendable {
    private static let logger = Logger(subsystem: "com.dotfiles.core", category: "CoreEventEngine")

    public let pipeline: EventPipeline

    private let lifecycleLock = NSLock()
    private let stateLock = NSLock()

    private let tapFactory: EventTapFactory
    private let flagsStateProvider: @Sendable () -> ModifierFlags

    private var tapHandle: EventTapHandle?
    private var tapRunLoop: CFRunLoop?
    private var tapThread: Thread?
    private var tapExitSemaphore: DispatchSemaphore?
    private var _isRunning = false
    private var needsFlagsReconcile = false

    public var isRunning: Bool {
        stateLock.withLock { _isRunning }
    }

    public convenience init(pipeline: EventPipeline) {
        self.init(
            pipeline: pipeline,
            tapFactory: Self.liveTapFactory,
            flagsStateProvider: {
                ModifierFlags(cgEventFlags: CGEventSource.flagsState(.combinedSessionState))
            }
        )
    }

    internal init(
        pipeline: EventPipeline,
        tapFactory: @escaping EventTapFactory,
        flagsStateProvider: @escaping @Sendable () -> ModifierFlags = {
            ModifierFlags(cgEventFlags: CGEventSource.flagsState(.combinedSessionState))
        }
    ) {
        self.pipeline = pipeline
        self.tapFactory = tapFactory
        self.flagsStateProvider = flagsStateProvider
    }

    deinit {
        stop()
    }

    @discardableResult
    public func start() -> Bool {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }

        if stateLock.withLock({ _isRunning }) {
            return true
        }

        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.leftMouseDragged.rawValue) |
            (1 << CGEventType.leftMouseUp.rawValue) |
            (1 << CGEventType.rightMouseDown.rawValue) |
            (1 << CGEventType.rightMouseDragged.rawValue) |
            (1 << CGEventType.rightMouseUp.rawValue) |
            (1 << CGEventType.otherMouseDown.rawValue) |
            (1 << CGEventType.otherMouseDragged.rawValue) |
            (1 << CGEventType.otherMouseUp.rawValue) |
            (1 << CGEventType.mouseMoved.rawValue) |
            (1 << CGEventType.scrollWheel.rawValue)

        let readySemaphore = DispatchSemaphore(value: 0)
        let exitSemaphore = DispatchSemaphore(value: 0)

        final class StartBox: @unchecked Sendable {
            var succeeded = false
            var handle: EventTapHandle?
            var runLoop: CFRunLoop?
        }
        let startBox = StartBox()

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let factory = self.tapFactory

        final class UnretainedContext: @unchecked Sendable {
            let ptr: UnsafeMutableRawPointer
            init(_ ptr: UnsafeMutableRawPointer) { self.ptr = ptr }
        }
        let context = UnretainedContext(selfPtr)

        let thread = Thread {
            guard let handle = factory(mask, EventTapController.tapCallback, context.ptr) else {
                readySemaphore.signal()
                exitSemaphore.signal()
                return
            }

            let runLoop = CFRunLoopGetCurrent()!
            CFRunLoopAddSource(runLoop, handle.runLoopSource, .commonModes)
            handle.setEnabled(true)

            startBox.handle = handle
            startBox.runLoop = runLoop
            startBox.succeeded = true

            // Make the handle visible to callbacks before signaling start() completion.
            let controller = Unmanaged<EventTapController>.fromOpaque(context.ptr).takeUnretainedValue()
            controller.stateLock.withLock {
                controller.tapHandle = handle
                controller.tapRunLoop = runLoop
                controller._isRunning = true
                controller.needsFlagsReconcile = false
            }

            readySemaphore.signal()

            CFRunLoopRun()

            // Defensive cleanup in case the run loop exited externally.
            CFRunLoopRemoveSource(runLoop, handle.runLoopSource, .commonModes)
            handle.setEnabled(false)
            handle.invalidate()

            exitSemaphore.signal()
        }

        thread.name = "com.dotfiles.core.event-tap"
        thread.qualityOfService = .userInteractive
        thread.start()

        readySemaphore.wait()

        guard startBox.succeeded else {
            exitSemaphore.wait()
            Self.logger.error("Failed to create CGEventTap on dedicated event-tap thread")
            return false
        }

        stateLock.withLock {
            tapThread = thread
            tapExitSemaphore = exitSemaphore
        }

        Self.logger.info("Started CGEventTap on dedicated high-priority thread")
        return true
    }

    public func stop() {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }

        let (handle, runLoop, thread, exitSemaphore) = stateLock.withLock {
            () -> (EventTapHandle?, CFRunLoop?, Thread?, DispatchSemaphore?) in
            let currentHandle = tapHandle
            let currentRunLoop = tapRunLoop
            let currentThread = tapThread
            let currentExit = tapExitSemaphore
            tapHandle = nil
            tapRunLoop = nil
            tapThread = nil
            tapExitSemaphore = nil
            _isRunning = false
            needsFlagsReconcile = false
            return (currentHandle, currentRunLoop, currentThread, currentExit)
        }

        if let handle {
            handle.setEnabled(false)
            handle.invalidate()
        }
        if let runLoop, let handle {
            CFRunLoopRemoveSource(runLoop, handle.runLoopSource, .commonModes)
        }
        if let runLoop {
            CFRunLoopStop(runLoop)
            CFRunLoopWakeUp(runLoop)
        }
        if let exitSemaphore, let thread, Thread.current !== thread {
            let result = exitSemaphore.wait(timeout: .now() + .seconds(2))
            if result == .timedOut {
                Self.logger.warning("Timed out waiting for event-tap thread to exit")
            }
        }
        if handle != nil {
            Self.logger.info("Stopped CGEventTap")
        }
    }

    private static let liveTapFactory: EventTapFactory = { mask, callback, userInfo in
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: userInfo
        ) else {
            return nil
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            return nil
        }
        return EventTapHandle(machPort: tap, runLoopSource: source)
    }

    private static let tapCallback: CGEventTapCallBack = { _, type, cgEvent, refcon in
        guard let refcon else {
            return Unmanaged.passUnretained(cgEvent)
        }
        let controller = Unmanaged<EventTapController>.fromOpaque(refcon).takeUnretainedValue()
        return controller.handle(type: type, cgEvent: cgEvent)
    }

    internal func handleTapDisabled(reason: CGEventType) {
        let reasonName = reason == .tapDisabledByTimeout ? "timeout" : "userInput"
        Self.logger.warning("Event tap disabled by \(reasonName, privacy: .public); resetting transient state and re-enabling")

        let handle = stateLock.withLock { () -> EventTapHandle? in
            needsFlagsReconcile = true
            return tapHandle
        }

        pipeline.resetTransientState()
        handle?.setEnabled(true)
    }

    internal func reconcileFlagsIfNeeded() {
        let shouldReconcile = stateLock.withLock { () -> Bool in
            guard needsFlagsReconcile else { return false }
            needsFlagsReconcile = false
            return true
        }
        guard shouldReconcile else { return }

        let liveFlags = flagsStateProvider()
        pipeline.reconcileModifiers(liveFlags)
    }

    internal func handleForTesting(type: CGEventType, cgEvent: CGEvent) -> Unmanaged<CGEvent>? {
        handle(type: type, cgEvent: cgEvent)
    }

    private func handle(type: CGEventType, cgEvent: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            handleTapDisabled(reason: type)
            return Unmanaged.passUnretained(cgEvent)
        }

        let userData = cgEvent.getIntegerValueField(.eventSourceUserData)
        if userData == CoreEventConstants.syntheticUserData {
            return Unmanaged.passUnretained(cgEvent)
        }

        reconcileFlagsIfNeeded()

        let mods = ModifierFlags(cgEventFlags: cgEvent.flags)

        switch type {
        case .keyDown, .keyUp, .flagsChanged:
            let kind: KeyEvent.Kind
            switch type {
            case .keyDown: kind = .keyDown
            case .keyUp: kind = .keyUp
            default: kind = .flagsChanged
            }
            let event = KeyEvent(
                kind: kind,
                keyCode: UInt16(cgEvent.getIntegerValueField(.keyboardEventKeycode)),
                modifiers: mods,
                isAutoRepeat: cgEvent.getIntegerValueField(.keyboardEventAutorepeat) != 0,
                timestampNs: cgEvent.timestamp,
                userData: userData
            )
            return apply(disposition: pipeline.processKeyEvent(event), to: cgEvent)

        case .leftMouseDown, .leftMouseDragged, .leftMouseUp:
            let kind: MouseEvent.Kind
            switch type {
            case .leftMouseDown: kind = .leftMouseDown
            case .leftMouseDragged: kind = .leftMouseDragged
            default: kind = .leftMouseUp
            }
            let event = MouseEvent(
                kind: kind,
                location: cgEvent.location,
                modifiers: mods,
                userData: userData
            )
            return apply(disposition: pipeline.processMouseEvent(event), to: cgEvent)

        case .rightMouseDown, .rightMouseDragged, .rightMouseUp,
             .otherMouseDown, .otherMouseDragged, .otherMouseUp,
             .mouseMoved, .scrollWheel:
            let kind: AuxiliaryMouseEvent.Kind
            switch type {
            case .rightMouseDown: kind = .rightMouseDown
            case .rightMouseDragged: kind = .rightMouseDragged
            case .rightMouseUp: kind = .rightMouseUp
            case .otherMouseDown: kind = .otherMouseDown
            case .otherMouseDragged: kind = .otherMouseDragged
            case .otherMouseUp: kind = .otherMouseUp
            case .mouseMoved: kind = .mouseMoved
            default: kind = .scrollWheel
            }
            let event = AuxiliaryMouseEvent(
                kind: kind,
                location: cgEvent.location,
                modifiers: mods,
                userData: userData
            )
            return apply(disposition: pipeline.processAuxiliaryMouseEvent(event), to: cgEvent)

        default:
            return Unmanaged.passUnretained(cgEvent)
        }
    }

    private func apply(disposition: EventDisposition, to cgEvent: CGEvent) -> Unmanaged<CGEvent>? {
        switch disposition {
        case .passThrough:
            return Unmanaged.passUnretained(cgEvent)
        case .consume:
            return nil
        case .replaceModifiers(let updatedMods):
            var flags = cgEvent.flags
            flags.remove([.maskControl, .maskAlternate, .maskShift, .maskCommand])
            flags.insert(updatedMods.cgEventFlags)
            cgEvent.flags = flags
            return Unmanaged.passUnretained(cgEvent)
        }
    }
}
