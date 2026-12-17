import CoreGraphics
import Foundation
import Testing
@testable import CoreConfig
@testable import CoreEventEngine

private final class SpyHotkeyHandler: HotkeyHandler, @unchecked Sendable {
    let shouldConsume: Bool
    var receivedEvents: [KeyEvent] = []

    init(shouldConsume: Bool) {
        self.shouldConsume = shouldConsume
    }

    func handleKeyDown(_ event: KeyEvent) -> Bool {
        receivedEvents.append(event)
        return shouldConsume
    }
}

private final class StubHyperkeyFilter: HyperkeyEventFilter, @unchecked Sendable {
    let injectedModifiers: ModifierFlags
    var isHyperHeld: Bool { true }

    init(injectedModifiers: ModifierFlags) {
        self.injectedModifiers = injectedModifiers
    }

    func handleKeyEvent(_ event: KeyEvent) -> EventDisposition {
        .replaceModifiers(event.modifiers.union(injectedModifiers))
    }

    func observeMouseEvent(_ event: MouseEvent) {}
}

private final class StubModalInterceptor: ModalKeyInterceptor, @unchecked Sendable {
    let shouldConsume: Bool

    init(shouldConsume: Bool) {
        self.shouldConsume = shouldConsume
    }

    func handleKeyEvent(_ event: KeyEvent) -> Bool {
        shouldConsume
    }
}

@Test func syntheticEventsBypassEntirePipeline() {
    let pipeline = EventPipeline()
    let spy = SpyHotkeyHandler(shouldConsume: true)
    pipeline.launcherHandler = spy

    let synthetic = KeyEvent(kind: .keyDown, keyCode: 17, modifiers: .hyper, isAutoRepeat: false, timestampNs: 1, userData: CoreEventConstants.syntheticUserData)
    #expect(pipeline.processKeyEvent(synthetic) == .passThrough)
    #expect(spy.receivedEvents.isEmpty)
}

@Test func hyperkeyTransformsModifiersBeforeDownstreamHandlers() {
    let pipeline = EventPipeline()
    pipeline.hyperkeyFilter = StubHyperkeyFilter(injectedModifiers: .hyper)
    let launcher = SpyHotkeyHandler(shouldConsume: true)
    pipeline.launcherHandler = launcher

    let event = KeyEvent(kind: .keyDown, keyCode: 17, modifiers: [], isAutoRepeat: false, timestampNs: 1, userData: 0)
    #expect(pipeline.processKeyEvent(event) == .consume)
    #expect(launcher.receivedEvents.first?.modifiers == .hyper)
}

@Test func switcherTakesPriorityOverLauncherAndWindows() {
    let pipeline = EventPipeline()
    let switcher = StubModalInterceptor(shouldConsume: true)
    let launcher = SpyHotkeyHandler(shouldConsume: true)
    let windows = SpyHotkeyHandler(shouldConsume: true)
    pipeline.switcherInterceptor = switcher
    pipeline.launcherHandler = launcher
    pipeline.windowHandler = windows

    let event = KeyEvent(kind: .keyDown, keyCode: 48, modifiers: .command, isAutoRepeat: false, timestampNs: 1, userData: 0)
    #expect(pipeline.processKeyEvent(event) == .consume)
    #expect(launcher.receivedEvents.isEmpty)
    #expect(windows.receivedEvents.isEmpty)
}

@Test func launcherTakesPriorityOverWindows() {
    let pipeline = EventPipeline()
    let launcher = SpyHotkeyHandler(shouldConsume: true)
    let windows = SpyHotkeyHandler(shouldConsume: true)
    pipeline.launcherHandler = launcher
    pipeline.windowHandler = windows

    let event = KeyEvent(kind: .keyDown, keyCode: 17, modifiers: .hyper, isAutoRepeat: false, timestampNs: 1, userData: 0)
    #expect(pipeline.processKeyEvent(event) == .consume)
    #expect(launcher.receivedEvents.count == 1)
    #expect(windows.receivedEvents.isEmpty)
}

@Test func shortcutRecordingModePassesHotkeysThroughWhileKeepingHyperkeyActive() {
    let pipeline = EventPipeline()
    pipeline.hyperkeyFilter = StubHyperkeyFilter(injectedModifiers: .hyper)
    let switcher = StubModalInterceptor(shouldConsume: true)
    let launcher = SpyHotkeyHandler(shouldConsume: true)
    let windows = SpyHotkeyHandler(shouldConsume: true)
    pipeline.switcherInterceptor = switcher
    pipeline.launcherHandler = launcher
    pipeline.windowHandler = windows
    pipeline.isRecordingShortcut = true

    let event = KeyEvent(kind: .keyDown, keyCode: 36, modifiers: [], isAutoRepeat: false, timestampNs: 1, userData: 0)
    #expect(pipeline.processKeyEvent(event) == .replaceModifiers(.hyper))
    #expect(launcher.receivedEvents.isEmpty)
    #expect(windows.receivedEvents.isEmpty)
}

@Test func globalShortcutHandlerDispatchesOnKeyDownAndRespectsRecordingMode() {
    let pipeline = EventPipeline()
    pipeline.hyperkeyFilter = StubHyperkeyFilter(injectedModifiers: .hyper)
    let globalHandler = SpyHotkeyHandler(shouldConsume: true)
    let launcher = SpyHotkeyHandler(shouldConsume: true)
    let windows = SpyHotkeyHandler(shouldConsume: true)
    pipeline.globalShortcutHandler = globalHandler
    pipeline.launcherHandler = launcher
    pipeline.windowHandler = windows

    // Normal keyDown: Hyperkey injects modifiers, globalShortcutHandler receives & consumes
    let keyDown = KeyEvent(kind: .keyDown, keyCode: 17, modifiers: [], isAutoRepeat: false, timestampNs: 1, userData: 0)
    #expect(pipeline.processKeyEvent(keyDown) == .consume)
    #expect(globalHandler.receivedEvents.count == 1)
    #expect(globalHandler.receivedEvents.first?.modifiers == .hyper)
    #expect(launcher.receivedEvents.isEmpty)
    #expect(windows.receivedEvents.isEmpty)

    // keyUp does NOT invoke globalShortcutHandler
    let keyUp = KeyEvent(kind: .keyUp, keyCode: 17, modifiers: [], isAutoRepeat: false, timestampNs: 2, userData: 0)
    #expect(pipeline.processKeyEvent(keyUp) == .replaceModifiers(.hyper))
    #expect(globalHandler.receivedEvents.count == 1)

    // Synthetic events bypass globalShortcutHandler
    let synthetic = KeyEvent(
        kind: .keyDown,
        keyCode: 17,
        modifiers: .hyper,
        isAutoRepeat: false,
        timestampNs: 3,
        userData: CoreEventConstants.syntheticUserData
    )
    #expect(pipeline.processKeyEvent(synthetic) == .passThrough)
    #expect(globalHandler.receivedEvents.count == 1)

    // Shortcut recording mode skips globalShortcutHandler while preserving Hyperkey injection
    pipeline.isRecordingShortcut = true
    #expect(pipeline.processKeyEvent(keyDown) == .replaceModifiers(.hyper))
    #expect(globalHandler.receivedEvents.count == 1)

    // Switcher modal interceptor takes priority over globalShortcutHandler
    pipeline.isRecordingShortcut = false
    pipeline.switcherInterceptor = StubModalInterceptor(shouldConsume: true)
    #expect(pipeline.processKeyEvent(keyDown) == .consume)
    #expect(globalHandler.receivedEvents.count == 1)

    // Unhandled globalShortcutHandler falls through to launcher / windows
    pipeline.switcherInterceptor = nil
    let passThroughGlobal = SpyHotkeyHandler(shouldConsume: false)
    pipeline.globalShortcutHandler = passThroughGlobal
    #expect(pipeline.processKeyEvent(keyDown) == .consume)
    #expect(passThroughGlobal.receivedEvents.count == 1)
    #expect(launcher.receivedEvents.count == 1)
}

private final class LockedKeyEvents: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [KeyEvent] = []

    func append(_ event: KeyEvent) {
        lock.withLock { storage.append(event) }
    }

    var values: [KeyEvent] {
        lock.withLock { storage }
    }
}

@Test func shortcutRecordingHandlerCapturesKeyDownWithHyperAndConsumesAutoRepeat() {
    let pipeline = EventPipeline()
    pipeline.hyperkeyFilter = StubHyperkeyFilter(injectedModifiers: .hyper)
    let switcher = StubModalInterceptor(shouldConsume: true)
    let globalHandler = SpyHotkeyHandler(shouldConsume: true)
    let launcher = SpyHotkeyHandler(shouldConsume: true)
    let windows = SpyHotkeyHandler(shouldConsume: true)
    pipeline.switcherInterceptor = switcher
    pipeline.globalShortcutHandler = globalHandler
    pipeline.launcherHandler = launcher
    pipeline.windowHandler = windows

    let captured = LockedKeyEvents()
    pipeline.recordingKeyDownHandler = { event in
        captured.append(event)
        return true
    }
    pipeline.isRecordingShortcut = true

    // KeyDown captures with Hyper modifiers and skips downstream handlers
    let keyDown = KeyEvent(kind: .keyDown, keyCode: 33, modifiers: [], isAutoRepeat: false, timestampNs: 1, userData: 0)
    #expect(pipeline.processKeyEvent(keyDown) == .consume)
    #expect(captured.values.count == 1)
    #expect(captured.values.first?.keyCode == 33)
    #expect(captured.values.first?.modifiers == .hyper)
    #expect(globalHandler.receivedEvents.isEmpty)
    #expect(launcher.receivedEvents.isEmpty)
    #expect(windows.receivedEvents.isEmpty)

    // Auto-repeat keyDown is consumed without invoking recordingKeyDownHandler again
    let repeatDown = KeyEvent(kind: .keyDown, keyCode: 33, modifiers: [], isAutoRepeat: true, timestampNs: 2, userData: 0)
    #expect(pipeline.processKeyEvent(repeatDown) == .consume)
    #expect(captured.values.count == 1)

    // KeyUp passes through without invoking recordingKeyDownHandler
    let keyUp = KeyEvent(kind: .keyUp, keyCode: 33, modifiers: [], isAutoRepeat: false, timestampNs: 3, userData: 0)
    #expect(pipeline.processKeyEvent(keyUp) == .replaceModifiers(.hyper))
    #expect(captured.values.count == 1)

    // Returning false falls back to replaceModifiers / passThrough
    pipeline.recordingKeyDownHandler = { _ in false }
    #expect(pipeline.processKeyEvent(keyDown) == .replaceModifiers(.hyper))
    pipeline.hyperkeyFilter = nil
    #expect(pipeline.processKeyEvent(keyDown) == .passThrough)

    // When not recording, recordingKeyDownHandler is never invoked
    pipeline.recordingKeyDownHandler = { event in
        captured.append(event)
        return true
    }
    pipeline.isRecordingShortcut = false
    pipeline.switcherInterceptor = nil
    #expect(pipeline.processKeyEvent(keyDown) == .consume)
    #expect(captured.values.count == 1)
    #expect(globalHandler.receivedEvents.count == 1)
}

private final class TransientStateSpyHyperkey: HyperkeyEventFilter, @unchecked Sendable {
    private let lock = NSLock()
    private var _isHyperHeld = false
    private var _resetCount = 0
    private var _reconciledFlags: [ModifierFlags] = []

    var isHyperHeld: Bool {
        get { lock.withLock { _isHyperHeld } }
        set { lock.withLock { _isHyperHeld = newValue } }
    }
    var resetCount: Int { lock.withLock { _resetCount } }
    var reconciledFlags: [ModifierFlags] { lock.withLock { _reconciledFlags } }

    func handleKeyEvent(_ event: KeyEvent) -> EventDisposition {
        isHyperHeld ? .replaceModifiers(event.modifiers.union(.hyper)) : .passThrough
    }

    func observeMouseEvent(_ event: MouseEvent) {}

    func resetTransientState() {
        lock.withLock {
            _isHyperHeld = false
            _resetCount += 1
        }
    }

    func reconcileModifiers(_ liveModifiers: ModifierFlags) {
        lock.withLock { _reconciledFlags.append(liveModifiers) }
    }
}

private final class TransientStateSpyModal: ModalKeyInterceptor, @unchecked Sendable {
    private let lock = NSLock()
    private var _active = true
    private var _resetCount = 0
    private var _reconciledFlags: [ModifierFlags] = []

    var active: Bool {
        get { lock.withLock { _active } }
        set { lock.withLock { _active = newValue } }
    }
    var resetCount: Int { lock.withLock { _resetCount } }
    var reconciledFlags: [ModifierFlags] { lock.withLock { _reconciledFlags } }

    func handleKeyEvent(_ event: KeyEvent) -> Bool {
        lock.withLock { _active }
    }

    func resetTransientState() {
        lock.withLock {
            _active = false
            _resetCount += 1
        }
    }

    func reconcileModifiers(_ liveModifiers: ModifierFlags) {
        lock.withLock {
            _reconciledFlags.append(liveModifiers)
            if !liveModifiers.contains(.command) {
                _active = false
            }
        }
    }
}

private final class TransientStateSpyDragObserver: MouseDragObserver, @unchecked Sendable {
    private let lock = NSLock()
    private var _resetCount = 0

    var resetCount: Int { lock.withLock { _resetCount } }

    func observeMouseEvent(_ event: MouseEvent) {}

    func resetTransientState() {
        lock.withLock { _resetCount += 1 }
    }
}

private final class LockedTapProbeState: @unchecked Sendable {
    private let lock = NSLock()
    private var _createCount = 0
    private var _createdOnMainThread = true
    private var _createdQoS: QualityOfService = .default
    private var _createdOnMainRunLoop = true
    private var _enableCalls: [Bool] = []
    private var _invalidateCount = 0
    private var _liveFlags: ModifierFlags = [.shift]

    var createCount: Int { lock.withLock { _createCount } }
    var createdOnMainThread: Bool { lock.withLock { _createdOnMainThread } }
    var createdQoS: QualityOfService { lock.withLock { _createdQoS } }
    var createdOnMainRunLoop: Bool { lock.withLock { _createdOnMainRunLoop } }
    var enableCalls: [Bool] { lock.withLock { _enableCalls } }
    var invalidateCount: Int { lock.withLock { _invalidateCount } }
    var liveFlags: ModifierFlags {
        get { lock.withLock { _liveFlags } }
        set { lock.withLock { _liveFlags = newValue } }
    }

    func recordCreate(onMainThread: Bool, qos: QualityOfService, onMainRunLoop: Bool) {
        lock.withLock {
            _createCount += 1
            _createdOnMainThread = onMainThread
            _createdQoS = qos
            _createdOnMainRunLoop = onMainRunLoop
        }
    }

    func recordEnable(_ enabled: Bool) {
        lock.withLock { _enableCalls.append(enabled) }
    }

    func recordInvalidate() {
        lock.withLock { _invalidateCount += 1 }
    }
}

@Test func eventTapRunsOnDedicatedHighPriorityThreadWithOwnRunLoop() {
    let state = LockedTapProbeState()

    let factory: EventTapFactory = { _, _, _ in
        var ctx = CFRunLoopSourceContext()
        let source = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &ctx)!
        state.recordCreate(
            onMainThread: Thread.isMainThread,
            qos: Thread.current.qualityOfService,
            onMainRunLoop: CFRunLoopGetCurrent() === CFRunLoopGetMain()
        )
        return EventTapHandle(
            runLoopSource: source,
            enableHandler: { enabled in state.recordEnable(enabled) },
            invalidateHandler: { state.recordInvalidate() }
        )
    }

    let controller = EventTapController(pipeline: EventPipeline(), tapFactory: factory)
    #expect(controller.start() == true)
    #expect(controller.isRunning == true)

    // Duplicate start must be an atomic no-op without creating a second tap.
    #expect(controller.start() == true)
    #expect(state.createCount == 1)
    #expect(state.createdOnMainThread == false)
    #expect(state.createdQoS == .userInteractive)
    #expect(state.createdOnMainRunLoop == false)
    #expect(state.enableCalls == [true])

    controller.stop()
    #expect(controller.isRunning == false)
    #expect(state.invalidateCount == 1)
    #expect(state.enableCalls == [true, false])

    // Restarting after stop spawns a fresh dedicated tap thread cleanly.
    #expect(controller.start() == true)
    #expect(state.createCount == 2)
    controller.stop()
    #expect(state.invalidateCount == 2)
}

@Test func tapDisableResetsTransientStateAndReconcilesFlagsOnNextEvent() throws {
    let state = LockedTapProbeState()

    let factory: EventTapFactory = { _, _, _ in
        var ctx = CFRunLoopSourceContext()
        let source = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &ctx)!
        return EventTapHandle(
            runLoopSource: source,
            enableHandler: { enabled in state.recordEnable(enabled) },
            invalidateHandler: {}
        )
    }

    let pipeline = EventPipeline()
    let hyperkey = TransientStateSpyHyperkey()
    let switcher = TransientStateSpyModal()
    let drag = TransientStateSpyDragObserver()
    hyperkey.isHyperHeld = true
    switcher.active = true
    pipeline.hyperkeyFilter = hyperkey
    pipeline.switcherInterceptor = switcher
    pipeline.dragObserver = drag

    let controller = EventTapController(
        pipeline: pipeline,
        tapFactory: factory,
        flagsStateProvider: { state.liveFlags }
    )
    #expect(controller.start() == true)
    defer { controller.stop() }

    let dummyEvent = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true))
    dummyEvent.flags = []

    // 1. Timeout disable resets hyper, switcher, drag and re-enables the tap.
    _ = controller.handleForTesting(type: .tapDisabledByTimeout, cgEvent: dummyEvent)
    #expect(hyperkey.resetCount == 1)
    #expect(hyperkey.isHyperHeld == false)
    #expect(switcher.resetCount == 1)
    #expect(switcher.active == false)
    #expect(drag.resetCount == 1)
    #expect(state.enableCalls == [true, true])

    // 2. Next normal event reconciles against live CGEventSource.flagsState once.
    _ = controller.handleForTesting(type: .keyDown, cgEvent: dummyEvent)
    #expect(hyperkey.reconciledFlags == [[.shift]])
    #expect(switcher.reconciledFlags == [[.shift]])

    // Subsequent event does not re-trigger reconciliation until another disable occurs.
    _ = controller.handleForTesting(type: .keyDown, cgEvent: dummyEvent)
    #expect(hyperkey.reconciledFlags.count == 1)
    #expect(switcher.reconciledFlags.count == 1)

    // 3. User-input disable triggers the same reset + reconciliation cycle.
    state.liveFlags = []
    hyperkey.isHyperHeld = true
    switcher.active = true
    _ = controller.handleForTesting(type: .tapDisabledByUserInput, cgEvent: dummyEvent)
    #expect(hyperkey.resetCount == 2)
    #expect(switcher.resetCount == 2)
    #expect(drag.resetCount == 2)

    _ = controller.handleForTesting(type: .keyUp, cgEvent: dummyEvent)
    #expect(hyperkey.reconciledFlags == [[.shift], []])
    #expect(switcher.reconciledFlags == [[.shift], []])
}

private final class SpyDragCounter: MouseDragObserver, @unchecked Sendable {
    private let lock = NSLock()
    private var _observedCount = 0

    var observedCount: Int { lock.withLock { _observedCount } }

    func observeMouseEvent(_ event: MouseEvent) {
        lock.withLock { _observedCount += 1 }
    }
}

private final class SpyAuxiliaryHyperkey: HyperkeyEventFilter, @unchecked Sendable {
    private let lock = NSLock()
    private var _isHyperHeld = false
    private var _auxiliaryEvents: [AuxiliaryMouseEvent.Kind] = []

    var isHyperHeld: Bool {
        get { lock.withLock { _isHyperHeld } }
        set { lock.withLock { _isHyperHeld = newValue } }
    }
    var auxiliaryEvents: [AuxiliaryMouseEvent.Kind] { lock.withLock { _auxiliaryEvents } }

    func handleKeyEvent(_ event: KeyEvent) -> EventDisposition { .passThrough }
    func observeMouseEvent(_ event: MouseEvent) {}
    func observeAuxiliaryMouseEvent(_ event: AuxiliaryMouseEvent) {
        lock.withLock { _auxiliaryEvents.append(event.kind) }
    }
}

@Test func allMouseEventsReceiveHyperModifiersWithoutTriggeringDragObserver() throws {
    final class MaskBox: @unchecked Sendable {
        private let lock = NSLock()
        private var _mask: CGEventMask = 0
        var mask: CGEventMask {
            get { lock.withLock { _mask } }
            set { lock.withLock { _mask = newValue } }
        }
    }
    let maskBox = MaskBox()

    let factory: EventTapFactory = { mask, _, _ in
        maskBox.mask = mask
        var ctx = CFRunLoopSourceContext()
        let source = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &ctx)!
        return EventTapHandle(runLoopSource: source, enableHandler: { _ in }, invalidateHandler: {})
    }

    let pipeline = EventPipeline()
    let hyperkey = SpyAuxiliaryHyperkey()
    let dragCounter = SpyDragCounter()
    pipeline.hyperkeyFilter = hyperkey
    pipeline.dragObserver = dragCounter

    let controller = EventTapController(pipeline: pipeline, tapFactory: factory)
    #expect(controller.start() == true)
    defer { controller.stop() }

    let expectedTypes: [CGEventType] = [
        .leftMouseDown, .leftMouseDragged, .leftMouseUp,
        .rightMouseDown, .rightMouseDragged, .rightMouseUp,
        .otherMouseDown, .otherMouseDragged, .otherMouseUp,
        .mouseMoved, .scrollWheel
    ]
    for eventType in expectedTypes {
        let bit: CGEventMask = 1 << eventType.rawValue
        #expect((maskBox.mask & bit) != 0)
    }

    // Auxiliary mouse events inject Hyper when held without hitting dragObserver.
    hyperkey.isHyperHeld = true
    let auxTypes: [CGEventType] = [
        .rightMouseDown, .rightMouseDragged, .rightMouseUp,
        .otherMouseDown, .otherMouseDragged, .otherMouseUp,
        .mouseMoved, .scrollWheel
    ]
    for eventType in auxTypes {
        let cgEvent = try #require(CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: .zero, mouseButton: .left))
        cgEvent.flags = []
        _ = controller.handleForTesting(type: eventType, cgEvent: cgEvent)
        #expect(ModifierFlags(cgEventFlags: cgEvent.flags) == .hyper)
    }
    #expect(dragCounter.observedCount == 0)
    #expect(hyperkey.auxiliaryEvents.count == auxTypes.count)

    // When Hyper is not held, auxiliary mouse events pass through unmodified.
    hyperkey.isHyperHeld = false
    let scrollEvent = try #require(CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: .zero, mouseButton: .left))
    scrollEvent.flags = [.maskShift]
    _ = controller.handleForTesting(type: .scrollWheel, cgEvent: scrollEvent)
    #expect(ModifierFlags(cgEventFlags: scrollEvent.flags) == .shift)
}
