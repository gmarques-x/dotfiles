import CoreGraphics
import Foundation
import Testing
@testable import CoreConfig
@testable import CoreEventEngine
@testable import CoreHyperkey

@Test func holdCapsLockInjectsHyperModifiersAndCancelsQuickTap() {
    let sm = HyperkeyStateMachine(config: HyperkeyConfig(enabled: true, quickTapAction: .escape, quickTapThresholdMs: 200))
    let f18Down = KeyEvent(kind: .keyDown, keyCode: HIDKeyMappingDiff.f18KeyCode, modifiers: [], isAutoRepeat: false, timestampNs: 1_000_000_000, userData: 0)
    let keyDown = KeyEvent(kind: .keyDown, keyCode: 17, modifiers: [], isAutoRepeat: false, timestampNs: 1_050_000_000, userData: 0)
    let f18Up = KeyEvent(kind: .keyUp, keyCode: HIDKeyMappingDiff.f18KeyCode, modifiers: [], isAutoRepeat: false, timestampNs: 1_100_000_000, userData: 0)

    #expect(sm.processKeyEvent(f18Down) == HyperkeyOutput(disposition: .consume, quickTapToEmit: nil))
    #expect(sm.isHyperHeld == true)
    #expect(sm.processKeyEvent(keyDown) == HyperkeyOutput(disposition: .replaceModifiers(.hyper), quickTapToEmit: nil))
    #expect(sm.processKeyEvent(f18Up) == HyperkeyOutput(disposition: .consume, quickTapToEmit: nil))
    #expect(sm.isHyperHeld == false)
}

@Test func quickTapWithinThresholdEmitsConfiguredAction() {
    let sm = HyperkeyStateMachine(config: HyperkeyConfig(enabled: true, quickTapAction: .escape, quickTapThresholdMs: 200))
    let down = KeyEvent(kind: .keyDown, keyCode: HIDKeyMappingDiff.f18KeyCode, modifiers: [], isAutoRepeat: false, timestampNs: 1_000_000_000, userData: 0)
    let up = KeyEvent(kind: .keyUp, keyCode: HIDKeyMappingDiff.f18KeyCode, modifiers: [], isAutoRepeat: false, timestampNs: 1_120_000_000, userData: 0)

    _ = sm.processKeyEvent(down)
    #expect(sm.processKeyEvent(up) == HyperkeyOutput(disposition: .consume, quickTapToEmit: .escape))
}

@Test func longHoldWithoutOtherKeyDoesNotEmitQuickTap() {
    let sm = HyperkeyStateMachine(config: HyperkeyConfig(enabled: true, quickTapAction: .escape, quickTapThresholdMs: 200))
    let down = KeyEvent(kind: .keyDown, keyCode: HIDKeyMappingDiff.f18KeyCode, modifiers: [], isAutoRepeat: false, timestampNs: 1_000_000_000, userData: 0)
    let up = KeyEvent(kind: .keyUp, keyCode: HIDKeyMappingDiff.f18KeyCode, modifiers: [], isAutoRepeat: false, timestampNs: 1_350_000_000, userData: 0)

    _ = sm.processKeyEvent(down)
    #expect(sm.processKeyEvent(up) == HyperkeyOutput(disposition: .consume, quickTapToEmit: nil))
}

@Test func mouseClickDuringShortHoldCancelsQuickTapAndDisableClearsHeldState() {
    let sm = HyperkeyStateMachine(config: HyperkeyConfig(enabled: true, quickTapAction: .escape, quickTapThresholdMs: 200))
    let down = KeyEvent(kind: .keyDown, keyCode: HIDKeyMappingDiff.f18KeyCode, modifiers: [], isAutoRepeat: false, timestampNs: 1_000_000_000, userData: 0)
    let click = MouseEvent(kind: .leftMouseDown, location: .zero, modifiers: [], userData: 0)
    let up = KeyEvent(kind: .keyUp, keyCode: HIDKeyMappingDiff.f18KeyCode, modifiers: [], isAutoRepeat: false, timestampNs: 1_080_000_000, userData: 0)

    _ = sm.processKeyEvent(down)
    sm.observeMouseEvent(click)
    #expect(sm.processKeyEvent(up) == HyperkeyOutput(disposition: .consume, quickTapToEmit: nil))

    // Disabling mid-hold clears stuck held state
    _ = sm.processKeyEvent(down)
    #expect(sm.isHyperHeld == true)
    sm.updateConfig(HyperkeyConfig(enabled: false, quickTapAction: .escape, quickTapThresholdMs: 200))
    #expect(sm.isHyperHeld == false)
}

@Test func hidMappingDiffPreservesUnrelatedUserMappings() {
    let existing = [HIDKeyMappingEntry(src: 0x700000035, dst: 0x700000064)]
    let added = HIDKeyMappingDiff.addingCapsLockToF18(to: existing)
    #expect(added.count == 2)
    #expect(added.contains(HIDKeyMappingEntry(src: HIDKeyMappingDiff.capsLockUsage, dst: HIDKeyMappingDiff.f18Usage)))

    let removed = HIDKeyMappingDiff.removingCapsLockToF18(from: added)
    #expect(removed == existing)
}

private final class FakeHIDMappingBackend: HIDKeyMappingBackend, @unchecked Sendable {
    var perDeviceMappings: [UInt64: [HIDKeyMappingEntry]]
    var enableCount = 0
    var restoreCount = 0

    init(perDeviceMappings: [UInt64: [HIDKeyMappingEntry]]) {
        self.perDeviceMappings = perDeviceMappings
    }

    func enableCapsLockRemap() -> [DeviceKeyMappingSnapshot]? {
        enableCount += 1
        let snapshots = perDeviceMappings.map { DeviceKeyMappingSnapshot(registryID: $0.key, mappings: $0.value) }
        for key in perDeviceMappings.keys {
            perDeviceMappings[key] = HIDKeyMappingDiff.addingCapsLockToF18(to: perDeviceMappings[key] ?? [])
        }
        return snapshots
    }

    func restoreMappings(_ snapshots: [DeviceKeyMappingSnapshot]) {
        restoreCount += 1
        for snap in snapshots {
            perDeviceMappings[snap.registryID] = snap.mappings
        }
    }
}

@Test func hyperkeyGatingRequiresActiveEventTapAndPreservesPerDeviceMappings() {
    let kbd1Custom = [HIDKeyMappingEntry(src: 0x700000035, dst: 0x700000064)]
    let kbd2Custom: [HIDKeyMappingEntry] = []
    let backend = FakeHIDMappingBackend(perDeviceMappings: [101: kbd1Custom, 202: kbd2Custom])
    let controller = HyperkeyController(config: HyperkeyConfig(enabled: true), backend: backend)

    // Starting before event tap is active must NOT remap physical Caps Lock
    controller.start()
    #expect(backend.enableCount == 0)
    #expect(backend.perDeviceMappings[101] == kbd1Custom)

    // Activating event tap enables remap across both keyboards
    controller.setEventTapActive(true)
    #expect(backend.enableCount == 1)
    #expect(backend.perDeviceMappings[101]?.count == 2)
    #expect(backend.perDeviceMappings[202]?.count == 1)

    // Revoking / stopping event tap immediately restores each keyboard's original mappings
    controller.setEventTapActive(false)
    #expect(backend.restoreCount == 1)
    #expect(backend.perDeviceMappings[101] == kbd1Custom)
    #expect(backend.perDeviceMappings[202] == kbd2Custom)
}

private final class ControllableHIDBackend: HIDKeyMappingBackend, @unchecked Sendable {
    private let lock = NSLock()
    var perDeviceMappings: [UInt64: [HIDKeyMappingEntry]]
    var enableCount = 0
    var reapplyCount = 0
    var restoreCount = 0
    var lastRestoredSnapshots: [DeviceKeyMappingSnapshot] = []
    private var monitorCallback: (@Sendable () -> Void)?

    init(perDeviceMappings: [UInt64: [HIDKeyMappingEntry]]) {
        self.perDeviceMappings = perDeviceMappings
    }

    func enableCapsLockRemap() -> [DeviceKeyMappingSnapshot]? {
        lock.withLock {
            enableCount += 1
            guard !perDeviceMappings.isEmpty else { return nil }
            let snapshots = perDeviceMappings.keys.sorted().map { key in
                DeviceKeyMappingSnapshot(
                    registryID: key,
                    mappings: HIDKeyMappingDiff.removingCapsLockToF18(from: perDeviceMappings[key] ?? [])
                )
            }
            for key in perDeviceMappings.keys {
                let prior = HIDKeyMappingDiff.removingCapsLockToF18(from: perDeviceMappings[key] ?? [])
                perDeviceMappings[key] = HIDKeyMappingDiff.addingCapsLockToF18(to: prior)
            }
            return snapshots
        }
    }

    func reapplyCapsLockRemap(existingSnapshots: [DeviceKeyMappingSnapshot]) -> [DeviceKeyMappingSnapshot]? {
        lock.withLock {
            reapplyCount += 1
            guard !perDeviceMappings.isEmpty else { return nil }
            var merged = Dictionary(existingSnapshots.map { ($0.registryID, $0.mappings) }, uniquingKeysWith: { first, _ in first })
            for key in perDeviceMappings.keys {
                let current = perDeviceMappings[key] ?? []
                let prior = merged[key] ?? HIDKeyMappingDiff.removingCapsLockToF18(from: current)
                merged[key] = prior
                perDeviceMappings[key] = HIDKeyMappingDiff.addingCapsLockToF18(to: prior)
            }
            return merged.keys.sorted().map { DeviceKeyMappingSnapshot(registryID: $0, mappings: merged[$0] ?? []) }
        }
    }

    func restoreMappings(_ snapshots: [DeviceKeyMappingSnapshot]) {
        lock.withLock {
            restoreCount += 1
            lastRestoredSnapshots = snapshots
            for snap in snapshots {
                perDeviceMappings[snap.registryID] = snap.mappings
            }
        }
    }

    func startKeyboardMonitoring(onChange: @escaping @Sendable () -> Void) {
        lock.withLock { monitorCallback = onChange }
    }

    func stopKeyboardMonitoring() {
        lock.withLock { monitorCallback = nil }
    }

    func simulateHotPlug(registryID: UInt64, initialMappings: [HIDKeyMappingEntry]) {
        let cb: (@Sendable () -> Void)? = lock.withLock {
            perDeviceMappings[registryID] = initialMappings
            return monitorCallback
        }
        cb?()
    }

    func simulateWakeReset(registryID: UInt64, resetMappings: [HIDKeyMappingEntry]) {
        lock.withLock {
            perDeviceMappings[registryID] = resetMappings
        }
    }
}

private final class FakeGuardHandle: HIDGuardProcessHandle, @unchecked Sendable {
    private let lock = NSLock()
    private var _isRunning = true
    private var _cleanShutdownCount = 0
    private var _pushedSnapshots: [[DeviceKeyMappingSnapshot]] = []
    private let onUnexpectedExit: @Sendable () -> Void

    var isRunning: Bool { lock.withLock { _isRunning } }
    var cleanShutdownCount: Int { lock.withLock { _cleanShutdownCount } }
    var pushedSnapshots: [[DeviceKeyMappingSnapshot]] { lock.withLock { _pushedSnapshots } }

    init(onUnexpectedExit: @escaping @Sendable () -> Void) {
        self.onUnexpectedExit = onUnexpectedExit
    }

    func updateSnapshots(_ snapshots: [DeviceKeyMappingSnapshot]) {
        lock.withLock { _pushedSnapshots.append(snapshots) }
    }

    func shutdownCleanly() {
        lock.withLock {
            _isRunning = false
            _cleanShutdownCount += 1
        }
    }

    func simulateCrash() {
        lock.withLock { _isRunning = false }
        onUnexpectedExit()
    }
}

private final class FakeGuardLauncher: HIDGuardLaunching, @unchecked Sendable {
    private let lock = NSLock()
    var available: Bool
    var failLaunch: Bool
    var launchCount = 0
    var lastHandle: FakeGuardHandle?

    init(available: Bool = true, failLaunch: Bool = false) {
        self.available = available
        self.failLaunch = failLaunch
    }

    func canLaunch(executableURL: URL) -> Bool {
        lock.withLock { available }
    }

    func launch(
        executableURL: URL,
        originalSnapshots: [DeviceKeyMappingSnapshot],
        onUnexpectedExit: @escaping @Sendable () -> Void
    ) -> (any HIDGuardProcessHandle)? {
        lock.withLock {
            launchCount += 1
            guard available, !failLaunch else { return nil }
            let handle = FakeGuardHandle(onUnexpectedExit: onUnexpectedExit)
            lastHandle = handle
            return handle
        }
    }
}

@Test func stuckHyperStateResetsCleanlyOnTransientReset() {
    let backend = ControllableHIDBackend(perDeviceMappings: [101: []])
    let controller = HyperkeyController(
        config: HyperkeyConfig(enabled: true, quickTapAction: .escape, quickTapThresholdMs: 200),
        backend: backend
    )
    let f18Down = KeyEvent(kind: .keyDown, keyCode: HIDKeyMappingDiff.f18KeyCode, modifiers: [], isAutoRepeat: false, timestampNs: 1_000_000_000, userData: 0)
    let letterA = KeyEvent(kind: .keyDown, keyCode: 0, modifiers: [], isAutoRepeat: false, timestampNs: 1_050_000_000, userData: 0)

    #expect(controller.handleKeyEvent(f18Down) == .consume)
    #expect(controller.isHyperHeld == true)
    #expect(controller.handleKeyEvent(letterA) == .replaceModifiers(.hyper))

    // Tap-disable transient reset unwedges stuck F18 hold immediately.
    controller.resetTransientState()
    #expect(controller.isHyperHeld == false)
    #expect(controller.handleKeyEvent(letterA) == .passThrough)
}

@Test func liveGuardGatingRefusesRemapWhenMissingAndRollsBackOnSpawnFailureOrCrash() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("corehyperkey-guard-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let snapshotStore = FileHIDSnapshotStore(url: tempDir.appendingPathComponent("hid-snapshot.json"))
    let fakeGuardURL = tempDir.appendingPathComponent("CoreHIDGuard")

    // 1. Missing guard helper (e.g., swift run outside .app) refuses remap completely.
    let kbd1 = [HIDKeyMappingEntry(src: 0x700000035, dst: 0x700000064)]
    let backend1 = ControllableHIDBackend(perDeviceMappings: [101: kbd1])
    let missingLauncher = FakeGuardLauncher(available: false)
    let controller1 = HyperkeyController(
        config: HyperkeyConfig(enabled: true),
        guardExecutableURL: fakeGuardURL,
        backend: backend1,
        guardLauncher: missingLauncher,
        snapshotStore: snapshotStore,
        requireLiveGuard: true
    )
    controller1.start()
    controller1.setEventTapActive(true)
    #expect(backend1.enableCount == 0)
    #expect(controller1.isRemapActive == false)
    #expect(backend1.perDeviceMappings[101] == kbd1)
    #expect(snapshotStore.load() == nil)

    // 2. Guard present on disk but fails to spawn -> rolls back remap immediately.
    let backend2 = ControllableHIDBackend(perDeviceMappings: [101: kbd1])
    let failingLauncher = FakeGuardLauncher(available: true, failLaunch: true)
    let controller2 = HyperkeyController(
        config: HyperkeyConfig(enabled: true),
        guardExecutableURL: fakeGuardURL,
        backend: backend2,
        guardLauncher: failingLauncher,
        snapshotStore: snapshotStore,
        requireLiveGuard: true
    )
    controller2.start()
    controller2.setEventTapActive(true)
    #expect(backend2.enableCount == 1)
    #expect(backend2.restoreCount == 1)
    #expect(controller2.isRemapActive == false)
    #expect(backend2.perDeviceMappings[101] == kbd1)
    #expect(snapshotStore.load() == nil)

    // 3. Guard launches, then dies unexpectedly -> restores keyboard and clears remap.
    let backend3 = ControllableHIDBackend(perDeviceMappings: [101: kbd1])
    let liveLauncher = FakeGuardLauncher(available: true, failLaunch: false)
    let controller3 = HyperkeyController(
        config: HyperkeyConfig(enabled: true),
        guardExecutableURL: fakeGuardURL,
        backend: backend3,
        guardLauncher: liveLauncher,
        snapshotStore: snapshotStore,
        requireLiveGuard: true
    )
    controller3.start()
    controller3.setEventTapActive(true)
    #expect(controller3.isRemapActive == true)
    #expect(snapshotStore.load()?.count == 1)

    let guardHandle = try #require(liveLauncher.lastHandle)
    guardHandle.simulateCrash()

    // Wait briefly for the async unexpected-exit recovery dispatch.
    let deadline = Date().addingTimeInterval(2.0)
    while controller3.isRemapActive && Date() < deadline {
        Thread.sleep(forTimeInterval: 0.01)
    }
    #expect(controller3.isRemapActive == false)
    #expect(backend3.restoreCount == 1)
    #expect(backend3.perDeviceMappings[101] == kbd1)
    #expect(snapshotStore.load() == nil)
}

@Test func persistedSnapshotRestoresStaleCrashStateOnNextLaunch() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("corehyperkey-snap-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let snapshotStore = FileHIDSnapshotStore(url: tempDir.appendingPathComponent("hid-snapshot.json"))

    let original = [HIDKeyMappingEntry(src: 0x700000035, dst: 0x700000064)]
    try snapshotStore.save([DeviceKeyMappingSnapshot(registryID: 101, mappings: original)])

    // Simulate Caps Lock left remapped to F18 after a hard crash.
    let stuck = HIDKeyMappingDiff.addingCapsLockToF18(to: original)
    let backend = ControllableHIDBackend(perDeviceMappings: [101: stuck])
    let controller = HyperkeyController(
        config: HyperkeyConfig(enabled: false),
        backend: backend,
        snapshotStore: snapshotStore
    )

    controller.start()
    #expect(backend.restoreCount == 1)
    #expect(backend.perDeviceMappings[101] == original)
    #expect(snapshotStore.load() == nil)
}

@Test func hotPlugAndWakeReconcileRemapAndPushUpdatedSnapshotsToGuard() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("corehyperkey-hotplug-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let snapshotStore = FileHIDSnapshotStore(url: tempDir.appendingPathComponent("hid-snapshot.json"))
    let fakeGuardURL = tempDir.appendingPathComponent("CoreHIDGuard")

    let kbd1Original = [HIDKeyMappingEntry(src: 0x700000035, dst: 0x700000064)]
    let kbd2Original = [HIDKeyMappingEntry(src: 0x7000000E3, dst: 0x7000000E2)]
    let backend = ControllableHIDBackend(perDeviceMappings: [101: kbd1Original])
    let launcher = FakeGuardLauncher(available: true, failLaunch: false)

    let controller = HyperkeyController(
        config: HyperkeyConfig(enabled: true),
        guardExecutableURL: fakeGuardURL,
        backend: backend,
        guardLauncher: launcher,
        snapshotStore: snapshotStore,
        requireLiveGuard: true
    )

    controller.start()
    controller.setEventTapActive(true)
    #expect(controller.isRemapActive == true)
    let guardHandle = try #require(launcher.lastHandle)

    // Hot-plug a second keyboard: remap is applied to 202 and merged snapshot is pushed to guard + store.
    backend.simulateHotPlug(registryID: 202, initialMappings: kbd2Original)
    #expect(backend.reapplyCount == 1)
    #expect(backend.perDeviceMappings[202]?.contains(HIDKeyMappingEntry(src: HIDKeyMappingDiff.capsLockUsage, dst: HIDKeyMappingDiff.f18Usage)) == true)
    #expect(guardHandle.pushedSnapshots.last?.map(\.registryID) == [101, 202])
    #expect(snapshotStore.load()?.map(\.registryID) == [101, 202])

    // Simulate sleep/wake dropping HID remap on keyboard 101 while F18 was held.
    let f18Down = KeyEvent(kind: .keyDown, keyCode: HIDKeyMappingDiff.f18KeyCode, modifiers: [], isAutoRepeat: false, timestampNs: 1, userData: 0)
    _ = controller.handleKeyEvent(f18Down)
    #expect(controller.isHyperHeld == true)
    backend.simulateWakeReset(registryID: 101, resetMappings: kbd1Original)

    controller.reconcileRemapAfterWake()
    #expect(controller.isHyperHeld == false)
    #expect(backend.reapplyCount == 2)
    #expect(backend.perDeviceMappings[101]?.contains(HIDKeyMappingEntry(src: HIDKeyMappingDiff.capsLockUsage, dst: HIDKeyMappingDiff.f18Usage)) == true)

    // Clean stop restores both keyboards' original mappings and sends CLEAN to guard.
    controller.stop()
    #expect(guardHandle.cleanShutdownCount == 1)
    #expect(backend.perDeviceMappings[101] == kbd1Original)
    #expect(backend.perDeviceMappings[202] == kbd2Original)
    #expect(snapshotStore.load() == nil)
}

private final class CapsLockTrackingBackend: HIDKeyMappingBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var _clearCapsLockCount = 0

    var clearCapsLockCount: Int { lock.withLock { _clearCapsLockCount } }

    func enableCapsLockRemap() -> [DeviceKeyMappingSnapshot]? {
        [DeviceKeyMappingSnapshot(registryID: 101, mappings: [])]
    }

    func restoreMappings(_ snapshots: [DeviceKeyMappingSnapshot]) {}

    func clearCapsLockState() {
        lock.withLock { _clearCapsLockCount += 1 }
    }
}

@Test func activationClearsCapsLockLockStateAndRefusalDoesNot() {
    let fakeGuardURL = FileManager.default.temporaryDirectory.appendingPathComponent("missing-guard-\(UUID().uuidString)")

    // When guard is unavailable, remap is refused and Caps Lock lock state is not touched.
    let refusedBackend = CapsLockTrackingBackend()
    let refusedController = HyperkeyController(
        config: HyperkeyConfig(enabled: true),
        guardExecutableURL: fakeGuardURL,
        backend: refusedBackend,
        guardLauncher: FakeGuardLauncher(available: false),
        requireLiveGuard: true
    )
    refusedController.start()
    refusedController.setEventTapActive(true)
    #expect(refusedBackend.clearCapsLockCount == 0)

    // When activation succeeds, Caps Lock lock state is cleared immediately.
    let activeBackend = CapsLockTrackingBackend()
    let activeController = HyperkeyController(
        config: HyperkeyConfig(enabled: true),
        guardExecutableURL: fakeGuardURL,
        backend: activeBackend,
        guardLauncher: FakeGuardLauncher(available: true, failLaunch: false),
        requireLiveGuard: true
    )
    activeController.start()
    activeController.setEventTapActive(true)
    #expect(activeBackend.clearCapsLockCount == 1)
    activeController.stop()
}

@Test func explicitResetAndRightOrMiddleClickBehavior() {
    let sm = HyperkeyStateMachine(config: HyperkeyConfig(enabled: true, quickTapAction: .escape, quickTapThresholdMs: 200))
    let f18Down = KeyEvent(kind: .keyDown, keyCode: HIDKeyMappingDiff.f18KeyCode, modifiers: [], isAutoRepeat: false, timestampNs: 1_000_000_000, userData: 0)
    let f18Up = KeyEvent(kind: .keyUp, keyCode: HIDKeyMappingDiff.f18KeyCode, modifiers: [], isAutoRepeat: false, timestampNs: 1_050_000_000, userData: 0)

    // Explicit reset clears held state without disabling future F18 presses.
    _ = sm.processKeyEvent(f18Down)
    #expect(sm.isHyperHeld == true)
    sm.reset()
    #expect(sm.isHyperHeld == false)
    _ = sm.processKeyEvent(f18Down)
    #expect(sm.isHyperHeld == true)

    // Right-click during short hold cancels quick-tap.
    sm.observeAuxiliaryMouseEvent(AuxiliaryMouseEvent(kind: .rightMouseDown, location: .zero, modifiers: [], userData: 0))
    #expect(sm.processKeyEvent(f18Up) == HyperkeyOutput(disposition: .consume, quickTapToEmit: nil))

    // Mouse movement alone during short hold does NOT cancel quick-tap.
    _ = sm.processKeyEvent(f18Down)
    sm.observeAuxiliaryMouseEvent(AuxiliaryMouseEvent(kind: .mouseMoved, location: .zero, modifiers: [], userData: 0))
    #expect(sm.processKeyEvent(f18Up) == HyperkeyOutput(disposition: .consume, quickTapToEmit: .escape))

    // Other (middle) mouse button down cancels quick-tap.
    _ = sm.processKeyEvent(f18Down)
    sm.observeAuxiliaryMouseEvent(AuxiliaryMouseEvent(kind: .otherMouseDown, location: .zero, modifiers: [], userData: 0))
    #expect(sm.processKeyEvent(f18Up) == HyperkeyOutput(disposition: .consume, quickTapToEmit: nil))
}

@Test func stableFallbackRegistryIDIsDeterministicAndTagged() {
    let kbdA = [
        "VendorID": "1452",
        "ProductID": "834",
        "LocationID": "336592896",
        "Transport": "USB",
        "Product": "Apple Internal Keyboard"
    ]
    let kbdB = [
        "VendorID": "1240",
        "ProductID": "61210",
        "LocationID": "16777216",
        "Transport": "Bluetooth",
        "Product": "External Mechanical"
    ]

    let idA1 = HIDKeyMapper.stableFallbackRegistryID(properties: kbdA)
    let idA2 = HIDKeyMapper.stableFallbackRegistryID(properties: kbdA)
    let idB = HIDKeyMapper.stableFallbackRegistryID(properties: kbdB)

    #expect(idA1 == idA2)
    #expect(idA1 != idB)
    #expect((idA1 & 0x8000_0000_0000_0000) != 0)
    #expect((idB & 0x8000_0000_0000_0000) != 0)
}

@Test func spawnedGuardGetsOwnProcessGroupAndDetectsCleanShutdownVsCrash() throws {
    let launcher = LiveHIDGuardLauncher()
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("corehidguard-spawn-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let pgidFile = tempDir.appendingPathComponent("pgid.txt")
    final class FlagBox: @unchecked Sendable {
        private let lock = NSLock()
        private var _value = false
        var value: Bool {
            get { lock.withLock { _value } }
            set { lock.withLock { _value = newValue } }
        }
    }

    // 1. Spawn in own process group, verify pgid == child pid != parent pgid, then CLEAN shutdown.
    let unexpectedClean = FlagBox()
    let cleanScript = "ps -o pgid= -p $$ > \"\(pgidFile.path)\"; while IFS= read -r line; do [ \"$line\" = \"CLEAN\" ] && exit 0; done"
    let spawnedClean = launcher.spawnGuard(
        executablePath: "/bin/sh",
        arguments: ["/bin/sh", "-c", cleanScript],
        onUnexpectedExit: { unexpectedClean.value = true }
    )
    let cleanHandle = try #require(spawnedClean)

    let pgidDeadline = Date().addingTimeInterval(2.0)
    while !FileManager.default.fileExists(atPath: pgidFile.path) && Date() < pgidDeadline {
        Thread.sleep(forTimeInterval: 0.01)
    }
    let pgidString = try String(contentsOf: pgidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    let childPGID = try #require(Int32(pgidString))
    let parentPGID = getpgrp()

    #expect(childPGID == cleanHandle.pid)
    #expect(childPGID != parentPGID)

    cleanHandle.shutdownCleanly()
    #expect(cleanHandle.isRunning == false)
    #expect(unexpectedClean.value == false)

    // 2. Unexpected SIGKILL triggers onUnexpectedExit callback promptly.
    let crashSemaphore = DispatchSemaphore(value: 0)
    let spawnedCrash = launcher.spawnGuard(
        executablePath: "/bin/sh",
        arguments: ["/bin/sh", "-c", "sleep 30"],
        onUnexpectedExit: { crashSemaphore.signal() }
    )
    let crashHandle = try #require(spawnedCrash)
    kill(crashHandle.pid, SIGKILL)
    let waitResult = crashSemaphore.wait(timeout: .now() + .seconds(2))
    #expect(waitResult == .success)
    #expect(crashHandle.isRunning == false)
}

@Test func hidKeyMapperStartAndStopKeyboardMonitoringDoesNotCrash() {
    let mapper = HIDKeyMapper()
    mapper.startKeyboardMonitoring(onChange: {})
    mapper.stopKeyboardMonitoring()
}
