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

/// Manages a standard system-styled `NSMenu` attached directly to `NSStatusItem.menu`.
@MainActor
public final class CoreStatusMenuController: NSObject {
    public let menu: NSMenu

    private let onOpenThemes: () -> Void
    private let onOpenSettings: () -> Void
    private let onReloadConfig: () -> Void
    private let onQuit: () -> Void

    public init(
        onOpenThemes: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onReloadConfig: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.onOpenThemes = onOpenThemes
        self.onOpenSettings = onOpenSettings
        self.onReloadConfig = onReloadConfig
        self.onQuit = onQuit

        let menu = NSMenu(title: "Core")
        self.menu = menu

        let themes = NSMenuItem(
            title: "Themes",
            action: #selector(handleOpenThemes(_:)),
            keyEquivalent: "t"
        )
        themes.keyEquivalentModifierMask = [.control, .option, .shift, .command]
        themes.image = NSImage(systemSymbolName: "paintpalette", accessibilityDescription: "Themes")

        let settings = NSMenuItem(
            title: "Settings",
            action: #selector(handleOpenSettings(_:)),
            keyEquivalent: ","
        )
        settings.keyEquivalentModifierMask = [.command]
        settings.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Settings")

        let reload = NSMenuItem(
            title: "Reload Config",
            action: #selector(handleReloadConfig(_:)),
            keyEquivalent: "r"
        )
        reload.keyEquivalentModifierMask = [.command]
        reload.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Reload Config")

        let quit = NSMenuItem(
            title: "Quit Core",
            action: #selector(handleQuit(_:)),
            keyEquivalent: "q"
        )
        quit.keyEquivalentModifierMask = [.command]
        quit.image = NSImage(systemSymbolName: "power", accessibilityDescription: "Quit Core")

        super.init()

        themes.target = self
        settings.target = self
        reload.target = self
        quit.target = self

        menu.addItem(themes)
        menu.addItem(settings)
        menu.addItem(reload)
        menu.addItem(.separator())
        menu.addItem(quit)
    }

    @objc private func handleOpenThemes(_ sender: Any?) {
        onOpenThemes()
    }

    @objc private func handleOpenSettings(_ sender: Any?) {
        onOpenSettings()
    }

    @objc private func handleReloadConfig(_ sender: Any?) {
        onReloadConfig()
    }

    @objc private func handleQuit(_ sender: Any?) {
        onQuit()
    }
}
