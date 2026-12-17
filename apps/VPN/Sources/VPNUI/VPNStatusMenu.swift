import AppKit
import Foundation
import VPNCore

/// Manages a native macOS `NSMenu` attached directly to `NSStatusItem.menu`.
@MainActor
public final class VPNStatusMenuController: NSObject, NSMenuDelegate {
    public let menu: NSMenu

    private let manager: VPNConnectionManager
    private let onImportProfile: () -> Void
    private let onOpenManager: (VPNSettingsTab) -> Void
    private let onQuit: () -> Void

    public init(
        manager: VPNConnectionManager,
        onImportProfile: @escaping () -> Void,
        onOpenManager: @escaping (VPNSettingsTab) -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.manager = manager
        self.onImportProfile = onImportProfile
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

        // Status section header
        let headerTitle = "VPN — \(manager.state.statusLabel)"
        menu.addItem(NSMenuItem.sectionHeader(title: headerTitle))

        // Error or missing toolchain hint
        if let error = manager.lastError {
            let errItem = NSMenuItem(title: error, action: nil, keyEquivalent: "")
            errItem.isEnabled = false
            errItem.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Error")
            menu.addItem(errItem)
        } else if !manager.toolchain.isReady {
            let missingItem = NSMenuItem(
                title: "Missing: \(manager.toolchain.missingTools.joined(separator: ", "))",
                action: nil,
                keyEquivalent: ""
            )
            missingItem.isEnabled = false
            missingItem.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Missing tools")
            menu.addItem(missingItem)
        }

        // Active tunnel details when connected
        if case .connected(let info) = manager.state, let active = manager.activeProfile {
            var details: [String] = []
            if let ip = active.summary.primaryAddress {
                details.append(ip)
            }
            if let utun = info.utunInterface {
                details.append(utun)
            }
            details.append(VPNFormatters.formatDuration(since: info.connectedAt))

            let infoItem = NSMenuItem(title: details.joined(separator: " · "), action: nil, keyEquivalent: "")
            infoItem.isEnabled = false
            if let telemetry = info.telemetry, telemetry.hasDetailedStats {
                infoItem.subtitle = "↓ \(VPNFormatters.formatBytes(telemetry.rxBytes))  ↑ \(VPNFormatters.formatBytes(telemetry.txBytes)) · Handshake \(VPNFormatters.formatHandshakeAge(telemetry.latestHandshake))"
            }
            menu.addItem(infoItem)
        }

        // Primary toggle / Profiles
        if manager.profiles.isEmpty {
            let emptyItem = NSMenuItem(title: "No Profiles Imported", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            menu.addItem(emptyItem)
        } else {
            if case .connected(let info) = manager.state,
               let active = manager.profiles.first(where: { $0.id == info.profileID }) {
                let disconnectItem = NSMenuItem(
                    title: "Disconnect \(active.displayName)",
                    action: #selector(handleDisconnect),
                    keyEquivalent: ""
                )
                disconnectItem.target = self
                disconnectItem.image = NSImage(systemSymbolName: "bolt.slash", accessibilityDescription: "Disconnect")
                disconnectItem.isEnabled = !manager.state.isTransitioning
                menu.addItem(disconnectItem)
            } else if let target = manager.selectedProfile {
                let connectItem = NSMenuItem(
                    title: "Connect \(target.displayName)",
                    action: #selector(handleConnectSelected),
                    keyEquivalent: ""
                )
                connectItem.target = self
                connectItem.image = NSImage(systemSymbolName: "bolt.shield", accessibilityDescription: "Connect")
                connectItem.isEnabled = !manager.state.isTransitioning && manager.toolchain.isReady
                menu.addItem(connectItem)
            }

            menu.addItem(.separator())
            menu.addItem(NSMenuItem.sectionHeader(title: "Profiles"))

            for profile in manager.profiles {
                let isActive = manager.state.isConnected && manager.state.activeProfileID == profile.id
                let item = NSMenuItem(
                    title: profile.displayName,
                    action: #selector(handleSelectProfile(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = profile.id
                item.state = isActive ? .on : .off
                item.isEnabled = !manager.state.isTransitioning && manager.toolchain.isReady

                var subtitleParts: [String] = [profile.protocolKind.shortBadge, profile.summary.routingMode.label]
                if let endpoint = profile.summary.primaryEndpoint {
                    subtitleParts.append(endpoint)
                }
                item.subtitle = subtitleParts.joined(separator: " · ")
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())

        // Actions
        let importItem = NSMenuItem(
            title: "Import Profile…",
            action: #selector(handleImportProfile),
            keyEquivalent: "i"
        )
        importItem.keyEquivalentModifierMask = [.command]
        importItem.image = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: "Import Profile")
        importItem.target = self
        menu.addItem(importItem)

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

    @objc private func handleSelectProfile(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        let isActive = manager.state.isConnected && manager.state.activeProfileID == id
        Task {
            if isActive {
                await manager.disconnect()
            } else {
                await manager.connect(profileID: id)
            }
        }
    }

    @objc private func handleImportProfile() {
        onImportProfile()
    }

    @objc private func handleOpenSettings() {
        onOpenManager(.profiles)
    }

    @objc private func handleQuit() {
        onQuit()
    }
}
