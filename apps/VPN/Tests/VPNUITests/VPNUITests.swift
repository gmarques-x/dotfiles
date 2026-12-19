import AppKit
import DotfilesUI
import Foundation
import Testing
@testable import VPNCore
@testable import VPNUI

private let uiSamplePrivateKey = Data(repeating: 0x11, count: 32).base64EncodedString()
private let uiSamplePublicKey = Data(repeating: 0x22, count: 32).base64EncodedString()

private var uiSampleConfig: String {
    """
    [Interface]
    PrivateKey = \(uiSamplePrivateKey)
    Address = 10.20.0.5/24

    [Peer]
    PublicKey = \(uiSamplePublicKey)
    Endpoint = 203.0.113.10:51820
    AllowedIPs = 10.20.0.0/24
    """
}

private final class MockVPNUIBackend: VPNBackendProtocol, @unchecked Sendable {
    let protocolKind: VPNProtocolKind = .wireguard
    var activeInterfaces: [String: String] = [:]
    var pauseNextConnect = false
    private var connectStartedContinuation: CheckedContinuation<Void, Never>?
    private var connectReleaseContinuation: CheckedContinuation<Void, Never>?

    func toolchainStatus() -> WireGuardToolchainStatus {
        WireGuardToolchainStatus(
            wgQuickPath: "/opt/homebrew/bin/wg-quick",
            wgPath: "/opt/homebrew/bin/wg",
            wireguardGoPath: "/opt/homebrew/bin/wireguard-go",
            bashPath: "/opt/homebrew/bin/bash",
            opensslPath: "/opt/homebrew/bin/openssl",
            seamlessHelperInstalled: true
        )
    }

    func waitUntilConnectStarts() async {
        await withCheckedContinuation { cont in
            connectStartedContinuation = cont
        }
    }

    func releasePausedConnect() {
        connectReleaseContinuation?.resume()
        connectReleaseContinuation = nil
    }

    func connect(profile: VPNProfile, configFileURL: URL) async throws -> ActiveTunnelInfo {
        if pauseNextConnect {
            pauseNextConnect = false
            await withCheckedContinuation { cont in
                connectReleaseContinuation = cont
                connectStartedContinuation?.resume()
                connectStartedContinuation = nil
            }
        }
        activeInterfaces[profile.interfaceName] = "utun8"
        return ActiveTunnelInfo(
            profileID: profile.id,
            interfaceName: profile.interfaceName,
            utunInterface: "utun8",
            connectedAt: Date()
        )
    }

    func disconnect(profile: VPNProfile, configFileURL: URL) async throws {
        activeInterfaces.removeValue(forKey: profile.interfaceName)
    }

    func detectActiveInterface(interfaceName: String) async -> String? {
        activeInterfaces[interfaceName]
    }

    func fetchTelemetry(interfaceName: String, utunInterface: String, previous: TunnelTelemetry?) async -> TunnelTelemetry? {
        nil
    }
}

@Test @MainActor func encryptedImportFormStateDefaultsAndResetWipesPassphrase() {
    let form = EncryptedImportFormState(displayName: "Home Lab")
    #expect(form.displayName == "Home Lab")
    #expect(form.passphrase == "")
    #expect(form.errorMessage == nil)
    #expect(form.isPassphraseVisible == false)
    #expect(form.isDecrypting == false)

    form.passphrase = "super-secret-passphrase"
    form.errorMessage = "Wrong passphrase"
    form.isPassphraseVisible = true
    form.isDecrypting = true

    form.reset()
    #expect(form.passphrase == "")
    #expect(form.errorMessage == nil)
    #expect(form.isPassphraseVisible == false)
    #expect(form.isDecrypting == false)
    #expect(form.displayName == "Home Lab")
}

@Test @MainActor func managerNavigationStateCancelsRenameAndWipesImportSheet() {
    let nav = VPNManagerNavigationState(selectedTab: .profiles)
    nav.renamingProfileID = UUID()
    nav.renameDraft = "Draft Name"
    nav.cancelRename()
    #expect(nav.renamingProfileID == nil)
    #expect(nav.renameDraft == "")

    let form = EncryptedImportFormState(displayName: "Office")
    form.passphrase = "plaintext-secret"
    let monitor = DotfilesThemeMonitor(themeFileURL: URL(fileURLWithPath: "/nonexistent/theme.json"))
    nav.encryptedImportSheet = VPNEncryptedImportSheet(
        fileURL: URL(fileURLWithPath: "/tmp/office.conf.enc"),
        form: form,
        themeMonitor: monitor,
        onImport: { _, _ in nil }
    )
    nav.dismissEncryptedImportSheet()
    #expect(nav.encryptedImportSheet == nil)
    #expect(form.passphrase == "")
}

@Test @MainActor func statusMenuControllerConnectingLookupMultiProfileAndImport() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("vpn-ui-menu-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let confA = tempDir.appendingPathComponent("lab-a.conf")
    let confB = tempDir.appendingPathComponent("lab-b.conf")
    try Data(uiSampleConfig.utf8).write(to: confA)
    try Data(uiSampleConfig.utf8).write(to: confB)

    let backend = MockVPNUIBackend()
    let manager = VPNConnectionManager(store: VPNProfileStore(baseDirectory: tempDir), backend: backend)
    let profileA = try manager.importPlainProfile(from: confA, displayName: "Lab A")
    let profileB = try manager.importPlainProfile(from: confB, displayName: "Lab B")

    var importTapped = false
    let controller = VPNStatusMenuController(
        manager: manager,
        onOpenManager: { _ in },
        onImportProfile: { importTapped = true },
        onQuit: {}
    )

    // Verify "Import Profile…" item exists and dispatches onImportProfile
    let importItem = try #require(controller.menu.items.first(where: { $0.title == "Import Profile…" }))
    #expect(importItem.isEnabled == true)
    _ = importItem.target?.perform(importItem.action, with: importItem)
    #expect(importTapped == true)

    // Connect profile B while selectedProfileID is explicitly pointed at profile A;
    // while connecting, menu must show "Lab B" (from .connecting(id)), NOT "Lab A".
    manager.selectedProfileID = profileA.id
    backend.pauseNextConnect = true
    let waitStart = Task { await backend.waitUntilConnectStarts() }
    let connectTask = Task { await manager.connect(profileID: profileB.id) }
    await waitStart.value

    controller.sync()
    let titlesWhileConnecting = controller.menu.items.map(\.title)
    #expect(titlesWhileConnecting.contains("Connecting to Lab B…"))
    #expect(titlesWhileConnecting.contains("Connecting Lab B…"))
    #expect(!titlesWhileConnecting.contains("Connecting Lab A…"))

    backend.releasePausedConnect()
    await connectTask.value

    controller.sync()
    let activeItem = try #require(controller.menu.items.first(where: { ($0.representedObject as? UUID) == profileB.id }))
    let inactiveItem = try #require(controller.menu.items.first(where: { ($0.representedObject as? UUID) == profileA.id }))
    #expect(activeItem.state == .on)
    #expect(inactiveItem.state == .off)
}
