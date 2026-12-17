import Foundation

public enum WireGuardConfigError: LocalizedError, Equatable, Sendable {
    case emptyContent
    case missingInterfaceSection
    case missingPrivateKey
    case invalidKeyFormat(String)
    case missingPeers

    public var errorDescription: String? {
        switch self {
        case .emptyContent:
            return "The WireGuard configuration file is empty."
        case .missingInterfaceSection:
            return "Missing [Interface] section in WireGuard configuration."
        case .missingPrivateKey:
            return "Missing PrivateKey in [Interface] section."
        case .invalidKeyFormat(let field):
            return "Invalid WireGuard base64 key format for \(field)."
        case .missingPeers:
            return "Configuration must define at least one [Peer] section."
        }
    }
}

/// Parses and validates standard WireGuard `.conf` files without exposing secrets in summary structs.
public enum WireGuardConfigParser {
    private enum Section {
        case none
        case interface
        case peer
    }

    /// Parses a WireGuard configuration string and returns its non-secret `WireGuardProfileSummary`.
    public static func parseSummary(from text: String) throws -> WireGuardProfileSummary {
        let trimmedAll = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAll.isEmpty else {
            throw WireGuardConfigError.emptyContent
        }

        var currentSection: Section = .none
        var sawInterface = false
        var hasPrivateKey = false

        var addresses: [String] = []
        var dnsServers: [String] = []
        var mtu: Int?
        var listenPort: Int?

        var peers: [WireGuardPeerSummary] = []
        var currentPeerPublicKey: String?
        var currentPeerHasPSK = false
        var currentPeerEndpoint: String?
        var currentPeerAllowedIPs: [String] = []
        var currentPeerKeepalive: Int?

        func flushPeer() throws {
            guard currentSection == .peer else { return }
            if let pubKey = currentPeerPublicKey {
                guard isValidWireGuardKey(pubKey) else {
                    throw WireGuardConfigError.invalidKeyFormat("Peer PublicKey")
                }
                peers.append(
                    WireGuardPeerSummary(
                        publicKey: pubKey,
                        hasPresharedKey: currentPeerHasPSK,
                        endpoint: currentPeerEndpoint,
                        allowedIPs: currentPeerAllowedIPs,
                        persistentKeepalive: currentPeerKeepalive
                    )
                )
            }
            currentPeerPublicKey = nil
            currentPeerHasPSK = false
            currentPeerEndpoint = nil
            currentPeerAllowedIPs = []
            currentPeerKeepalive = nil
        }

        let lines = text.components(separatedBy: .newlines)
        for rawLine in lines {
            let withoutComment = stripInlineComment(rawLine)
            let line = withoutComment.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            if line.hasPrefix("[") && line.hasSuffix("]") {
                try flushPeer()
                let header = line.dropFirst().dropLast().trimmingCharacters(in: .whitespaces).lowercased()
                switch header {
                case "interface":
                    currentSection = .interface
                    sawInterface = true
                case "peer":
                    currentSection = .peer
                default:
                    currentSection = .none
                }
                continue
            }

            guard let eqIndex = line.firstIndex(of: "=") else { continue }
            let key = line[..<eqIndex].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: eqIndex)...].trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty else { continue }

            switch currentSection {
            case .interface:
                switch key {
                case "privatekey":
                    guard isValidWireGuardKey(value) else {
                        throw WireGuardConfigError.invalidKeyFormat("PrivateKey")
                    }
                    hasPrivateKey = true
                case "address":
                    addresses.append(contentsOf: splitCSV(value))
                case "dns":
                    dnsServers.append(contentsOf: splitCSV(value))
                case "mtu":
                    mtu = Int(value)
                case "listenport":
                    listenPort = Int(value)
                default:
                    break
                }

            case .peer:
                switch key {
                case "publickey":
                    currentPeerPublicKey = value
                case "presharedkey":
                    guard isValidWireGuardKey(value) else {
                        throw WireGuardConfigError.invalidKeyFormat("PresharedKey")
                    }
                    currentPeerHasPSK = true
                case "endpoint":
                    currentPeerEndpoint = value
                case "allowedips":
                    currentPeerAllowedIPs.append(contentsOf: splitCSV(value))
                case "persistentkeepalive":
                    currentPeerKeepalive = Int(value)
                default:
                    break
                }

            case .none:
                break
            }
        }

        try flushPeer()

        guard sawInterface else {
            throw WireGuardConfigError.missingInterfaceSection
        }
        guard hasPrivateKey else {
            throw WireGuardConfigError.missingPrivateKey
        }
        guard !peers.isEmpty else {
            throw WireGuardConfigError.missingPeers
        }

        return WireGuardProfileSummary(
            addresses: addresses,
            dnsServers: dnsServers,
            mtu: mtu,
            listenPort: listenPort,
            peers: peers
        )
    }

    /// Validates that a string is a 32-byte base64-encoded WireGuard key (44 chars ending with `=`).
    public static func isValidWireGuardKey(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 44, let data = Data(base64Encoded: trimmed) else {
            return false
        }
        return data.count == 32
    }

    /// Derives a `wg-quick`-safe interface name (`^[a-zA-Z0-9_=+.-]{1,15}$`) deduplicated against `existing`.
    public static func sanitizeInterfaceName(from rawName: String, existing: Set<String> = []) -> String {
        var base = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip common suffixes like `.conf.enc`, `.enc`, `.conf`
        for suffix in [".conf.enc", ".enc", ".conf"] {
            if base.lowercased().hasSuffix(suffix) {
                base = String(base.dropLast(suffix.count))
            }
        }

        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_=+.-")
        var cleanedScalars: [Unicode.Scalar] = []
        var lastWasDash = false
        for scalar in base.unicodeScalars {
            if allowed.contains(scalar) {
                if scalar == "." && cleanedScalars.last == "." {
                    continue
                }
                cleanedScalars.append(scalar)
                lastWasDash = (scalar == "-")
            } else if !lastWasDash {
                cleanedScalars.append("-")
                lastWasDash = true
            }
        }

        var candidate = String(String.UnicodeScalarView(cleanedScalars))
            .trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        if candidate.isEmpty {
            candidate = "vpn"
        }

        // Enforce 15-char wg-quick maximum
        let truncated = String(candidate.prefix(15))
        if !existing.contains(truncated) {
            return truncated
        }

        for index in 2...999 {
            let suffix = "-\(index)"
            let prefixLen = max(1, 15 - suffix.count)
            let next = String(candidate.prefix(prefixLen)) + suffix
            if !existing.contains(next) {
                return next
            }
        }

        return "wg-\(UUID().uuidString.prefix(10))"
    }

    /// Derives a friendly display name from a filename (stripping `.conf.enc`, `.conf`, `.enc`).
    public static func suggestedDisplayName(from url: URL) -> String {
        var name = url.lastPathComponent
        for suffix in [".conf.enc", ".enc", ".conf"] {
            if name.lowercased().hasSuffix(suffix) {
                name = String(name.dropLast(suffix.count))
            }
        }
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Home Lab" : cleaned
    }

    private static func stripInlineComment(_ line: String) -> String {
        guard let hashIndex = line.firstIndex(of: "#") else { return line }
        return String(line[..<hashIndex])
    }

    private static func splitCSV(_ value: String) -> [String] {
        value
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
