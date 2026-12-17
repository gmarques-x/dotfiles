import CoreConfig
import CoreEventEngine
import CoreGraphics
import Darwin
import Foundation
import os

public final class HyperkeyController: HyperkeyEventFilter, @unchecked Sendable {
    private static let logger = Logger(subsystem: "com.dotfiles.core", category: "CoreHyperkey")

    private let remapLock = NSLock()
    private let lock = NSLock()
    private let stateMachine: HyperkeyStateMachine
    private let backend: any HIDKeyMappingBackend
    private let guardExecutableURL: URL?
    private let guardLauncher: any HIDGuardLaunching
    private let snapshotStore: (any HIDSnapshotStoring)?
    private let requireLiveGuard: Bool

    private var config: HyperkeyConfig
    private var isStarted = false
    private var isEventTapActive = false
    private var _isRemapActive = false
    private var originalSnapshots: [DeviceKeyMappingSnapshot] = []
    private var guardHandle: (any HIDGuardProcessHandle)?
    private var guardGeneration: UInt64 = 0
    private var reportedMissingGuard = false
    private var _onStatusMessage: (@Sendable (String) -> Void)?

    public var isHyperHeld: Bool {
        stateMachine.isHyperHeld
    }

    public var isRemapActive: Bool {
        lock.withLock { _isRemapActive }
    }

    public var isGuardAvailable: Bool {
        guard let url = guardExecutableURL else { return false }
        return guardLauncher.canLaunch(executableURL: url)
    }

    public var onStatusMessage: (@Sendable (String) -> Void)? {
        get { lock.withLock { _onStatusMessage } }
        set { lock.withLock { _onStatusMessage = newValue } }
    }

    public init(
        config: HyperkeyConfig,
        guardExecutableURL: URL? = nil,
        backend: any HIDKeyMappingBackend = HIDKeyMapper(),
        guardLauncher: (any HIDGuardLaunching)? = nil,
        snapshotStore: (any HIDSnapshotStoring)? = nil,
        requireLiveGuard: Bool? = nil
    ) {
        self.config = config
        self.stateMachine = HyperkeyStateMachine(config: config)
        self.guardExecutableURL = guardExecutableURL
        self.backend = backend
        self.guardLauncher = guardLauncher ?? LiveHIDGuardLauncher()
        self.requireLiveGuard = requireLiveGuard ?? (guardExecutableURL != nil)
        if let snapshotStore {
            self.snapshotStore = snapshotStore
        } else if backend is HIDKeyMapper {
            self.snapshotStore = FileHIDSnapshotStore()
        } else {
            self.snapshotStore = nil
        }
    }

    deinit {
        stop()
    }

    public func start() {
        remapLock.withLock {
            if let stale = snapshotStore?.load() {
                Self.logger.warning("Restoring persisted HID key mapping snapshot from a previous unclean exit")
                backend.restoreMappings(stale)
                snapshotStore?.clear()
            }
            lock.withLock {
                isStarted = true
            }
        }
        backend.startKeyboardMonitoring { [weak self] in
            self?.handleKeyboardTopologyChanged()
        }
        reconcileRemapState()
    }

    public func stop() {
        lock.withLock {
            isStarted = false
            isEventTapActive = false
        }
        backend.stopKeyboardMonitoring()
        stateMachine.reset()
        deactivateRemap()
    }

    /// Gates HID Caps Lock remapping on an active CGEventTap so Caps Lock is never remapped to dead F18 without tap interception.
    public func setEventTapActive(_ active: Bool) {
        lock.withLock {
            isEventTapActive = active
        }
        if !active {
            stateMachine.reset()
        }
        reconcileRemapState()
    }

    public func updateConfig(_ newConfig: HyperkeyConfig) {
        lock.withLock {
            config = newConfig
        }
        stateMachine.updateConfig(newConfig)
        reconcileRemapState()
    }

    public func resetTransientState() {
        stateMachine.reset()
    }

    public func reconcileModifiers(_ liveModifiers: ModifierFlags) {
        // Hyper modifiers are injected per-event from F18 hold state, not tracked in OS flagsState.
        // Transient held state is already cleared via resetTransientState() on tap-disable.
    }

    /// Re-applies the HID Caps Lock remap after system wake (and clears any stale held modifier state).
    public func reconcileRemapAfterWake() {
        Self.logger.info("Reconciling Hyperkey HID remap after system wake")
        stateMachine.reset()
        reapplyOrActivateRemap()
    }

    public func handleKeyEvent(_ event: KeyEvent) -> EventDisposition {
        let output = stateMachine.processKeyEvent(event)
        if let quickTap = output.quickTapToEmit {
            emitQuickTap(quickTap)
        }
        return output.disposition
    }

    public func observeMouseEvent(_ event: MouseEvent) {
        stateMachine.observeMouseEvent(event)
    }

    public func observeAuxiliaryMouseEvent(_ event: AuxiliaryMouseEvent) {
        stateMachine.observeAuxiliaryMouseEvent(event)
    }

    // MARK: - HID Remap + Guard Lifecycle

    private func handleKeyboardTopologyChanged() {
        Self.logger.info("Keyboard topology changed; reconciling Hyperkey HID remap")
        reapplyOrActivateRemap()
    }

    private func reconcileRemapState() {
        let shouldBeActive = lock.withLock { isStarted && isEventTapActive && config.enabled }
        if shouldBeActive {
            activateRemap()
        } else {
            deactivateRemap()
        }
    }

    private func reapplyOrActivateRemap() {
        remapLock.lock()
        defer { remapLock.unlock() }

        let (shouldBeActive, active, existing, handle) = lock.withLock {
            (isStarted && isEventTapActive && config.enabled, _isRemapActive, originalSnapshots, guardHandle)
        }
        guard shouldBeActive else { return }

        if !active {
            activateRemapLocked()
            return
        }

        if requireLiveGuard, let handle, !handle.isRunning {
            Self.logger.warning("CoreHIDGuard is no longer running during reconciliation; resetting remap before re-activating")
            deactivateRemapLocked()
            activateRemapLocked()
            return
        }

        guard let merged = backend.reapplyCapsLockRemap(existingSnapshots: existing) else {
            Self.logger.warning("Failed to re-apply Caps Lock HID remap during reconciliation")
            return
        }

        persistSnapshot(merged)
        lock.withLock {
            originalSnapshots = merged
        }
        handle?.updateSnapshots(merged)
    }

    private func activateRemap() {
        remapLock.lock()
        defer { remapLock.unlock() }
        activateRemapLocked()
    }

    private func activateRemapLocked() {
        let (shouldBeActive, alreadyActive) = lock.withLock {
            (isStarted && isEventTapActive && config.enabled, _isRemapActive)
        }
        guard shouldBeActive, !alreadyActive else { return }

        if requireLiveGuard {
            guard let url = guardExecutableURL, guardLauncher.canLaunch(executableURL: url) else {
                let pathDesc = guardExecutableURL?.path ?? "<nil>"
                Self.logger.error("Refusing to remap Caps Lock: CoreHIDGuard unavailable at \(pathDesc, privacy: .public)")
                notifyMissingGuardOnce("Hyperkey disabled: crash-recovery helper (CoreHIDGuard) is missing.")
                return
            }
        }

        guard let prior = backend.enableCapsLockRemap() else {
            Self.logger.warning("HID backend could not apply Caps Lock remap (no keyboards or IOKit failure)")
            return
        }

        persistSnapshot(prior)

        let generation: UInt64 = lock.withLock {
            guardGeneration &+= 1
            return guardGeneration
        }

        var launchedHandle: (any HIDGuardProcessHandle)?
        if let url = guardExecutableURL {
            launchedHandle = guardLauncher.launch(executableURL: url, originalSnapshots: prior) { [weak self] in
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    self?.handleGuardUnexpectedExit(generation: generation)
                }
            }
        }

        if requireLiveGuard && launchedHandle == nil {
            Self.logger.error("CoreHIDGuard failed to start; rolling back Caps Lock remap immediately")
            backend.restoreMappings(prior)
            snapshotStore?.clear()
            notifyMissingGuardOnce("Hyperkey disabled: could not start crash-recovery helper (CoreHIDGuard).")
            return
        }

        // Clear any active Caps Lock hardware lock state so the user is not stuck in ALL CAPS once Caps Lock maps to F18.
        backend.clearCapsLockState()

        lock.withLock {
            originalSnapshots = prior
            _isRemapActive = true
            guardHandle = launchedHandle
            reportedMissingGuard = false
        }
        Self.logger.info("Activated Caps Lock -> F18 HID remap across \(prior.count) keyboard(s)")
    }

    private func handleGuardUnexpectedExit(generation: UInt64) {
        remapLock.lock()
        defer { remapLock.unlock() }

        let (matches, wasActive, prior) = lock.withLock { () -> (Bool, Bool, [DeviceKeyMappingSnapshot]) in
            guard guardGeneration == generation, _isRemapActive else {
                return (false, false, [])
            }
            let snaps = originalSnapshots
            _isRemapActive = false
            originalSnapshots = []
            guardHandle = nil
            return (true, true, snaps)
        }

        guard matches, wasActive else { return }

        Self.logger.warning("CoreHIDGuard exited unexpectedly while Hyperkey remap was active; restoring keyboard mappings")
        stateMachine.reset()
        backend.restoreMappings(prior)
        snapshotStore?.clear()
        onStatusMessage?("Hyperkey paused: crash-recovery helper (CoreHIDGuard) exited unexpectedly.")
    }

    private func deactivateRemap() {
        remapLock.lock()
        defer { remapLock.unlock() }
        deactivateRemapLocked()
    }

    private func deactivateRemapLocked() {
        let (wasActive, prior, handle) = lock.withLock { () -> (Bool, [DeviceKeyMappingSnapshot], (any HIDGuardProcessHandle)?) in
            let active = _isRemapActive
            let snaps = originalSnapshots
            let currentHandle = guardHandle
            _isRemapActive = false
            originalSnapshots = []
            guardHandle = nil
            guardGeneration &+= 1
            return (active, snaps, currentHandle)
        }

        if wasActive {
            backend.restoreMappings(prior)
            Self.logger.info("Restored original HID key mappings")
        }

        handle?.shutdownCleanly()
        snapshotStore?.clear()
    }

    private func persistSnapshot(_ snapshots: [DeviceKeyMappingSnapshot]) {
        guard let snapshotStore else { return }
        do {
            try snapshotStore.save(snapshots)
        } catch {
            Self.logger.error("Failed to persist HID mapping snapshot: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func notifyMissingGuardOnce(_ message: String) {
        let shouldNotify = lock.withLock { () -> Bool in
            if reportedMissingGuard { return false }
            reportedMissingGuard = true
            return true
        }
        if shouldNotify {
            onStatusMessage?(message)
        }
    }

    private func emitQuickTap(_ action: QuickTapAction) {
        switch action {
        case .none:
            break
        case .escape:
            DispatchQueue.main.async {
                let source = CGEventSource(stateID: .privateState)
                let down = CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: true)
                let up = CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: false)
                down?.flags = []
                up?.flags = []
                down?.setIntegerValueField(.eventSourceUserData, value: CoreEventConstants.syntheticUserData)
                up?.setIntegerValueField(.eventSourceUserData, value: CoreEventConstants.syntheticUserData)
                down?.post(tap: .cghidEventTap)
                up?.post(tap: .cghidEventTap)
            }
        case .capsLock:
            DispatchQueue.main.async {
                HIDKeyMapper.toggleCapsLockState()
            }
        }
    }
}
