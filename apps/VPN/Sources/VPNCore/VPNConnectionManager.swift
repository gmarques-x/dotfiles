import Foundation
import Observation

/// Coordinates VPN profiles, connection lifecycle, telemetry polling, and Seamless Mode helper management.
@MainActor
@Observable
public final class VPNConnectionManager {
    public private(set) var config: VPNAppConfig
    public private(set) var state: VPNConnectionState = .disconnected
    public private(set) var toolchain: WireGuardToolchainStatus
    public private(set) var hasConfigLoadError: Bool
    public var selectedProfileID: UUID?
    public var lastError: String?
    public var lastNotice: String?
    public var isInstallingHelper: Bool = false

    public let store: VPNProfileStore
    private let backend: any VPNBackendProtocol
    private var telemetryTask: Task<Void, Never>?
    private var isOperating: Bool = false

    public var onStateChanged: ((VPNConnectionState) -> Void)?

    public init(
        store: VPNProfileStore = VPNProfileStore(),
        backend: any VPNBackendProtocol = WireGuardBackend()
    ) {
        self.store = store
        self.backend = backend

        let loaded = store.load()
        self.config = loaded.config
        self.lastError = loaded.error
        self.hasConfigLoadError = (loaded.error != nil)
        self.toolchain = backend.toolchainStatus()
        self.selectedProfileID = loaded.config.defaultProfileID ?? loaded.config.profiles.first?.id
    }

    // MARK: - Derived Helpers

    public var profiles: [VPNProfile] {
        config.profiles
    }

    public var activeProfile: VPNProfile? {
        guard let activeID = state.activeProfileID else { return nil }
        return config.profiles.first(where: { $0.id == activeID })
    }

    public var selectedProfile: VPNProfile? {
        if let selectedProfileID,
           let found = config.profiles.first(where: { $0.id == selectedProfileID }) {
            return found
        }
        if let defaultID = config.defaultProfileID,
           let found = config.profiles.first(where: { $0.id == defaultID }) {
            return found
        }
        return config.profiles.first
    }

    public var activeTunnelInfo: ActiveTunnelInfo? {
        if case .connected(let info) = state {
            return info
        }
        return nil
    }

    // MARK: - Lifecycle & Reconciliation

    public func refreshToolchain() {
        toolchain = backend.toolchainStatus()
    }

    /// Reconciles in-memory state with active kernel WireGuard tunnels (e.g., on launch or system wake).
    public func reconcileActiveTunnel() async {
        guard !isOperating else { return }
        await reconcileActiveTunnelLocked()
    }

    private func reconcileActiveTunnelLocked() async {
        refreshToolchain()

        for profile in config.profiles {
            if let utun = await backend.detectActiveInterface(interfaceName: profile.interfaceName) {
                let existingStarted: Date
                let existingTelemetry: TunnelTelemetry?
                if case .connected(let current) = state, current.profileID == profile.id {
                    existingStarted = current.connectedAt
                    existingTelemetry = current.telemetry
                } else {
                    existingStarted = profile.lastConnectedAt ?? Date()
                    existingTelemetry = nil
                }

                let telemetry = await backend.fetchTelemetry(
                    interfaceName: profile.interfaceName,
                    utunInterface: utun,
                    previous: existingTelemetry
                )
                let info = ActiveTunnelInfo(
                    profileID: profile.id,
                    interfaceName: profile.interfaceName,
                    utunInterface: utun,
                    connectedAt: existingStarted,
                    telemetry: telemetry
                )
                selectedProfileID = profile.id
                updateState(.connected(info))
                startTelemetryPolling()
                return
            }
        }

        switch state {
        case .connected, .disconnecting:
            stopTelemetryPolling()
            updateState(.disconnected)
        case .disconnected, .connecting, .error:
            break
        }
    }

    /// Connects the default profile if `autoConnectOnLaunch` is enabled and no tunnel is active.
    public func autoConnectIfConfigured() async {
        await reconcileActiveTunnel()
        guard config.autoConnectOnLaunch,
              !state.isConnected,
              !state.isTransitioning,
              let target = selectedProfile else {
            return
        }
        await connect(profileID: target.id)
    }

    public func shutdown() {
        stopTelemetryPolling()
    }

    /// Synchronously disconnects if `disconnectOnQuit` is enabled.
    public func disconnectForQuitIfNeeded() async {
        stopTelemetryPolling()
        guard config.disconnectOnQuit, case .connected = state else { return }
        await disconnect()
    }

    // MARK: - Connect / Disconnect

    public func toggleConnection() async {
        switch state {
        case .connected:
            await disconnect()
        case .disconnected, .error:
            guard let target = selectedProfile else {
                lastError = "Import a WireGuard profile first."
                return
            }
            await connect(profileID: target.id)
        case .connecting, .disconnecting:
            break
        }
    }

    public func connect(profileID: UUID) async {
        guard !isOperating else { return }
        guard let profile = config.profiles.first(where: { $0.id == profileID }) else {
            lastError = "Profile not found."
            return
        }

        isOperating = true
        defer { isOperating = false }

        lastError = nil
        lastNotice = nil
        selectedProfileID = profile.id

        // If another profile is currently connected, tear it down first.
        if case .connected(let active) = state {
            if active.profileID == profile.id {
                await refreshTelemetryOnce()
                return
            }
            if let oldProfile = config.profiles.first(where: { $0.id == active.profileID }) {
                stopTelemetryPolling()
                updateState(.disconnecting(oldProfile.id))
                do {
                    try await backend.disconnect(
                        profile: oldProfile,
                        configFileURL: store.configFileURL(for: oldProfile)
                    )
                } catch {
                    handleFailure(error)
                    await reconcileActiveTunnelLocked()
                    return
                }
            }
        }

        updateState(.connecting(profile.id))

        do {
            let info = try await backend.connect(
                profile: profile,
                configFileURL: store.configFileURL(for: profile)
            )
            if let updated = try? store.markConnected(id: profile.id, at: info.connectedAt, in: config) {
                config = updated
            }
            updateState(.connected(info))
            lastNotice = "Connected to \(profile.displayName)"
            startTelemetryPolling()
        } catch {
            if case WireGuardBackendError.cancelledByUser = error {
                updateState(.disconnected)
                lastNotice = "Authentication cancelled."
            } else {
                handleFailure(error)
                updateState(.error(error.localizedDescription))
            }
        }
    }

    public func disconnect() async {
        guard !isOperating else { return }
        guard case .connected(let active) = state else {
            stopTelemetryPolling()
            updateState(.disconnected)
            return
        }
        guard let profile = config.profiles.first(where: { $0.id == active.profileID }) else {
            stopTelemetryPolling()
            updateState(.disconnected)
            return
        }

        isOperating = true
        defer { isOperating = false }

        stopTelemetryPolling()
        lastError = nil
        lastNotice = nil
        updateState(.disconnecting(profile.id))

        do {
            try await backend.disconnect(
                profile: profile,
                configFileURL: store.configFileURL(for: profile)
            )
            updateState(.disconnected)
            lastNotice = "Disconnected from \(profile.displayName)"
        } catch {
            if case WireGuardBackendError.cancelledByUser = error {
                // Tunnel is still up; restore connected state & polling.
                updateState(.connected(active))
                startTelemetryPolling()
                lastNotice = "Authentication cancelled."
            } else {
                handleFailure(error)
                await reconcileActiveTunnelLocked()
            }
        }
    }

    // MARK: - Profile Management & Import

    public func importPlainProfile(from url: URL, displayName: String? = nil) throws -> VPNProfile {
        let text = try String(contentsOf: url, encoding: .utf8)
        let name = displayName ?? WireGuardConfigParser.suggestedDisplayName(from: url)
        let result = try store.importWireGuardProfile(
            configText: text,
            displayName: name,
            sourcePath: url.path,
            importedFromEncrypted: false,
            into: config
        )
        config = result.updatedConfig
        hasConfigLoadError = false
        selectedProfileID = result.profile.id
        lastError = nil
        lastNotice = "Imported \(result.profile.displayName)"
        return result.profile
    }

    public func importEncryptedProfile(
        from url: URL,
        passphrase: String,
        displayName: String? = nil
    ) throws -> VPNProfile {
        let plaintext = try OpenSSLProfileDecryptor.decryptWireGuardConfig(
            at: url,
            passphrase: passphrase,
            opensslPath: toolchain.opensslPath
        )
        return try finalizeEncryptedImport(
            plaintext: plaintext,
            from: url,
            displayName: displayName
        )
    }

    public func importEncryptedProfileAsync(
        from url: URL,
        passphrase: String,
        displayName: String? = nil
    ) async throws -> VPNProfile {
        let plaintext = try await OpenSSLProfileDecryptor.decryptWireGuardConfigAsync(
            at: url,
            passphrase: passphrase,
            opensslPath: toolchain.opensslPath
        )
        return try finalizeEncryptedImport(
            plaintext: plaintext,
            from: url,
            displayName: displayName
        )
    }

    private func finalizeEncryptedImport(
        plaintext: String,
        from url: URL,
        displayName: String?
    ) throws -> VPNProfile {
        let name = displayName ?? WireGuardConfigParser.suggestedDisplayName(from: url)
        let result = try store.importWireGuardProfile(
            configText: plaintext,
            displayName: name,
            sourcePath: url.path,
            importedFromEncrypted: true,
            into: config
        )
        config = result.updatedConfig
        hasConfigLoadError = false
        selectedProfileID = result.profile.id
        lastError = nil
        lastNotice = "Decrypted & imported \(result.profile.displayName)"
        return result.profile
    }

    public func renameProfile(id: UUID, newName: String) {
        do {
            config = try store.renameProfile(id: id, newName: newName, in: config)
            hasConfigLoadError = false
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func deleteProfile(id: UUID) async {
        guard !state.isTransitioning, !isOperating else {
            lastError = "Cannot delete a profile while connecting or disconnecting."
            return
        }
        if case .connected(let active) = state, active.profileID == id {
            await disconnect()
            if state.isConnected || state.isTransitioning {
                // User cancelled disconnect auth or disconnect left tunnel active; do not delete an active tunnel's config file.
                return
            }
        }

        do {
            let deletedName = config.profiles.first(where: { $0.id == id })?.displayName ?? "Profile"
            config = try store.deleteProfile(id: id, in: config)
            if selectedProfileID == id {
                selectedProfileID = config.defaultProfileID ?? config.profiles.first?.id
            }
            hasConfigLoadError = false
            lastError = nil
            lastNotice = "Removed \(deletedName)"
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func setDefaultProfile(id: UUID) {
        var updated = config
        updated.defaultProfileID = id
        saveConfig(updated)
    }

    /// Syncs `launchAtLogin` with macOS `SMAppService` at startup without overwriting a corrupt `config.json`.
    public func syncLaunchAtLoginOnStartup(isEnabled: Bool) {
        guard !hasConfigLoadError, config.launchAtLogin != isEnabled else { return }
        updateSettings(launchAtLogin: isEnabled)
    }

    public func updateSettings(
        launchAtLogin: Bool? = nil,
        autoConnectOnLaunch: Bool? = nil,
        disconnectOnQuit: Bool? = nil
    ) {
        var updated = config
        if let launchAtLogin { updated.launchAtLogin = launchAtLogin }
        if let autoConnectOnLaunch { updated.autoConnectOnLaunch = autoConnectOnLaunch }
        if let disconnectOnQuit { updated.disconnectOnQuit = disconnectOnQuit }
        saveConfig(updated)
    }

    public func clearBanner() {
        lastError = nil
        lastNotice = nil
    }

    // MARK: - Seamless Mode Helper

    public func installSeamlessHelper() async {
        guard !isInstallingHelper else { return }
        isInstallingHelper = true
        defer { isInstallingHelper = false }

        lastError = nil
        lastNotice = nil
        refreshToolchain()

        do {
            try store.ensureDirectoriesExist()
            try await SeamlessHelperInstaller.install(
                profilesDirectory: store.profilesDirectory,
                toolchain: toolchain
            )
            refreshToolchain()
            if toolchain.seamlessHelperInstalled {
                lastNotice = "Seamless Mode enabled — one-click toggling & live stats active."
                await refreshTelemetryOnce()
            } else {
                lastError = "Helper installed, but passwordless verification failed."
            }
        } catch {
            if case SeamlessHelperError.cancelledByUser = error {
                lastNotice = "Helper installation cancelled."
            } else {
                lastError = error.localizedDescription
            }
        }
    }

    public func uninstallSeamlessHelper() async {
        guard !isInstallingHelper else { return }
        isInstallingHelper = true
        defer { isInstallingHelper = false }

        lastError = nil
        lastNotice = nil

        do {
            try await SeamlessHelperInstaller.uninstall()
            refreshToolchain()
            lastNotice = "Seamless Mode helper removed."
        } catch {
            if case SeamlessHelperError.cancelledByUser = error {
                lastNotice = "Helper removal cancelled."
            } else {
                lastError = error.localizedDescription
            }
        }
    }

    // MARK: - Telemetry Polling

    private func startTelemetryPolling() {
        stopTelemetryPolling()
        telemetryTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let self else { return }
                await self.refreshTelemetryOnce()
            }
        }
    }

    private func stopTelemetryPolling() {
        telemetryTask?.cancel()
        telemetryTask = nil
    }

    private func refreshTelemetryOnce() async {
        guard case .connected(var info) = state else { return }
        let utun: String
        if let known = info.utunInterface {
            utun = known
        } else if let detected = await backend.detectActiveInterface(interfaceName: info.interfaceName) {
            utun = detected
            info.utunInterface = detected
        } else {
            return
        }

        if let telemetry = await backend.fetchTelemetry(
            interfaceName: info.interfaceName,
            utunInterface: utun,
            previous: info.telemetry
        ) {
            info.telemetry = telemetry
            updateState(.connected(info))
        } else {
            // Tunnel dropped externally.
            stopTelemetryPolling()
            updateState(.disconnected)
        }
    }

    private func saveConfig(_ updated: VPNAppConfig) {
        do {
            try store.save(updated)
            config = updated
            hasConfigLoadError = false
            lastError = nil
        } catch {
            lastError = "Failed to save settings: \(error.localizedDescription)"
        }
    }

    private func handleFailure(_ error: Error) {
        lastError = error.localizedDescription
    }

    private func updateState(_ next: VPNConnectionState) {
        let changed = (state != next)
        state = next
        if changed {
            onStateChanged?(next)
        }
    }
}
