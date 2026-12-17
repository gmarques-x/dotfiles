import Foundation

/// Supported VPN backend protocol kinds. Currently WireGuard is implemented;
/// future protocols can plug into `VPNBackendProtocol` without changing UI or storage.
public enum VPNProtocolKind: String, Codable, CaseIterable, Sendable {
    case wireguard

    public var displayName: String {
        switch self {
        case .wireguard: return "WireGuard"
        }
    }

    public var shortBadge: String {
        switch self {
        case .wireguard: return "WG"
        }
    }
}

/// High-level routing posture derived from peer AllowedIPs.
public enum VPNRoutingMode: String, Codable, Equatable, Sendable {
    case fullTunnel
    case splitTunnel

    public var label: String {
        switch self {
        case .fullTunnel: return "Full Tunnel"
        case .splitTunnel: return "Split Tunnel"
        }
    }

    public var compactLabel: String {
        switch self {
        case .fullTunnel: return "FULL"
        case .splitTunnel: return "SPLIT"
        }
    }
}

/// Parsed non-secret summary of a WireGuard configuration suitable for persistence & UI display.
/// Private keys and preshared keys are intentionally excluded from this model.
public struct WireGuardProfileSummary: Codable, Equatable, Sendable {
    public var addresses: [String]
    public var dnsServers: [String]
    public var mtu: Int?
    public var listenPort: Int?
    public var peers: [WireGuardPeerSummary]

    public init(
        addresses: [String] = [],
        dnsServers: [String] = [],
        mtu: Int? = nil,
        listenPort: Int? = nil,
        peers: [WireGuardPeerSummary] = []
    ) {
        self.addresses = addresses
        self.dnsServers = dnsServers
        self.mtu = mtu
        self.listenPort = listenPort
        self.peers = peers
    }

    public var primaryAddress: String? {
        addresses.first
    }

    public var primaryEndpoint: String? {
        peers.first(where: { $0.endpoint != nil })?.endpoint
    }

    public var allAllowedIPs: [String] {
        peers.flatMap(\.allowedIPs)
    }

    public var routingMode: VPNRoutingMode {
        let normalized = allAllowedIPs.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        if normalized.contains("0.0.0.0/0") || normalized.contains("::/0") {
            return .fullTunnel
        }
        return .splitTunnel
    }
}

/// Parsed non-secret peer fields from a `[Peer]` block.
public struct WireGuardPeerSummary: Codable, Equatable, Sendable, Identifiable {
    public var id: String { publicKey }
    public var publicKey: String
    public var hasPresharedKey: Bool
    public var endpoint: String?
    public var allowedIPs: [String]
    public var persistentKeepalive: Int?

    public init(
        publicKey: String,
        hasPresharedKey: Bool = false,
        endpoint: String? = nil,
        allowedIPs: [String] = [],
        persistentKeepalive: Int? = nil
    ) {
        self.publicKey = publicKey
        self.hasPresharedKey = hasPresharedKey
        self.endpoint = endpoint
        self.allowedIPs = allowedIPs
        self.persistentKeepalive = persistentKeepalive
    }
}

/// Metadata for an imported VPN profile stored in `~/.config/vpn/config.json`.
public struct VPNProfile: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var displayName: String
    /// Sanitized 1–15 character interface name matching `wg-quick` requirements (`^[a-zA-Z0-9_=+.-]{1,15}$`).
    public var interfaceName: String
    public var protocolKind: VPNProtocolKind
    /// Optional original file path from which the profile was imported (for display only).
    public var sourcePath: String?
    public var importedFromEncrypted: Bool
    public var importedAt: Date
    public var lastConnectedAt: Date?
    public var summary: WireGuardProfileSummary

    public init(
        id: UUID = UUID(),
        displayName: String,
        interfaceName: String,
        protocolKind: VPNProtocolKind = .wireguard,
        sourcePath: String? = nil,
        importedFromEncrypted: Bool = false,
        importedAt: Date = Date(),
        lastConnectedAt: Date? = nil,
        summary: WireGuardProfileSummary = WireGuardProfileSummary()
    ) {
        self.id = id
        self.displayName = displayName
        self.interfaceName = interfaceName
        self.protocolKind = protocolKind
        self.sourcePath = sourcePath
        self.importedFromEncrypted = importedFromEncrypted
        self.importedAt = importedAt
        self.lastConnectedAt = lastConnectedAt
        self.summary = summary
    }
}

/// Persisted VPN application configuration stored at `~/.config/vpn/config.json`.
public struct VPNAppConfig: Codable, Equatable, Sendable {
    public var version: Int
    public var launchAtLogin: Bool
    public var autoConnectOnLaunch: Bool
    public var disconnectOnQuit: Bool
    public var defaultProfileID: UUID?
    public var lastImportDirectory: String?
    public var profiles: [VPNProfile]

    public init(
        version: Int = 1,
        launchAtLogin: Bool = false,
        autoConnectOnLaunch: Bool = false,
        disconnectOnQuit: Bool = false,
        defaultProfileID: UUID? = nil,
        lastImportDirectory: String? = nil,
        profiles: [VPNProfile] = []
    ) {
        self.version = version
        self.launchAtLogin = launchAtLogin
        self.autoConnectOnLaunch = autoConnectOnLaunch
        self.disconnectOnQuit = disconnectOnQuit
        self.defaultProfileID = defaultProfileID
        self.lastImportDirectory = lastImportDirectory
        self.profiles = profiles
    }

    public static var `default`: VPNAppConfig {
        VPNAppConfig()
    }
}

/// Live telemetry parsed from `wg show <utun> dump` or interface probes.
public struct TunnelTelemetry: Equatable, Sendable {
    public var utunInterface: String
    public var interfacePublicKey: String?
    public var endpoint: String?
    public var latestHandshake: Date?
    public var rxBytes: UInt64
    public var txBytes: UInt64
    public var rxBytesPerSecond: Double
    public var txBytesPerSecond: Double
    public var hasDetailedStats: Bool
    public var sampledAt: Date

    public init(
        utunInterface: String,
        interfacePublicKey: String? = nil,
        endpoint: String? = nil,
        latestHandshake: Date? = nil,
        rxBytes: UInt64 = 0,
        txBytes: UInt64 = 0,
        rxBytesPerSecond: Double = 0,
        txBytesPerSecond: Double = 0,
        hasDetailedStats: Bool = false,
        sampledAt: Date = Date()
    ) {
        self.utunInterface = utunInterface
        self.interfacePublicKey = interfacePublicKey
        self.endpoint = endpoint
        self.latestHandshake = latestHandshake
        self.rxBytes = rxBytes
        self.txBytes = txBytes
        self.rxBytesPerSecond = rxBytesPerSecond
        self.txBytesPerSecond = txBytesPerSecond
        self.hasDetailedStats = hasDetailedStats
        self.sampledAt = sampledAt
    }
}

/// Represents an active tunnel session.
public struct ActiveTunnelInfo: Equatable, Sendable {
    public var profileID: UUID
    public var interfaceName: String
    public var utunInterface: String?
    public var connectedAt: Date
    public var telemetry: TunnelTelemetry?

    public init(
        profileID: UUID,
        interfaceName: String,
        utunInterface: String? = nil,
        connectedAt: Date = Date(),
        telemetry: TunnelTelemetry? = nil
    ) {
        self.profileID = profileID
        self.interfaceName = interfaceName
        self.utunInterface = utunInterface
        self.connectedAt = connectedAt
        self.telemetry = telemetry
    }
}

/// Connection lifecycle state machine for VPN.
public enum VPNConnectionState: Equatable, Sendable {
    case disconnected
    case connecting(UUID)
    case connected(ActiveTunnelInfo)
    case disconnecting(UUID)
    case error(String)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    public var isTransitioning: Bool {
        switch self {
        case .connecting, .disconnecting: return true
        default: return false
        }
    }

    public var activeProfileID: UUID? {
        switch self {
        case .connecting(let id), .disconnecting(let id):
            return id
        case .connected(let info):
            return info.profileID
        case .disconnected, .error:
            return nil
        }
    }

    public var statusLabel: String {
        switch self {
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case .disconnecting: return "Disconnecting…"
        case .error: return "Error"
        }
    }
}

/// Diagnostic snapshot of the local WireGuard toolchain & helper status.
public struct WireGuardToolchainStatus: Equatable, Sendable {
    public var wgQuickPath: String?
    public var wgPath: String?
    public var wireguardGoPath: String?
    public var bashPath: String?
    public var opensslPath: String?
    public var seamlessHelperInstalled: Bool

    public init(
        wgQuickPath: String? = nil,
        wgPath: String? = nil,
        wireguardGoPath: String? = nil,
        bashPath: String? = nil,
        opensslPath: String? = nil,
        seamlessHelperInstalled: Bool = false
    ) {
        self.wgQuickPath = wgQuickPath
        self.wgPath = wgPath
        self.wireguardGoPath = wireguardGoPath
        self.bashPath = bashPath
        self.opensslPath = opensslPath
        self.seamlessHelperInstalled = seamlessHelperInstalled
    }

    public var isReady: Bool {
        wgQuickPath != nil && wgPath != nil && wireguardGoPath != nil && bashPath != nil
    }

    public var missingTools: [String] {
        var missing: [String] = []
        if wgQuickPath == nil { missing.append("wg-quick") }
        if wgPath == nil { missing.append("wg") }
        if wireguardGoPath == nil { missing.append("wireguard-go") }
        if bashPath == nil { missing.append("Homebrew bash") }
        return missing
    }
}

/// Abstract VPN backend interface so future protocols (OpenVPN, IKEv2, etc.) can plug in alongside WireGuard.
public protocol VPNBackendProtocol: Sendable {
    var protocolKind: VPNProtocolKind { get }
    func toolchainStatus() -> WireGuardToolchainStatus
    func connect(profile: VPNProfile, configFileURL: URL) async throws -> ActiveTunnelInfo
    func disconnect(profile: VPNProfile, configFileURL: URL) async throws
    func detectActiveInterface(interfaceName: String) async -> String?
    func fetchTelemetry(interfaceName: String, utunInterface: String, previous: TunnelTelemetry?) async -> TunnelTelemetry?
}

/// Human-friendly formatting helpers for bytes, speeds, handshakes, and durations.
public enum VPNFormatters {
    public static func formatBytes(_ bytes: UInt64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = Double(bytes)
        var index = 0
        while value >= 1024.0 && index < units.count - 1 {
            value /= 1024.0
            index += 1
        }
        if index == 0 {
            return "\(bytes) B"
        }
        return String(format: value >= 100 ? "%.0f %@" : "%.1f %@", value, units[index])
    }

    public static func formatRate(_ bytesPerSecond: Double) -> String {
        let clamped = max(0, bytesPerSecond)
        if clamped < 1024 {
            return String(format: "%.0f B/s", clamped)
        }
        let kb = clamped / 1024.0
        if kb < 1024 {
            return String(format: kb >= 100 ? "%.0f KB/s" : "%.1f KB/s", kb)
        }
        let mb = kb / 1024.0
        return String(format: mb >= 100 ? "%.0f MB/s" : "%.1f MB/s", mb)
    }

    public static func formatDuration(since start: Date, now: Date = Date()) -> String {
        let total = max(0, Int(now.timeIntervalSince(start)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    public static func formatHandshakeAge(_ handshake: Date?, now: Date = Date()) -> String {
        guard let handshake else { return "Pending" }
        let seconds = max(0, Int(now.timeIntervalSince(handshake)))
        if seconds < 5 { return "Just now" }
        if seconds < 60 { return "\(seconds)s ago" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m \(seconds % 60)s ago" }
        let hours = minutes / 60
        return "\(hours)h \(minutes % 60)m ago"
    }
}
