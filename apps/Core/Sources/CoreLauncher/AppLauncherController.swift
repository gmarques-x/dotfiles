import AppKit
import CoreConfig
import CoreEventEngine
import Foundation
import os

public final class AppLauncherController: HotkeyHandler, @unchecked Sendable {
    private static let logger = Logger(subsystem: "com.dotfiles.core", category: "CoreLauncher")

    private let lock = NSLock()
    private var config: LauncherConfig
    private var _onStatusMessage: (@Sendable (String) -> Void)?

    public var onStatusMessage: (@Sendable (String) -> Void)? {
        get { lock.withLock { _onStatusMessage } }
        set { lock.withLock { _onStatusMessage = newValue } }
    }

    public init(config: LauncherConfig) {
        self.config = config
    }

    public func updateConfig(_ newConfig: LauncherConfig) {
        lock.withLock {
            config = newConfig
        }
    }

    public func handleKeyDown(_ event: KeyEvent) -> Bool {
        if event.isAutoRepeat { return false }

        let current = lock.withLock { config }
        guard current.enabled else { return false }

        let shortcut = KeyShortcut(keyCode: event.keyCode, modifiers: event.modifiers)
        guard let binding = current.bindings.first(where: { bound in
            guard let boundShortcut = bound.shortcut else { return false }
            return boundShortcut == shortcut
        }) else {
            return false
        }

        DispatchQueue.main.async { [weak self] in
            self?.trigger(binding)
        }
        return true
    }

    public func trigger(_ binding: LauncherBinding) {
        let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: binding.bundleIdentifier)
        let running = runningApps.first(where: { !$0.isTerminated })

        let state: RunningAppState? = running.map {
            RunningAppState(
                pid: $0.processIdentifier,
                bundleIdentifier: $0.bundleIdentifier ?? binding.bundleIdentifier,
                isActive: $0.isActive,
                isHidden: $0.isHidden
            )
        }

        switch LauncherDecisionEngine.decide(binding: binding, runningApp: state) {
        case .launch(let appPath, let bundleID):
            let appURL: URL?
            if !appPath.isEmpty && FileManager.default.fileExists(atPath: appPath) {
                appURL = URL(fileURLWithPath: appPath)
            } else {
                appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            }

            guard let url = appURL else {
                Self.logger.warning("Application not found for launcher binding \(binding.appName, privacy: .public) (\(bundleID, privacy: .public))")
                onStatusMessage?("Couldn’t find \(binding.appName). Check that it’s still installed.")
                return
            }

            let openConfig = NSWorkspace.OpenConfiguration()
            openConfig.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: openConfig) { [weak self] _, error in
                if let error {
                    Self.logger.error("Failed to open \(binding.appName, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    self?.onStatusMessage?("Couldn’t open \(binding.appName): \(error.localizedDescription)")
                }
            }

        case .activate(let pid):
            if let app = running ?? NSRunningApplication(processIdentifier: pid) {
                app.unhide()
                app.activate(options: [.activateAllWindows])
            }

        case .hide(let pid):
            if let app = running ?? NSRunningApplication(processIdentifier: pid) {
                app.hide()
            }
        }
    }
}
