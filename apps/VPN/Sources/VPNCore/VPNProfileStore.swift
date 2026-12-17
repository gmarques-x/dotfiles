import Foundation

public enum VPNProfileStoreError: LocalizedError, Sendable {
    case profileNotFound(UUID)
    case invalidDisplayName
    case configFileMissing(String)

    public var errorDescription: String? {
        switch self {
        case .profileNotFound:
            return "The selected VPN profile no longer exists."
        case .invalidDisplayName:
            return "Profile name cannot be empty."
        case .configFileMissing(let name):
            return "Stored WireGuard config file for '\(name)' is missing."
        }
    }
}

/// Manages `~/.config/vpn/config.json` and `0600`-protected WireGuard `.conf` files under `~/.config/vpn/profiles/`.
public final class VPNProfileStore: @unchecked Sendable {
    public let baseDirectory: URL
    public let configFileURL: URL
    public let profilesDirectory: URL

    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(
        baseDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) {
        let root = baseDirectory ?? VPNPaths.appConfigDirectory(slug: "vpn")
        self.baseDirectory = root
        self.configFileURL = root.appendingPathComponent("config.json", isDirectory: false)
        self.profilesDirectory = root.appendingPathComponent("profiles", isDirectory: true)
        self.fileManager = fileManager

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    /// Loads persisted configuration, returning defaults if none exists yet.
    /// Never overwrites a corrupt config file on disk.
    public func load() -> (config: VPNAppConfig, error: String?) {
        guard fileManager.fileExists(atPath: configFileURL.path) else {
            return (.default, nil)
        }
        do {
            let data = try Data(contentsOf: configFileURL)
            let decoded = try decoder.decode(VPNAppConfig.self, from: data)
            return (decoded, nil)
        } catch {
            return (.default, "Failed to read config.json: \(error.localizedDescription)")
        }
    }

    /// Atomically persists `VPNAppConfig` to `~/.config/vpn/config.json`.
    public func save(_ config: VPNAppConfig) throws {
        try ensureDirectoriesExist()
        let data = try encoder.encode(config)
        try writeProtectedFile(data: data, to: configFileURL, posixPermissions: 0o600)
    }

    /// Returns the on-disk `.conf` path for a profile.
    public func configFileURL(for profile: VPNProfile) -> URL {
        profilesDirectory.appendingPathComponent("\(profile.interfaceName).conf", isDirectory: false)
    }

    /// Imports a validated plaintext WireGuard `.conf` into `~/.config/vpn/profiles/<iface>.conf` with `0600` permissions.
    public func importWireGuardProfile(
        configText: String,
        displayName: String,
        sourcePath: String? = nil,
        importedFromEncrypted: Bool = false,
        into currentConfig: VPNAppConfig
    ) throws -> (profile: VPNProfile, updatedConfig: VPNAppConfig) {
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw VPNProfileStoreError.invalidDisplayName
        }

        let summary = try WireGuardConfigParser.parseSummary(from: configText)
        try ensureDirectoriesExist()

        let existingNames = Set(currentConfig.profiles.map(\.interfaceName))
        let interfaceName = WireGuardConfigParser.sanitizeInterfaceName(
            from: trimmedName,
            existing: existingNames
        )

        let profile = VPNProfile(
            displayName: trimmedName,
            interfaceName: interfaceName,
            protocolKind: .wireguard,
            sourcePath: sourcePath,
            importedFromEncrypted: importedFromEncrypted,
            importedAt: Date(),
            lastConnectedAt: nil,
            summary: summary
        )

        let destination = configFileURL(for: profile)
        let normalizedText = configText.hasSuffix("\n") ? configText : configText + "\n"
        try writeProtectedFile(
            data: Data(normalizedText.utf8),
            to: destination,
            posixPermissions: 0o600
        )

        var updated = currentConfig
        updated.profiles.append(profile)
        if updated.defaultProfileID == nil {
            updated.defaultProfileID = profile.id
        }
        if let sourcePath {
            let parentDir = URL(fileURLWithPath: sourcePath).deletingLastPathComponent().path
            if !parentDir.isEmpty {
                updated.lastImportDirectory = parentDir
            }
        }
        try save(updated)
        return (profile, updated)
    }

    /// Renames a profile's display name without touching its on-disk `interfaceName`.
    public func renameProfile(
        id: UUID,
        newName: String,
        in currentConfig: VPNAppConfig
    ) throws -> VPNAppConfig {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw VPNProfileStoreError.invalidDisplayName
        }
        guard let index = currentConfig.profiles.firstIndex(where: { $0.id == id }) else {
            throw VPNProfileStoreError.profileNotFound(id)
        }
        var updated = currentConfig
        updated.profiles[index].displayName = trimmed
        try save(updated)
        return updated
    }

    /// Removes a profile and deletes its stored `.conf` file from disk.
    public func deleteProfile(
        id: UUID,
        in currentConfig: VPNAppConfig
    ) throws -> VPNAppConfig {
        guard let index = currentConfig.profiles.firstIndex(where: { $0.id == id }) else {
            throw VPNProfileStoreError.profileNotFound(id)
        }
        let removed = currentConfig.profiles[index]
        let confURL = configFileURL(for: removed)
        if fileManager.fileExists(atPath: confURL.path) {
            try? fileManager.removeItem(at: confURL)
        }

        var updated = currentConfig
        updated.profiles.remove(at: index)
        if updated.defaultProfileID == id {
            updated.defaultProfileID = updated.profiles.first?.id
        }
        try save(updated)
        return updated
    }

    /// Updates `lastConnectedAt` for a profile.
    public func markConnected(
        id: UUID,
        at date: Date = Date(),
        in currentConfig: VPNAppConfig
    ) throws -> VPNAppConfig {
        guard let index = currentConfig.profiles.firstIndex(where: { $0.id == id }) else {
            return currentConfig
        }
        var updated = currentConfig
        updated.profiles[index].lastConnectedAt = date
        try save(updated)
        return updated
    }

    public func ensureDirectoriesExist() throws {
        try fileManager.createDirectory(
            at: baseDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try fileManager.createDirectory(
            at: profilesDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: baseDirectory.path)
        try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: profilesDirectory.path)
    }

    /// Writes a file atomically while guaranteeing it is created with strict `posixPermissions` (e.g. `0600`) from inception.
    private func writeProtectedFile(data: Data, to destination: URL, posixPermissions: Int) throws {
        let dir = destination.deletingLastPathComponent()
        let tempURL = dir.appendingPathComponent(".\(destination.lastPathComponent).tmp.\(UUID().uuidString)")

        let created = fileManager.createFile(
            atPath: tempURL.path,
            contents: data,
            attributes: [.posixPermissions: posixPermissions]
        )
        guard created else {
            throw CocoaError(.fileWriteUnknown)
        }
        do {
            try fileManager.setAttributes([.posixPermissions: posixPermissions], ofItemAtPath: tempURL.path)
            if fileManager.fileExists(atPath: destination.path) {
                _ = try fileManager.replaceItemAt(destination, withItemAt: tempURL)
            } else {
                try fileManager.moveItem(at: tempURL, to: destination)
            }
            try? fileManager.setAttributes([.posixPermissions: posixPermissions], ofItemAtPath: destination.path)
        } catch {
            try? fileManager.removeItem(at: tempURL)
            throw error
        }
    }
}
