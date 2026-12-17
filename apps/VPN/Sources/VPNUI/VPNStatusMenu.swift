import AppKit
import Foundation
import VPNCore

/// Manages a native macOS `NSMenu` attached directly to `NSStatusItem.menu`.
@MainActor
public final class VPNStatusMenuController: NSObject, NSMenuDelegate {
    public let menu: NSMenu

    private let manager: VPNConnectionManager
    private let onOpenManager: (VPNSettingsTab) -> Void
    private let onQuit: () -> Void

    public init(
        manager: VPNConnectionManager,
        onOpenManager: @escaping (VPNSettingsTab) -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.manager = manager
        self.onOpenManager = onOpenManager
        self.onQuit = onQuit

        self.menu = NSMenu(title: "VPN")
        super.init()
        self.menu.delegate = self
        rebuildMenu()
    }

    public func sync() {
        rebuildMenu()
    }

    public func menuWillOpen(_ menu: NSMenu) {
        manager.refreshToolchain()
        rebuildMenu()
    }

    private func rebuildMenu() {
        menu.removeAllItems()

        // Connect / Disconnect
        switch manager.state {
        case .connected(let info):
            let name = manager.profiles.first(where: { $0.id == info.profileID })?.displayName
            let title = name.map { "Disconnect \($0)" } ?? "Disconnect"
            let disconnectItem = NSMenuItem(
                title: title,
                action: #selector(handleDisconnect),
                keyEquivalent: ""
            )
            disconnectItem.target = self
            disconnectItem.image = NSImage(systemSymbolName: "bolt.slash", accessibilityDescription: "Disconnect")
            menu.addItem(disconnectItem)

        case .disconnecting:
            let title = manager.activeProfile.map { "Disconnecting \($0.displayName)…" } ?? "Disconnecting…"
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: "bolt.slash", accessibilityDescription: "Disconnecting")
            item.isEnabled = false
            menu.addItem(item)

        case .connecting:
            let title = manager.selectedProfile.map { "Connecting \($0.displayName)…" } ?? "Connecting…"
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: "bolt.shield", accessibilityDescription: "Connecting")
            item.isEnabled = false
            menu.addItem(item)

        case .disconnected, .error:
            if let target = manager.selectedProfile {
                let connectItem = NSMenuItem(
                    title: "Connect \(target.displayName)",
                    action: #selector(handleConnectSelected),
                    keyEquivalent: ""
                )
                connectItem.target = self
                connectItem.image = NSImage(systemSymbolName: "bolt.shield", accessibilityDescription: "Connect")
                connectItem.isEnabled = manager.toolchain.isReady
                menu.addItem(connectItem)
            } else {
                let connectItem = NSMenuItem(title: "Connect", action: nil, keyEquivalent: "")
                connectItem.image = NSImage(systemSymbolName: "bolt.shield", accessibilityDescription: "Connect")
                connectItem.isEnabled = false
                menu.addItem(connectItem)
            }
        }

        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(handleOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.keyEquivalentModifierMask = [.command]
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Settings")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit VPN",
            action: #selector(handleQuit),
            keyEquivalent: "q"
        )
        quitItem.keyEquivalentModifierMask = [.command]
        quitItem.image = NSImage(systemSymbolName: "power", accessibilityDescription: "Quit VPN")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    // MARK: - Menu Actions

    @objc private func handleConnectSelected() {
        guard let target = manager.selectedProfile else { return }
        Task { await manager.connect(profileID: target.id) }
    }

    @objc private func handleDisconnect() {
        Task { await manager.disconnect() }
    }

    @objc private func handleOpenSettings() {
        onOpenManager(.profiles)
    }

    @objc private func handleQuit() {
        onQuit()
    }
}
