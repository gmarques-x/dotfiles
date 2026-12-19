import AppKit
import ApplicationServices
import CoreConfig
import CoreEventEngine
import DotfilesUI
import Foundation
import os

public protocol SwitcherHUDPresenting: Sendable {
    func present(
        state: SwitcherState,
        config: SwitcherConfig,
        screenRecordingGranted: Bool,
        windowIDs: [UInt32],
        onSelectIndex: @escaping @Sendable (Int) -> Void,
        onCommitIndex: @escaping @Sendable (Int) -> Void,
        onEffectiveColumns: @escaping @Sendable (Int) -> Void
    )
    func update(
        state: SwitcherState,
        resizePanel: Bool,
        onEffectiveColumns: @escaping @Sendable (Int) -> Void
    )
    func hide()
    func updateConfig(_ config: SwitcherConfig)
    func updateScreenRecordingGranted(_ granted: Bool)
    func updateTheme(_ palette: DotfilesThemePalette)
    func warmThumbnail(windowID: UInt32, targetWidth: Int)
    func stop()
}

public extension SwitcherHUDPresenting {
    func updateTheme(_ palette: DotfilesThemePalette) {}
}

private final class LiveSwitcherHUDPresenter: SwitcherHUDPresenting, @unchecked Sendable {
    private let lock = NSLock()
    private var visibilityGeneration: UInt64 = 0

    @MainActor private var thumbnailCache: WindowThumbnailCache?
    @MainActor private var viewModel: SwitcherHUDViewModel?
    @MainActor private var hudPanel: SwitcherHUDPanel?
    @MainActor private var currentTheme: DotfilesThemePalette = .everforestDark

    func present(
        state: SwitcherState,
        config: SwitcherConfig,
        screenRecordingGranted: Bool,
        windowIDs: [UInt32],
        onSelectIndex: @escaping @Sendable (Int) -> Void,
        onCommitIndex: @escaping @Sendable (Int) -> Void,
        onEffectiveColumns: @escaping @Sendable (Int) -> Void
    ) {
        let gen = lock.withLock { () -> UInt64 in
            visibilityGeneration &+= 1
            return visibilityGeneration
        }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard self.lock.withLock({ self.visibilityGeneration == gen }) else { return }
            self.setupUI(
                initialConfig: config,
                screenRecordingGranted: screenRecordingGranted,
                onSelectIndex: onSelectIndex,
                onCommitIndex: onCommitIndex
            )
            self.viewModel?.suppressHoverSelection(at: NSEvent.mouseLocation)
            self.viewModel?.applyKeyboardLayout(KeyboardLayoutResolver.shared.refreshOnMainThread())
            self.viewModel?.config = config
            self.viewModel?.screenRecordingGranted = screenRecordingGranted
            self.viewModel?.state = state
            self.thumbnailCache?.prune(keeping: Set(windowIDs))
            self.thumbnailCache?.refresh(windowIDs: windowIDs, targetWidth: config.thumbnailWidth)
            self.hudPanel?.show()
            let cols = self.viewModel?.effectiveColumnCount ?? config.maxColumns
            onEffectiveColumns(cols)
        }
    }

    func update(
        state: SwitcherState,
        resizePanel: Bool,
        onEffectiveColumns: @escaping @Sendable (Int) -> Void
    ) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.viewModel?.suppressHoverSelection(at: NSEvent.mouseLocation)
            self.viewModel?.state = state
            if !state.isVisible {
                self.hudPanel?.hide()
            } else {
                if resizePanel {
                    self.hudPanel?.resizeToFitIfNeeded()
                    if let cols = self.viewModel?.effectiveColumnCount {
                        onEffectiveColumns(cols)
                    }
                }
                self.hudPanel?.announceSelection(
                    state.selectedItem,
                    index: state.selectedIndex,
                    total: state.items.count
                )
            }
        }
    }

    func hide() {
        lock.withLock { visibilityGeneration &+= 1 }
        DispatchQueue.main.async { [weak self] in
            self?.hudPanel?.hide()
        }
    }

    func updateConfig(_ config: SwitcherConfig) {
        DispatchQueue.main.async { [weak self] in
            self?.viewModel?.config = config
        }
    }

    func updateScreenRecordingGranted(_ granted: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.viewModel?.screenRecordingGranted = granted
        }
    }

    func updateTheme(_ palette: DotfilesThemePalette) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.currentTheme = palette
            self.viewModel?.theme = palette
            self.hudPanel?.updateTheme(palette)
        }
    }

    func warmThumbnail(windowID: UInt32, targetWidth: Int) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let cache = self.thumbnailCache ?? {
                let created = WindowThumbnailCache()
                self.thumbnailCache = created
                return created
            }()
            cache.refreshSingle(windowID: windowID, targetWidth: targetWidth)
        }
    }

    func stop() {
        lock.withLock { visibilityGeneration &+= 1 }
        DispatchQueue.main.async { [weak self] in
            self?.thumbnailCache?.cancelAll()
            self?.hudPanel?.hide()
        }
    }

    @MainActor
    private func setupUI(
        initialConfig: SwitcherConfig,
        screenRecordingGranted: Bool,
        onSelectIndex: @escaping @Sendable (Int) -> Void,
        onCommitIndex: @escaping @Sendable (Int) -> Void
    ) {
        if hudPanel == nil {
            let cache = self.thumbnailCache ?? WindowThumbnailCache()
            let vm = SwitcherHUDViewModel(thumbnailCache: cache)
            vm.config = initialConfig
            vm.screenRecordingGranted = screenRecordingGranted
            vm.theme = currentTheme
            vm.applyKeyboardLayout(KeyboardLayoutResolver.shared.refreshOnMainThread())
            self.thumbnailCache = cache
            self.viewModel = vm
            self.hudPanel = SwitcherHUDPanel(viewModel: vm)
        }
        viewModel?.onSelectIndex = onSelectIndex
        viewModel?.onCommitIndex = onCommitIndex
    }
}

internal final class SwitcherAXObserverRefcon: @unchecked Sendable {
    private let lock = NSLock()
    private weak var _controller: SwitcherController?

    init(controller: SwitcherController) {
        self._controller = controller
    }

    var controller: SwitcherController? {
        lock.withLock { _controller }
    }

    func invalidate() {
        lock.withLock { _controller = nil }
    }

    static func dispatchFocusedWindowNotification(
        element: AXUIElement,
        refcon: UnsafeMutableRawPointer?
    ) {
        guard let refcon else { return }
        let box = Unmanaged<SwitcherAXObserverRefcon>.fromOpaque(refcon).takeUnretainedValue()
        guard let controller = box.controller else { return }
        controller.handleFocusedWindowNotification(element: element)
    }
}

internal protocol SwitcherAXObserverHandle: AnyObject, Sendable {
    var pid: pid_t { get }
    func detach()
}

internal protocol SwitcherAXObserverBackend: Sendable {
    func attach(
        pid: pid_t,
        refconBox: SwitcherAXObserverRefcon
    ) -> (any SwitcherAXObserverHandle)?
}

private final class LiveSwitcherAXObserverHandle: SwitcherAXObserverHandle, @unchecked Sendable {
    let pid: pid_t
    let observer: AXObserver
    let appElement: AXUIElement
    private let lock = NSLock()
    private var isDetached = false

    init(pid: pid_t, observer: AXObserver, appElement: AXUIElement) {
        self.pid = pid
        self.observer = observer
        self.appElement = appElement
    }

    func detach() {
        let shouldDetach = lock.withLock { () -> Bool in
            guard !isDetached else { return false }
            isDetached = true
            return true
        }
        guard shouldDetach else { return }
        AXObserverRemoveNotification(observer, appElement, kAXFocusedWindowChangedNotification as CFString)
        AXObserverRemoveNotification(observer, appElement, kAXMainWindowChangedNotification as CFString)
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
}

private struct LiveSwitcherAXObserverBackend: SwitcherAXObserverBackend {
    func attach(
        pid: pid_t,
        refconBox: SwitcherAXObserverRefcon
    ) -> (any SwitcherAXObserverHandle)? {
        guard AXIsProcessTrusted() else { return nil }

        var observer: AXObserver?
        let callback: AXObserverCallback = { _, element, _, refcon in
            SwitcherAXObserverRefcon.dispatchFocusedWindowNotification(
                element: element,
                refcon: refcon
            )
        }
        guard AXObserverCreate(pid, callback, &observer) == .success, let observer else {
            return nil
        }

        let axApp = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(refconBox).toOpaque()
        AXObserverAddNotification(observer, axApp, kAXFocusedWindowChangedNotification as CFString, refcon)
        AXObserverAddNotification(observer, axApp, kAXMainWindowChangedNotification as CFString, refcon)
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)

        return LiveSwitcherAXObserverHandle(
            pid: pid,
            observer: observer,
            appElement: axApp
        )
    }
}

private final class ObserverTokenBox: @unchecked Sendable {
    let token: NSObjectProtocol
    init(_ token: NSObjectProtocol) { self.token = token }
}

private final class NotificationCenterBox: @unchecked Sendable {
    let center: NotificationCenter
    init(_ center: NotificationCenter) { self.center = center }
}

private struct SwitcherAXObserverRegistration: Sendable {
    let handle: any SwitcherAXObserverHandle
    let refconBox: SwitcherAXObserverRefcon

    func invalidateSync() {
        refconBox.invalidate()
    }

    func detachOnMain() {
        refconBox.invalidate()
        withExtendedLifetime(refconBox) {
            handle.detach()
        }
    }
}

private struct ObserverState: Sendable {
    var isStarted = false
    var startGeneration: UInt64 = 0
    var observerEpoch: UInt64 = 0
    var workspaceObserver: ObserverTokenBox?
    var spaceObserver: ObserverTokenBox?
    var axRegistration: SwitcherAXObserverRegistration?

    mutating func takeCleanupPayload(notificationCenter: NotificationCenterBox) -> ObserverCleanupPayload {
        let payload = ObserverCleanupPayload(
            notificationCenter: notificationCenter,
            workspaceObserver: workspaceObserver,
            spaceObserver: spaceObserver,
            axRegistration: axRegistration
        )
        workspaceObserver = nil
        spaceObserver = nil
        axRegistration = nil
        return payload
    }
}

private struct ObserverCleanupPayload: Sendable {
    let notificationCenter: NotificationCenterBox
    let workspaceObserver: ObserverTokenBox?
    let spaceObserver: ObserverTokenBox?
    let axRegistration: SwitcherAXObserverRegistration?

    var isEmpty: Bool {
        workspaceObserver == nil && spaceObserver == nil && axRegistration == nil
    }

    func invalidateRefconSync() {
        axRegistration?.invalidateSync()
    }

    func cleanupOnMain() {
        if let obs = workspaceObserver?.token {
            notificationCenter.center.removeObserver(obs)
        }
        if let obs = spaceObserver?.token {
            notificationCenter.center.removeObserver(obs)
        }
        axRegistration?.detachOnMain()
    }
}

public final class SwitcherController: ModalKeyInterceptor, @unchecked Sendable {
    private static let logger = Logger(subsystem: "com.dotfiles.core", category: "CoreSwitcher")

    public typealias AsyncRunner = @Sendable (@escaping @Sendable () -> Void) -> Void

    private struct PendingActivation: Sendable {
        let item: SwitcherItem
        let fromPID: Int32?
        let timestamp: TimeInterval
    }

    private let lock = NSLock()
    private var config: SwitcherConfig
    private var state = SwitcherState()
    private var sessionActive = false
    private var sessionToken: UInt64 = 0
    private var pendingStepsDuringOpen = 0
    private var pendingCommitDuringOpen = false
    private var sessionSourcePID: Int32?
    private var effectiveGridColumns: Int = 5
    private var activationGeneration: UInt64 = 0
    private var pendingActivation: PendingActivation?
    private var lastFocusedWindowID: UInt32?

    private let mruTracker = SwitcherMRUTracker()
    private var warmThrottler = ThumbnailWarmThrottler(minInterval: 0.8)
    private let discovery: any SwitcherWindowDiscovering
    private let frontmostAppPIDProvider: @Sendable () -> Int32?
    private let ownPID: Int32
    private let itemActivator: @Sendable (SwitcherItem) -> Void
    private let hudPresenter: any SwitcherHUDPresenting
    private let asyncRunner: AsyncRunner
    private let focusWorkerRunner: AsyncRunner
    private var screenRecordingGranted = CGPreflightScreenCaptureAccess()

    private let notificationCenterBox: NotificationCenterBox
    private let axObserverBackend: any SwitcherAXObserverBackend
    private let observerLock = NSLock()
    private var observerState = ObserverState()

    public convenience init(
        config: SwitcherConfig,
        discovery: any SwitcherWindowDiscovering = WindowDiscoveryService(),
        frontmostAppPIDProvider: @escaping @Sendable () -> Int32? = {
            NSWorkspace.shared.frontmostApplication?.processIdentifier
        },
        ownPID: Int32 = ProcessInfo.processInfo.processIdentifier,
        itemActivator: (@Sendable (SwitcherItem) -> Void)? = nil,
        hudPresenter: (any SwitcherHUDPresenting)? = nil,
        asyncActionRunner: AsyncRunner? = nil,
        focusWorkerRunner: AsyncRunner? = nil
    ) {
        self.init(
            config: config,
            discovery: discovery,
            frontmostAppPIDProvider: frontmostAppPIDProvider,
            ownPID: ownPID,
            itemActivator: itemActivator,
            hudPresenter: hudPresenter,
            asyncActionRunner: asyncActionRunner,
            focusWorkerRunner: focusWorkerRunner,
            notificationCenter: NSWorkspace.shared.notificationCenter,
            axObserverBackend: LiveSwitcherAXObserverBackend()
        )
    }

    internal init(
        config: SwitcherConfig,
        discovery: any SwitcherWindowDiscovering = WindowDiscoveryService(),
        frontmostAppPIDProvider: @escaping @Sendable () -> Int32? = {
            NSWorkspace.shared.frontmostApplication?.processIdentifier
        },
        ownPID: Int32 = ProcessInfo.processInfo.processIdentifier,
        itemActivator: (@Sendable (SwitcherItem) -> Void)? = nil,
        hudPresenter: (any SwitcherHUDPresenting)? = nil,
        asyncActionRunner: AsyncRunner? = nil,
        focusWorkerRunner: AsyncRunner? = nil,
        notificationCenter: NotificationCenter,
        axObserverBackend: any SwitcherAXObserverBackend
    ) {
        self.config = config
        self.discovery = discovery
        self.frontmostAppPIDProvider = frontmostAppPIDProvider
        self.ownPID = ownPID
        self.itemActivator = itemActivator ?? Self.defaultActivateItem
        self.hudPresenter = hudPresenter ?? LiveSwitcherHUDPresenter()
        if let asyncActionRunner {
            self.asyncRunner = asyncActionRunner
        } else {
            let q = DispatchQueue(label: "com.dotfiles.core.switcher.actions", qos: .userInteractive)
            self.asyncRunner = { block in q.async(execute: block) }
        }
        if let focusWorkerRunner {
            self.focusWorkerRunner = focusWorkerRunner
        } else {
            let q = DispatchQueue(label: "com.dotfiles.core.switcher.worker", qos: .userInteractive)
            self.focusWorkerRunner = { block in q.async(execute: block) }
        }
        self.notificationCenterBox = NotificationCenterBox(notificationCenter)
        self.axObserverBackend = axObserverBackend
    }

    deinit {
        stop()
    }

    public func start() {
        let (startToken, epoch) = observerLock.withLock { () -> (UInt64, UInt64) in
            observerState.isStarted = true
            observerState.startGeneration &+= 1
            return (observerState.startGeneration, observerState.observerEpoch)
        }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }

            let workspaceOK = self.installNotificationObserver(
                name: NSWorkspace.didActivateApplicationNotification,
                keyPath: \ObserverState.workspaceObserver,
                startToken: startToken,
                epoch: epoch
            ) { [weak self] notification in
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                    return
                }
                let pid = app.processIdentifier
                MainActor.assumeIsolated {
                    self?.handleAppActivated(pid: pid)
                }
            }
            guard workspaceOK else { return }

            let spaceOK = self.installNotificationObserver(
                name: NSWorkspace.activeSpaceDidChangeNotification,
                keyPath: \ObserverState.spaceObserver,
                startToken: startToken,
                epoch: epoch
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleSpaceChanged()
                }
            }
            guard spaceOK else { return }

            if let pid = self.frontmostAppPIDProvider(), pid != self.ownPID {
                MainActor.assumeIsolated {
                    self.attachAXObserver(to: pid, expectedEpoch: epoch)
                }
                self.recordExternalAppActivation(pid: pid)
            }
        }
    }

    private func installNotificationObserver(
        name: Notification.Name,
        keyPath: WritableKeyPath<ObserverState, ObserverTokenBox?>,
        startToken: UInt64,
        epoch: UInt64,
        handler: @escaping @Sendable (Notification) -> Void
    ) -> Bool {
        enum Precheck {
            case register
            case alreadyRegistered
            case cancelled
        }

        let state = observerLock.withLock { () -> Precheck in
            guard observerState.isStarted,
                  observerState.startGeneration == startToken,
                  observerState.observerEpoch == epoch else {
                return .cancelled
            }
            return observerState[keyPath: keyPath] == nil ? .register : .alreadyRegistered
        }
        switch state {
        case .cancelled:
            return false
        case .alreadyRegistered:
            return true
        case .register:
            break
        }

        let center = notificationCenterBox.center
        let obs = center.addObserver(forName: name, object: nil, queue: .main, using: handler)
        let stored = observerLock.withLock { () -> Bool in
            guard observerState.isStarted,
                  observerState.startGeneration == startToken,
                  observerState.observerEpoch == epoch,
                  observerState[keyPath: keyPath] == nil else {
                return false
            }
            observerState[keyPath: keyPath] = ObserverTokenBox(obs)
            return true
        }
        if !stored {
            center.removeObserver(obs)
            return false
        }
        return true
    }

    public func stop() {
        hudPresenter.stop()
        let payload = observerLock.withLock { () -> ObserverCleanupPayload in
            observerState.isStarted = false
            observerState.observerEpoch &+= 1
            return observerState.takeCleanupPayload(notificationCenter: notificationCenterBox)
        }
        payload.invalidateRefconSync()

        guard !payload.isEmpty else { return }
        if Thread.isMainThread {
            payload.cleanupOnMain()
        } else {
            DispatchQueue.main.async {
                payload.cleanupOnMain()
            }
        }
    }

    public func refreshAccessibilityObserver() {
        let epoch = observerLock.withLock { observerState.observerEpoch }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard self.observerLock.withLock({ self.observerState.observerEpoch == epoch }) else { return }
            guard let pid = self.frontmostAppPIDProvider(), pid != self.ownPID else { return }
            MainActor.assumeIsolated {
                self.attachAXObserver(to: pid, expectedEpoch: epoch)
            }
            self.recordExternalAppActivation(pid: pid)
        }
    }

    public func updateConfig(_ newConfig: SwitcherConfig) {
        let shouldHide: Bool = lock.withLock {
            config = newConfig
            if !newConfig.enabled && (state.isVisible || sessionActive || pendingCommitDuringOpen) {
                sessionActive = false
                pendingCommitDuringOpen = false
                pendingStepsDuringOpen = 0
                sessionToken &+= 1
                state.isVisible = false
                return true
            }
            return false
        }
        if shouldHide {
            hudPresenter.hide()
        }
        hudPresenter.updateConfig(newConfig)
    }

    public func setScreenRecordingGranted(_ granted: Bool) {
        lock.withLock {
            screenRecordingGranted = granted
        }
        hudPresenter.updateScreenRecordingGranted(granted)
    }

    public func updateTheme(_ palette: DotfilesThemePalette) {
        hudPresenter.updateTheme(palette)
    }

    // MARK: - ModalKeyInterceptor (strictly non-blocking on CGEventTap)

    public func resetTransientState() {
        let shouldHide: Bool = lock.withLock {
            guard sessionActive || state.isVisible || pendingCommitDuringOpen else {
                return false
            }
            sessionActive = false
            pendingCommitDuringOpen = false
            pendingStepsDuringOpen = 0
            sessionToken &+= 1
            state.isVisible = false
            return true
        }
        if shouldHide {
            Self.logger.info("Reset transient switcher session state")
            hudPresenter.hide()
        }
    }

    public func reconcileModifiers(_ liveModifiers: ModifierFlags) {
        if !liveModifiers.contains(.command) {
            resetTransientState()
        }
    }

    public func handleKeyEvent(_ event: KeyEvent) -> Bool {
        let (cfg, isActive, isVisible) = lock.withLock { (config, sessionActive, state.isVisible) }
        guard cfg.enabled else { return false }

        // Trigger: Cmd+Tab or Cmd+Shift+Tab when session is not active
        if !isActive {
            guard event.kind == .keyDown,
                  event.keyCode == 48, // Tab
                  event.modifiers.contains(.command),
                  !event.modifiers.contains(.control),
                  !event.modifiers.contains(.option) else {
                return false
            }

            let backward = event.modifiers.contains(.shift)
            let token: UInt64 = lock.withLock {
                sessionActive = true
                sessionToken &+= 1
                pendingStepsDuringOpen = 0
                pendingCommitDuringOpen = false
                return sessionToken
            }
            asyncRunner { [weak self] in
                self?.openSwitcherAsync(backward: backward, token: token)
            }
            return true
        }

        // Session is active (either loading discovery or HUD visible): handle modal navigation & release without blocking
        switch event.kind {
        case .flagsChanged:
            if !event.modifiers.contains(.command) {
                commitSelection()
                return false
            }
            return true

        case .keyDown:
            if !event.modifiers.contains(.command) {
                // Command release was missed (e.g., Secure Input or tap disable); dismiss and stop swallowing keys.
                resetTransientState()
                return false
            }
            if !isVisible {
                if event.keyCode == 48 {
                    lock.withLock {
                        pendingStepsDuringOpen += event.modifiers.contains(.shift) ? -1 : 1
                    }
                } else if event.keyCode == 53 {
                    cancelSwitcher()
                }
                return true
            }

            switch event.keyCode {
            case 48: // Tab
                moveSelection(delta: event.modifiers.contains(.shift) ? -1 : 1)
                return true
            case 124: // Right arrow
                moveSelection(delta: 1)
                return true
            case 123: // Left arrow
                moveSelection(delta: -1)
                return true
            case 125: // Down arrow
                moveGrid(rowDelta: 1)
                return true
            case 126: // Up arrow
                moveGrid(rowDelta: -1)
                return true
            case 53: // Escape
                cancelSwitcher()
                return true
            case 36: // Return
                commitSelection()
                return true
            case 13: // W -> close selected window
                closeSelectedWindow()
                return true
            case 12: // Q -> quit selected app
                quitSelectedApp()
                return true
            case 4: // H -> hide selected app
                hideSelectedApp()
                return true
            case 46: // M -> minimize/unminimize selected window
                toggleMinimizeSelectedWindow()
                return true
            default:
                return true
            }

        case .keyUp:
            if !event.modifiers.contains(.command) {
                resetTransientState()
                return false
            }
            return true
        }
    }

    // MARK: - Switcher Lifecycle

    private func openSwitcherAsync(backward: Bool, token: UInt64) {
        let frontPID = frontmostAppPIDProvider()
        let now = CFAbsoluteTimeGetCurrent()
        let pending: PendingActivation? = lock.withLock {
            guard let p = pendingActivation, (now - p.timestamp) < 0.4 else {
                pendingActivation = nil
                return nil
            }
            return p
        }

        let activeItemID: String?
        let activePID: Int32?

        if let pending,
           let frontPID,
           frontPID == pending.fromPID,
           pending.item.pid != pending.fromPID {
            // User triggered Cmd+Tab again before macOS finished shifting frontmostApplication
            // away from the previous app; honor the just-committed target so MRU does not flip.
            activeItemID = pending.item.id
            activePID = pending.item.pid
        } else if let frontPID, frontPID != ownPID {
            let resolvedWID = discovery.focusedWindowID(forPID: frontPID)
            if let pending,
               case .window(let pendingWin) = pending.item,
               pendingWin.pid == frontPID,
               resolvedWID != pendingWin.windowID {
                activeItemID = pending.item.id
                activePID = pending.item.pid
            } else if let frontWID = resolvedWID {
                mruTracker.recordWindowFocus(windowID: frontWID, pid: frontPID)
                activeItemID = "w-\(frontWID)"
                activePID = frontPID
            } else {
                mruTracker.recordAppFocus(pid: frontPID)
                activeItemID = "a-\(frontPID)"
                activePID = frontPID
            }
        } else {
            activeItemID = nil
            activePID = frontPID
        }

        let cfg = lock.withLock { config }
        let discovered = discovery.discoverItems()
        let filtered = SwitcherFilter.filter(discovered, config: cfg)
        let sorted = mruTracker.sort(filtered)

        guard !sorted.isEmpty else {
            lock.withLock {
                if sessionToken == token {
                    sessionActive = false
                    pendingCommitDuringOpen = false
                    pendingStepsDuringOpen = 0
                    state = SwitcherState()
                }
            }
            return
        }

        let initialIndex = SwitcherState.initialSelectionIndex(
            for: sorted,
            activeItemID: activeItemID,
            activePID: activePID,
            backward: backward
        )

        enum OpenOutcome {
            case cancelled
            case commitImmediately(SwitcherItem, fromPID: Int32?)
            case presentHUD(SwitcherState, Bool)
        }

        let outcome: OpenOutcome = lock.withLock {
            guard sessionToken == token else {
                return .cancelled
            }
            var s = SwitcherState(items: sorted, selectedIndex: initialIndex, isVisible: true)
            if pendingStepsDuringOpen != 0 {
                s.moveSelection(delta: pendingStepsDuringOpen)
                pendingStepsDuringOpen = 0
            }
            if pendingCommitDuringOpen {
                pendingCommitDuringOpen = false
                sessionActive = false
                sessionToken &+= 1
                state = SwitcherState()
                if let selected = s.selectedItem {
                    return .commitImmediately(selected, fromPID: activePID)
                }
                return .cancelled
            }
            guard sessionActive else {
                return .cancelled
            }
            sessionSourcePID = activePID
            state = s
            effectiveGridColumns = max(1, min(cfg.maxColumns, sorted.count))
            return .presentHUD(s, screenRecordingGranted)
        }

        switch outcome {
        case .cancelled:
            return
        case .commitImmediately(let selected, let fromPID):
            activateItem(selected, fromPID: fromPID)
        case .presentHUD(let newState, let granted):
            let windowIDs = sorted.compactMap { item -> UInt32? in
                if case .window(let win) = item { return win.windowID }
                return nil
            }
            hudPresenter.present(
                state: newState,
                config: cfg,
                screenRecordingGranted: granted,
                windowIDs: windowIDs,
                onSelectIndex: { [weak self] idx in
                    self?.selectIndexFromUI(idx)
                },
                onCommitIndex: { [weak self] idx in
                    self?.commitIndexFromUI(idx)
                },
                onEffectiveColumns: { [weak self] cols in
                    self?.lock.withLock { self?.effectiveGridColumns = cols }
                }
            )
        }
    }

    private func selectIndexFromUI(_ idx: Int) {
        let updated = lock.withLock { () -> SwitcherState in
            if state.items.indices.contains(idx) {
                state.selectedIndex = idx
            }
            return state
        }
        hudPresenter.update(state: updated, resizePanel: false) { [weak self] cols in
            self?.lock.withLock { self?.effectiveGridColumns = cols }
        }
    }

    private func commitIndexFromUI(_ idx: Int) {
        lock.withLock {
            if state.items.indices.contains(idx) {
                state.selectedIndex = idx
            }
        }
        commitSelection()
    }

    private func moveSelection(delta: Int) {
        let updated = lock.withLock { () -> SwitcherState in
            state.moveSelection(delta: delta)
            return state
        }
        hudPresenter.update(state: updated, resizePanel: false) { [weak self] cols in
            self?.lock.withLock { self?.effectiveGridColumns = cols }
        }
    }

    private func moveGrid(rowDelta: Int) {
        let updated = lock.withLock { () -> SwitcherState in
            let cols = max(1, min(config.maxColumns, effectiveGridColumns))
            state.moveGrid(rowDelta: rowDelta, columns: cols)
            return state
        }
        hudPresenter.update(state: updated, resizePanel: false) { [weak self] cols in
            self?.lock.withLock { self?.effectiveGridColumns = cols }
        }
    }

    private func cancelSwitcher() {
        let updated = lock.withLock { () -> SwitcherState in
            sessionActive = false
            pendingCommitDuringOpen = false
            pendingStepsDuringOpen = 0
            sessionToken &+= 1
            state.isVisible = false
            return state
        }
        hudPresenter.update(state: updated, resizePanel: false) { _ in }
        hudPresenter.hide()
    }

    private func commitSelection() {
        enum CommitAction {
            case activate(SwitcherItem, fromPID: Int32?)
            case deferUntilOpenCompletes
            case hideOnly
        }

        let action: CommitAction = lock.withLock {
            if state.isVisible, let item = state.selectedItem {
                let sourcePID = sessionSourcePID
                sessionActive = false
                pendingCommitDuringOpen = false
                pendingStepsDuringOpen = 0
                sessionToken &+= 1
                state.isVisible = false
                return .activate(item, fromPID: sourcePID)
            }
            if sessionActive {
                sessionActive = false
                pendingCommitDuringOpen = true
                return .deferUntilOpenCompletes
            }
            sessionActive = false
            pendingCommitDuringOpen = false
            pendingStepsDuringOpen = 0
            state.isVisible = false
            return .hideOnly
        }

        switch action {
        case .activate(let selected, let fromPID):
            hudPresenter.hide()
            asyncRunner { [weak self] in
                self?.activateItem(selected, fromPID: fromPID)
            }
        case .deferUntilOpenCompletes:
            break
        case .hideOnly:
            hudPresenter.hide()
        }
    }

    private func closeSelectedWindow() {
        let (selected, updated): (SwitcherItem?, SwitcherState) = lock.withLock {
            let item = state.selectedItem
            if case .window(let win) = item {
                state.removeItem(id: win.id)
                if !state.isVisible {
                    sessionActive = false
                    sessionToken &+= 1
                }
            }
            return (item, state)
        }
        guard case .window(let win) = selected else { return }

        hudPresenter.update(state: updated, resizePanel: true) { [weak self] cols in
            self?.lock.withLock { self?.effectiveGridColumns = cols }
        }

        asyncRunner {
            if let axWin = PrivateWindowSPI.findAXWindow(windowID: win.windowID, pid: win.pid, expectedTitle: win.title) {
                var closeRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(axWin, kAXCloseButtonAttribute as CFString, &closeRef) == .success,
                   let closeButton = closeRef,
                   CFGetTypeID(closeButton) == AXUIElementGetTypeID() {
                    AXUIElementPerformAction(closeButton as! AXUIElement, kAXPressAction as CFString)
                }
            }
        }
    }

    private func quitSelectedApp() {
        let (selected, updated): (SwitcherItem?, SwitcherState) = lock.withLock {
            let item = state.selectedItem
            if let item {
                let idsToRemove = state.items.filter { $0.pid == item.pid }.map(\.id)
                for id in idsToRemove {
                    state.removeItem(id: id)
                }
                if !state.isVisible {
                    sessionActive = false
                    sessionToken &+= 1
                }
            }
            return (item, state)
        }
        guard let selected else { return }

        DispatchQueue.main.async {
            NSRunningApplication(processIdentifier: selected.pid)?.terminate()
        }
        hudPresenter.update(state: updated, resizePanel: true) { [weak self] cols in
            self?.lock.withLock { self?.effectiveGridColumns = cols }
        }
    }

    private func hideSelectedApp() {
        let (selected, updated, removedItems): (SwitcherItem?, SwitcherState, Bool) = lock.withLock {
            let item = state.selectedItem
            guard let item else { return (nil, state, false) }
            if !config.includeHidden {
                let idsToRemove = state.items.filter { $0.pid == item.pid }.map(\.id)
                for id in idsToRemove {
                    state.removeItem(id: id)
                }
                if !state.isVisible {
                    sessionActive = false
                    sessionToken &+= 1
                }
                return (item, state, true)
            } else {
                state.markHidden(pid: item.pid)
                return (item, state, false)
            }
        }
        guard let selected else { return }

        DispatchQueue.main.async {
            NSRunningApplication(processIdentifier: selected.pid)?.hide()
        }
        hudPresenter.update(state: updated, resizePanel: removedItems) { [weak self] cols in
            self?.lock.withLock { self?.effectiveGridColumns = cols }
        }
    }

    private func toggleMinimizeSelectedWindow() {
        let (selected, newMinimized, updated): (WindowSnapshot?, Bool?, SwitcherState) = lock.withLock {
            guard case .window(let win) = state.selectedItem else {
                return (nil, nil, state)
            }
            let nextMin = state.toggleMinimized(id: win.id, includeMinimized: config.includeMinimized)
            if !state.isVisible {
                sessionActive = false
                sessionToken &+= 1
            }
            return (win, nextMin, state)
        }
        guard let win = selected, let newMinimized else { return }

        hudPresenter.update(state: updated, resizePanel: true) { [weak self] cols in
            self?.lock.withLock { self?.effectiveGridColumns = cols }
        }

        asyncRunner {
            if let axWin = PrivateWindowSPI.findAXWindow(windowID: win.windowID, pid: win.pid, expectedTitle: win.title) {
                let value: CFBoolean = newMinimized ? kCFBooleanTrue : kCFBooleanFalse
                AXUIElementSetAttributeValue(axWin, kAXMinimizedAttribute as CFString, value)
            }
        }
    }

    private func activateItem(_ item: SwitcherItem, fromPID: Int32?) {
        mruTracker.recordItemFocus(item)
        lock.withLock {
            activationGeneration &+= 1
            pendingActivation = PendingActivation(
                item: item,
                fromPID: fromPID,
                timestamp: CFAbsoluteTimeGetCurrent()
            )
        }
        itemActivator(item)
    }

    private static func defaultActivateItem(_ item: SwitcherItem) {
        switch item {
        case .window(let win):
            let axWin = PrivateWindowSPI.findAXWindow(windowID: win.windowID, pid: win.pid, expectedTitle: win.title)
            if let axWin {
                if win.isMinimized {
                    AXUIElementSetAttributeValue(axWin, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                }
                AXUIElementSetAttributeValue(axWin, kAXMainAttribute as CFString, kCFBooleanTrue)
                AXUIElementPerformAction(axWin, kAXRaiseAction as CFString)
            }
            DispatchQueue.main.async {
                if let app = NSRunningApplication(processIdentifier: win.pid) {
                    app.unhide()
                    // Activate without .activateAllWindows so sibling windows on other Spaces aren't pulled forward
                    app.activate()
                }
            }

        case .windowlessApp(let appSnapshot):
            DispatchQueue.main.async {
                if let app = NSRunningApplication(processIdentifier: appSnapshot.pid) {
                    app.unhide()
                    app.activate()
                }
            }
        }
    }

    // MARK: - Intra-App & Cross-App MRU Tracking (NSWorkspace + AXObserver)

    public func recordExternalAppActivation(pid: Int32) {
        guard pid > 0, pid != ownPID else { return }
        let (gen, pending) = lock.withLock { () -> (UInt64, PendingActivation?) in
            activationGeneration &+= 1
            let currentPending = pendingActivation
            pendingActivation = nil
            return (activationGeneration, currentPending)
        }

        focusWorkerRunner { [weak self] in
            guard let self else { return }
            let frontWID = self.discovery.focusedWindowID(forPID: pid)
            let isCurrent = self.lock.withLock { self.activationGeneration == gen }
            guard isCurrent else { return }

            if let frontWID {
                self.mruTracker.recordWindowFocus(windowID: frontWID, pid: pid)
                self.recordFocusTransition(to: frontWID)
            } else if let pending,
                      case .window(let pendingWin) = pending.item,
                      pendingWin.pid == pid,
                      (CFAbsoluteTimeGetCurrent() - pending.timestamp) < 0.5 {
                self.mruTracker.recordWindowFocus(windowID: pendingWin.windowID, pid: pid)
                self.recordFocusTransition(to: pendingWin.windowID)
            } else {
                self.mruTracker.recordAppFocus(pid: pid)
                self.recordFocusTransition(to: nil)
            }
        }
    }

    public func recordExternalWindowFocus(windowID: UInt32, pid: Int32) {
        guard pid > 0, pid != ownPID else { return }
        let isSwitcherActive = lock.withLock { sessionActive }
        guard !isSwitcherActive else { return }
        guard frontmostAppPIDProvider() == pid else { return }

        lock.withLock {
            activationGeneration &+= 1
            pendingActivation = nil
        }
        mruTracker.recordWindowFocus(windowID: windowID, pid: pid)
        recordFocusTransition(to: windowID)
    }

    @MainActor
    private func handleAppActivated(pid: pid_t) {
        guard observerLock.withLock({ observerState.isStarted }) else { return }
        if pid == ownPID {
            detachAXObserver()
            recordFocusTransition(to: nil)
            return
        }
        attachAXObserver(to: pid)
        recordExternalAppActivation(pid: pid)
    }

    @MainActor
    private func handleSpaceChanged() {
        guard observerLock.withLock({ observerState.isStarted }) else { return }
        guard let pid = frontmostAppPIDProvider(), pid != ownPID else { return }
        attachAXObserver(to: pid)
        recordExternalAppActivation(pid: pid)
    }

    @MainActor
    private func attachAXObserver(to pid: pid_t, expectedEpoch: UInt64? = nil) {
        if pid == ownPID {
            detachAXObserver()
            return
        }

        let preCheck = observerLock.withLock { () -> (samePID: Bool, epochValid: Bool, targetEpoch: UInt64) in
            let currentEpoch = observerState.observerEpoch
            let valid = expectedEpoch == nil || expectedEpoch == currentEpoch
            let samePID = observerState.axRegistration?.handle.pid == pid
            return (samePID, valid, expectedEpoch ?? currentEpoch)
        }
        guard preCheck.epochValid, !preCheck.samePID else { return }

        detachAXObserver()

        let refconBox = SwitcherAXObserverRefcon(controller: self)
        guard let handle = axObserverBackend.attach(pid: pid, refconBox: refconBox) else {
            refconBox.invalidate()
            return
        }

        let registration = SwitcherAXObserverRegistration(handle: handle, refconBox: refconBox)
        let (stored, displaced) = observerLock.withLock { () -> (Bool, SwitcherAXObserverRegistration?) in
            guard observerState.observerEpoch == preCheck.targetEpoch else {
                return (false, nil)
            }
            let prev = observerState.axRegistration
            observerState.axRegistration = registration
            return (true, prev)
        }

        displaced?.detachOnMain()
        if !stored {
            registration.detachOnMain()
        }
    }

    @MainActor
    private func detachAXObserver() {
        let existing = observerLock.withLock { () -> SwitcherAXObserverRegistration? in
            let reg = observerState.axRegistration
            observerState.axRegistration = nil
            return reg
        }
        existing?.detachOnMain()
    }

    fileprivate func handleFocusedWindowNotification(element: AXUIElement) {
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, pid > 0 else { return }
        if let wid = PrivateWindowSPI.windowID(for: element) {
            recordExternalWindowFocus(windowID: wid, pid: pid)
        }
    }

    /// Warms the thumbnail cache for the window losing focus (updated on window focus loss / switcher open).
    private func recordFocusTransition(to newWindowID: UInt32?) {
        let outgoingWID: UInt32? = lock.withLock {
            let previous = lastFocusedWindowID
            lastFocusedWindowID = newWindowID
            guard let previous, previous != newWindowID else { return nil }
            return previous
        }
        if let outgoingWID {
            warmThumbnailIfNeeded(windowID: outgoingWID)
        }
    }

    private func warmThumbnailIfNeeded(windowID: UInt32) {
        let targetWidth: Int? = lock.withLock {
            guard config.enabled,
                  screenRecordingGranted,
                  !sessionActive,
                  warmThrottler.shouldWarm(windowID: windowID, now: CFAbsoluteTimeGetCurrent()) else {
                return nil
            }
            return config.thumbnailWidth
        }
        guard let targetWidth else { return }
        hudPresenter.warmThumbnail(windowID: windowID, targetWidth: targetWidth)
    }
}
