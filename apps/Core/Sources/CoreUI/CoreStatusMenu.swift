import AppKit
import SwiftUI

/// Live engine status rendered in the native status menu header and Settings sidebar.
public enum CoreEngineStatus: Equatable, Sendable {
    case active
    case paused
    case configError

    public var shortLabel: String {
        switch self {
        case .active: return "Active"
        case .paused: return "Paused"
        case .configError: return "Config Error"
        }
    }

    public var sidebarLabel: String {
        switch self {
        case .active: return "Engine Active"
        case .paused: return "Engine Paused"
        case .configError: return "Config Error"
        }
    }

    public var color: Color {
        switch self {
        case .active: return .green
        case .paused: return .orange
        case .configError: return .red
        }
    }
}

/// Core modules toggleable from the native status menu.
public enum CoreStatusMenuModule: CaseIterable, Equatable, Sendable {
    case hyperkey
    case windows
    case launcher
    case switcher

    public var title: String {
        switch self {
        case .hyperkey: return "Hyperkey"
        case .windows: return "Window Manager"
        case .launcher: return "App Launcher"
        case .switcher: return "Window Switcher"
        }
    }
}

/// Snapshot of module enablement and Launch at Login state rendered in the native status menu.
public struct CoreStatusMenuModuleState: Equatable, Sendable {
    public var hyperkeyEnabled: Bool
    public var windowsEnabled: Bool
    public var launcherEnabled: Bool
    public var switcherEnabled: Bool
    public var launchAtLogin: Bool

    public init(
        hyperkeyEnabled: Bool = true,
        windowsEnabled: Bool = true,
        launcherEnabled: Bool = true,
        switcherEnabled: Bool = true,
        launchAtLogin: Bool = false
    ) {
        self.hyperkeyEnabled = hyperkeyEnabled
        self.windowsEnabled = windowsEnabled
        self.launcherEnabled = launcherEnabled
        self.switcherEnabled = switcherEnabled
        self.launchAtLogin = launchAtLogin
    }

    public func isEnabled(_ module: CoreStatusMenuModule) -> Bool {
        switch module {
        case .hyperkey: return hyperkeyEnabled
        case .windows: return windowsEnabled
        case .launcher: return launcherEnabled
        case .switcher: return switcherEnabled
        }
    }
}

/// Manages a standard system-styled `NSMenu` attached directly to `NSStatusItem.menu`.
@MainActor
public final class CoreStatusMenuController: NSObject, NSMenuDelegate {
    public let menu: NSMenu

    private let statusHeaderItem: NSMenuItem
    private let moduleItems: [(module: CoreStatusMenuModule, item: NSMenuItem)]
    private let settingsItem: NSMenuItem
    private let reloadConfigItem: NSMenuItem?
    private let launchAtLoginItem: NSMenuItem?
    private let quitItem: NSMenuItem

    private let engineStatusProvider: () -> CoreEngineStatus
    private let moduleStateProvider: (() -> CoreStatusMenuModuleState)?
    private let onToggleModule: ((CoreStatusMenuModule, Bool) -> Void)?
    private let onOpenSettings: () -> Void
    private let onReloadConfig: (() -> Void)?
    private let onToggleLaunchAtLogin: ((Bool) -> Void)?
    private let onQuit: () -> Void

    /// Compact initializer providing the essential header, Settings, and Quit items.
    public convenience init(
        engineStatusProvider: @escaping () -> CoreEngineStatus,
        onOpenSettings: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.init(
            engineStatusProvider: engineStatusProvider,
            moduleStateProvider: nil,
            onToggleModule: nil,
            onOpenSettings: onOpenSettings,
            onReloadConfig: nil,
            onToggleLaunchAtLogin: nil,
            onQuit: onQuit
        )
    }

    /// Full native `NSMenu` initializer supporting quick module toggles, Reload Config, and Launch at Login.
    public init(
        engineStatusProvider: @escaping () -> CoreEngineStatus,
        moduleStateProvider: (() -> CoreStatusMenuModuleState)?,
        onToggleModule: ((CoreStatusMenuModule, Bool) -> Void)?,
        onOpenSettings: @escaping () -> Void,
        onReloadConfig: (() -> Void)?,
        onToggleLaunchAtLogin: ((Bool) -> Void)?,
        onQuit: @escaping () -> Void
    ) {
        self.engineStatusProvider = engineStatusProvider
        self.moduleStateProvider = moduleStateProvider
        self.onToggleModule = onToggleModule
        self.onOpenSettings = onOpenSettings
        self.onReloadConfig = onReloadConfig
        self.onToggleLaunchAtLogin = onToggleLaunchAtLogin
        self.onQuit = onQuit

        let menu = NSMenu(title: "Core")
        self.menu = menu

        let initialStatus = engineStatusProvider()
        let initialState = moduleStateProvider?()

        let header = NSMenuItem.sectionHeader(title: Self.headerTitle(for: initialStatus))
        self.statusHeaderItem = header

        var builtModuleItems: [(module: CoreStatusMenuModule, item: NSMenuItem)] = []
        if let initialState {
            for (index, module) in CoreStatusMenuModule.allCases.enumerated() {
                let item = NSMenuItem(
                    title: module.title,
                    action: #selector(handleToggleModule(_:)),
                    keyEquivalent: ""
                )
                item.tag = index
                item.state = initialState.isEnabled(module) ? .on : .off
                builtModuleItems.append((module, item))
            }
        }
        self.moduleItems = builtModuleItems

        let settings = NSMenuItem(
            title: "Settings…",
            action: #selector(handleOpenSettings(_:)),
            keyEquivalent: ","
        )
        settings.keyEquivalentModifierMask = [.command]
        settings.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Settings")
        self.settingsItem = settings

        let reloadItem: NSMenuItem?
        if onReloadConfig != nil {
            let item = NSMenuItem(
                title: "Reload Config",
                action: #selector(handleReloadConfig(_:)),
                keyEquivalent: "r"
            )
            item.keyEquivalentModifierMask = [.command]
            item.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Reload Config")
            reloadItem = item
        } else {
            reloadItem = nil
        }
        self.reloadConfigItem = reloadItem

        let loginItem: NSMenuItem?
        if onToggleLaunchAtLogin != nil {
            let item = NSMenuItem(
                title: "Launch at Login",
                action: #selector(handleToggleLaunchAtLogin(_:)),
                keyEquivalent: ""
            )
            item.state = (initialState?.launchAtLogin == true) ? .on : .off
            loginItem = item
        } else {
            loginItem = nil
        }
        self.launchAtLoginItem = loginItem

        let quit = NSMenuItem(
            title: "Quit Core",
            action: #selector(handleQuit(_:)),
            keyEquivalent: "q"
        )
        quit.keyEquivalentModifierMask = [.command]
        quit.image = NSImage(systemSymbolName: "power", accessibilityDescription: "Quit Core")
        self.quitItem = quit

        super.init()

        for (_, item) in moduleItems {
            item.target = self
        }
        settings.target = self
        reloadItem?.target = self
        loginItem?.target = self
        quit.target = self

        menu.addItem(header)
        if !moduleItems.isEmpty {
            for (_, item) in moduleItems {
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }
        menu.addItem(settings)
        if let reloadItem {
            menu.addItem(reloadItem)
        }
        if let loginItem {
            menu.addItem(loginItem)
        }
        menu.addItem(.separator())
        menu.addItem(quit)
        menu.delegate = self
    }

    public func sync() {
        statusHeaderItem.title = Self.headerTitle(for: engineStatusProvider())
        if let state = moduleStateProvider?() {
            for (module, item) in moduleItems {
                item.state = state.isEnabled(module) ? .on : .off
            }
            launchAtLoginItem?.state = state.launchAtLogin ? .on : .off
        }
    }

    public func menuWillOpen(_ menu: NSMenu) {
        sync()
    }

    private static func headerTitle(for status: CoreEngineStatus) -> String {
        "Core — \(status.shortLabel)"
    }

    @objc private func handleToggleModule(_ sender: NSMenuItem) {
        let allModules = CoreStatusMenuModule.allCases
        guard sender.tag >= 0, sender.tag < allModules.count else { return }
        let module = allModules[sender.tag]
        let currentEnabled = moduleStateProvider?().isEnabled(module) ?? (sender.state == .on)
        let nextEnabled = !currentEnabled
        sender.state = nextEnabled ? .on : .off
        onToggleModule?(module, nextEnabled)
    }

    @objc private func handleOpenSettings(_ sender: Any?) {
        onOpenSettings()
    }

    @objc private func handleReloadConfig(_ sender: Any?) {
        onReloadConfig?()
    }

    @objc private func handleToggleLaunchAtLogin(_ sender: NSMenuItem) {
        let currentEnabled = moduleStateProvider?().launchAtLogin ?? (sender.state == .on)
        let nextEnabled = !currentEnabled
        sender.state = nextEnabled ? .on : .off
        onToggleLaunchAtLogin?(nextEnabled)
    }

    @objc private func handleQuit(_ sender: Any?) {
        onQuit()
    }
}
