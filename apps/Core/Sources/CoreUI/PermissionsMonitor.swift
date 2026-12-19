import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import os

public enum CorePermission: String, CaseIterable, Sendable {
    case accessibility
    case inputMonitoring
    case screenRecording
    case fullDiskAccess

    public var isRequired: Bool {
        switch self {
        case .accessibility:
            return true
        case .inputMonitoring, .screenRecording, .fullDiskAccess:
            return false
        }
    }

    public var title: String {
        switch self {
        case .accessibility: return "Accessibility"
        case .inputMonitoring: return "Input Monitoring"
        case .screenRecording: return "Screen Recording"
        case .fullDiskAccess: return "Full Disk Access"
        }
    }

    public var purpose: String {
        switch self {
        case .accessibility:
            return "Required for Hyperkey remapping, Cmd+Tab interception, window snapping, moving windows across macOS Desktops, and global shortcuts."
        case .inputMonitoring:
            return "Optional — Accessibility already covers Core’s session event tap on macOS."
        case .screenRecording:
            return "Enables live window preview thumbnails in the Cmd+Tab switcher. macOS may prompt you to quit and reopen Core after granting."
        case .fullDiskAccess:
            return "Optional — lets Themes update the macOS mouse pointer fill and outline color. macOS may prompt you to quit and reopen Core after granting."
        }
    }

    public var settingsURL: URL? {
        switch self {
        case .accessibility:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        case .inputMonitoring:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
        case .screenRecording:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        case .fullDiskAccess:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
        }
    }
}

@MainActor
@Observable
public final class PermissionsMonitor {
    private static let logger = Logger(subsystem: "com.dotfiles.core", category: "CoreUI")
    private static let accessibilityChangedNotification = Notification.Name("com.apple.accessibility.api")
    private static let fastPollInterval: TimeInterval = 2.0
    private static let revocationWatchdogInterval: TimeInterval = 5.0
    private static let optionalRequestPollWindow: TimeInterval = 60.0

    public private(set) var accessibilityGranted: Bool = false
    public private(set) var inputMonitoringGranted: Bool = false
    public private(set) var screenRecordingGranted: Bool = false
    public private(set) var fullDiskAccessGranted: Bool = false

    public var allGranted: Bool {
        accessibilityGranted && screenRecordingGranted
    }

    /// `.defaultTap` session event taps require Accessibility only; Input Monitoring is not required.
    public var canRunEventTap: Bool {
        accessibilityGranted
    }

    public var missingRequiredPermissions: [CorePermission] {
        accessibilityGranted ? [] : [.accessibility]
    }

    public var onPermissionsChanged: ((PermissionsMonitor) -> Void)?

    private var timer: Timer?
    private var currentPollInterval: TimeInterval = 0
    private var isMonitoring = false
    private var optionalRequestDeadline: Date?
    private let observerBag = ObserverBag()
    private var pendingDistributedRefresh: DispatchWorkItem?

    private final class ObserverBag: @unchecked Sendable {
        private let lock = NSLock()
        private var axObserver: NSObjectProtocol?
        private var appActiveObserver: NSObjectProtocol?

        var hasAXObserver: Bool { lock.withLock { axObserver != nil } }
        var hasAppActiveObserver: Bool { lock.withLock { appActiveObserver != nil } }

        func setAXObserver(_ obs: NSObjectProtocol) {
            lock.withLock { axObserver = obs }
        }

        func setAppActiveObserver(_ obs: NSObjectProtocol) {
            lock.withLock { appActiveObserver = obs }
        }

        func removeAll() {
            let (ax, app) = lock.withLock { () -> (NSObjectProtocol?, NSObjectProtocol?) in
                let a = axObserver
                let b = appActiveObserver
                axObserver = nil
                appActiveObserver = nil
                return (a, b)
            }
            if let ax {
                DistributedNotificationCenter.default().removeObserver(ax)
            }
            if let app {
                NotificationCenter.default.removeObserver(app)
            }
        }

        deinit {
            removeAll()
        }
    }

    public init() {
        refresh()
    }

    public func startMonitoring() {
        isMonitoring = true
        installNotificationObserversIfNeeded()
        refresh()
        updateTimer()
    }

    public func stopMonitoring() {
        isMonitoring = false
        timer?.invalidate()
        timer = nil
        currentPollInterval = 0
        pendingDistributedRefresh?.cancel()
        pendingDistributedRefresh = nil
        observerBag.removeAll()
    }

    public func refresh() {
        let newAX = AXIsProcessTrusted()
        let newInput = CGPreflightListenEventAccess()
        let newScreen = CGPreflightScreenCaptureAccess()
        let newFDA = Self.checkFullDiskAccess()

        let previousAX = accessibilityGranted
        let changed = (newAX != accessibilityGranted)
            || (newInput != inputMonitoringGranted)
            || (newScreen != screenRecordingGranted)
            || (newFDA != fullDiskAccessGranted)

        accessibilityGranted = newAX
        inputMonitoringGranted = newInput
        screenRecordingGranted = newScreen
        fullDiskAccessGranted = newFDA

        if newScreen {
            optionalRequestDeadline = nil
        }

        if changed {
            if previousAX && !newAX {
                Self.logger.warning("Accessibility permission was revoked; notifying listeners to stop event tap and restore HID mappings")
            } else {
                Self.logger.info("Permissions updated: accessibility=\(newAX), screenRecording=\(newScreen), inputMonitoring=\(newInput), fullDiskAccess=\(newFDA)")
            }
            onPermissionsChanged?(self)
        }
        if isMonitoring {
            updateTimer()
        }
    }

    private static func checkFullDiskAccess() -> Bool {
        let plistPath = (NSHomeDirectory() as NSString)
            .appendingPathComponent("Library/Preferences/com.apple.universalaccess.plist")
        return FileManager.default.isWritableFile(atPath: plistPath)
    }

    public func request(_ permission: CorePermission) {
        switch permission {
        case .accessibility:
            let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
        case .inputMonitoring:
            _ = CGRequestListenEventAccess()
        case .screenRecording:
            _ = CGRequestScreenCaptureAccess()
            optionalRequestDeadline = Date().addingTimeInterval(Self.optionalRequestPollWindow)
        case .fullDiskAccess:
            optionalRequestDeadline = Date().addingTimeInterval(Self.optionalRequestPollWindow)
        }
        openSystemSettings(for: permission)
        startMonitoring()
    }

    public func openSystemSettings(for permission: CorePermission) {
        if let url = permission.settingsURL {
            NSWorkspace.shared.open(url)
        }
    }

    private func installNotificationObserversIfNeeded() {
        if !observerBag.hasAXObserver {
            let obs = DistributedNotificationCenter.default().addObserver(
                forName: Self.accessibilityChangedNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleAccessibilityNotification()
                }
            }
            observerBag.setAXObserver(obs)
        }
        if !observerBag.hasAppActiveObserver {
            let obs = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refresh()
                }
            }
            observerBag.setAppActiveObserver(obs)
        }
    }

    private func handleAccessibilityNotification() {
        refresh()
        // TCC propagation to AXIsProcessTrusted() can lag the distributed notification by ~50-150ms.
        pendingDistributedRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
        pendingDistributedRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func desiredPollInterval(now: Date = Date()) -> TimeInterval {
        if !accessibilityGranted {
            return Self.fastPollInterval
        }
        if !screenRecordingGranted, let deadline = optionalRequestDeadline {
            if now < deadline {
                return Self.fastPollInterval
            }
            optionalRequestDeadline = nil
        }
        // Accessibility is granted: rely on com.apple.accessibility.api for instant revocation
        // with a lightweight 5s fallback watchdog rather than endless 2s polling for optional Screen Recording.
        return Self.revocationWatchdogInterval
    }

    private func updateTimer() {
        let desiredInterval = desiredPollInterval()
        guard currentPollInterval != desiredInterval || timer == nil else { return }
        timer?.invalidate()
        currentPollInterval = desiredInterval
        timer = Timer.scheduledTimer(withTimeInterval: desiredInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }
}
