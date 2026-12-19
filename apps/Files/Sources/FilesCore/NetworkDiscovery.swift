import Foundation
import NetFS
import Observation

public enum NetworkMountError: LocalizedError, Sendable {
    case invalidAddress(String)
    case unsupportedScheme(String)
    case cancelled
    case mountFailed(Int32)
    case noMountpointReturned

    public var errorDescription: String? {
        switch self {
        case let .invalidAddress(raw):
            return "Invalid server address: “\(raw)”."
        case let .unsupportedScheme(scheme):
            return "Unsupported protocol “\(scheme)”. Use smb://, afp://, nfs://, cifs://, or webdav://."
        case .cancelled:
            return nil
        case let .mountFailed(status):
            let msg = String(cString: strerror(status))
            if !msg.isEmpty && status > 0 {
                return "Could not mount share (\(msg))."
            }
            return "Could not mount share (error \(status))."
        case .noMountpointReturned:
            return "The share mounted, but macOS did not return a mount path."
        }
    }
}

public enum NetworkMountService {
    private static let supportedSchemes: Set<String> = ["smb", "afp", "nfs", "cifs", "http", "https", "webdav"]

    public static func mount(
        address: String,
        username: String? = nil,
        password: String? = nil,
        useGuest: Bool = false
    ) async throws -> URL {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), url.host != nil else {
            throw NetworkMountError.invalidAddress(trimmed)
        }
        guard supportedSchemes.contains(scheme) else {
            throw NetworkMountError.unsupportedScheme(scheme)
        }

        let cleanUser = username?.trimmingCharacters(in: .whitespacesAndNewlines)
        let userCF: CFString? = (useGuest || cleanUser?.isEmpty != false) ? nil : (cleanUser! as CFString)
        let passCF: CFString? = (useGuest || password?.isEmpty != false) ? nil : (password! as CFString)

        return try await withCheckedThrowingContinuation { continuation in
            let openOptions = NSMutableDictionary()
            if useGuest {
                openOptions[kNetFSUseGuestKey as String] = true
            }
            let mountOptions = NSMutableDictionary()
            let queue = DispatchQueue(label: "com.dotfiles.files.netfs", qos: .userInitiated)
            var requestID: AsyncRequestID?

            let immediateStatus = NetFSMountURLAsync(
                url as CFURL,
                nil,
                userCF,
                passCF,
                openOptions as CFMutableDictionary,
                mountOptions as CFMutableDictionary,
                &requestID,
                queue
            ) { status, _, mountpoints in
                if status == ECANCELED || status == -128 {
                    continuation.resume(throwing: NetworkMountError.cancelled)
                    return
                }
                guard status == 0 else {
                    continuation.resume(throwing: NetworkMountError.mountFailed(status))
                    return
                }
                if let array = mountpoints as? [String], let first = array.first, !first.isEmpty {
                    continuation.resume(returning: URL(fileURLWithPath: first, isDirectory: true))
                } else {
                    continuation.resume(throwing: NetworkMountError.noMountpointReturned)
                }
            }

            if immediateStatus != 0 {
                continuation.resume(throwing: NetworkMountError.mountFailed(immediateStatus))
            }
        }
    }
}

public struct NetworkEntry: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case mountedVolume(URL)
        case bonjourHost(host: String, scheme: String, port: Int)
    }

    public let id: String
    public let name: String
    public let kind: Kind
    public let subtitle: String

    public init(id: String, name: String, kind: Kind, subtitle: String) {
        self.id = id
        self.name = name
        self.kind = kind
        self.subtitle = subtitle
    }

    public var mountURL: URL? {
        switch kind {
        case let .mountedVolume(url):
            return url
        case let .bonjourHost(host, scheme, port):
            let defaultPort = (scheme == "smb") ? 445 : (scheme == "afp" ? 548 : 22)
            let portPart = (port > 0 && port != defaultPort) ? ":\(port)" : ""
            return URL(string: "\(scheme)://\(host)\(portPart)")
        }
    }

    public func matchesAddress(_ address: String) -> Bool {
        let normalizedTarget = SavedNetworkShare.normalizeAddress(address).lowercased()
        let normalizedSubtitle = SavedNetworkShare.normalizeAddress(subtitle).lowercased()
        if normalizedSubtitle == normalizedTarget {
            return true
        }
        guard let targetURL = URL(string: normalizedTarget),
              let targetHost = targetURL.host?.lowercased(),
              let subURL = URL(string: normalizedSubtitle),
              let subHost = subURL.host?.lowercased() else {
            return false
        }
        let targetPath = targetURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let subPath = subURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        return targetHost == subHost && !targetPath.isEmpty && targetPath == subPath
    }
}

@MainActor
@Observable
public final class NetworkDiscoveryMonitor: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    public private(set) var mountedShares: [NetworkEntry] = []
    public private(set) var discoveredHosts: [NetworkEntry] = []
    public private(set) var isScanning = false

    @ObservationIgnored private var browsers: [NetServiceBrowser] = []
    @ObservationIgnored private var services: [NetService] = []
    @ObservationIgnored private var hostEntriesByID: [String: NetworkEntry] = [:]
    @ObservationIgnored private var scanTimeoutTask: Task<Void, Never>?

    private static let serviceTypes: [(type: String, scheme: String, label: String)] = [
        ("_smb._tcp.", "smb", "SMB File Server"),
        ("_afpovertcp._tcp.", "afp", "AFP File Server"),
        ("_sftp-ssh._tcp.", "sftp", "SFTP Server")
    ]

    public override init() {
        super.init()
        refreshMountedShares()
    }

    public func refreshMountedShares() {
        let fm = FileManager.default
        guard let urls = fm.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeIsLocalKey, .volumeNameKey, .volumeLocalizedNameKey, .volumeURLForRemountingKey],
            options: []
        ) else {
            mountedShares = []
            return
        }

        var entries: [NetworkEntry] = []
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: [.volumeIsLocalKey, .volumeNameKey, .volumeLocalizedNameKey, .volumeURLForRemountingKey]),
                  values.volumeIsLocal == false else {
                continue
            }
            let name = values.volumeLocalizedName ?? values.volumeName ?? url.lastPathComponent
            let subtitle = values.volumeURLForRemounting?.absoluteString ?? url.path
            entries.append(NetworkEntry(
                id: "mount.\(url.path)",
                name: name,
                kind: .mountedVolume(url),
                subtitle: subtitle
            ))
        }
        mountedShares = entries.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func startScanning() {
        stopScanning()
        refreshMountedShares()
        hostEntriesByID.removeAll()
        discoveredHosts = []
        isScanning = true

        for spec in Self.serviceTypes {
            let browser = NetServiceBrowser()
            browser.delegate = self
            browser.searchForServices(ofType: spec.type, inDomain: "local.")
            browsers.append(browser)
        }

        scanTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, let self else { return }
            self.finishActiveScan()
        }
    }

    public func stopScanning() {
        scanTimeoutTask?.cancel()
        scanTimeoutTask = nil
        finishActiveScan()
    }

    private func finishActiveScan() {
        for browser in browsers {
            browser.stop()
        }
        browsers.removeAll()
        for service in services {
            service.stop()
        }
        services.removeAll()
        isScanning = false
    }

    nonisolated public func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        nonisolated(unsafe) let svc = service
        MainActor.assumeIsolated {
            let serviceName = svc.name
            let serviceType = svc.type
            let scheme: String
            let label: String
            switch serviceType {
            case "_smb._tcp.":
                scheme = "smb"
                label = "SMB File Server"
            case "_afpovertcp._tcp.":
                scheme = "afp"
                label = "AFP File Server"
            default:
                scheme = "sftp"
                label = "SFTP Server"
            }

            let id = "bonjour.\(scheme).\(serviceName)"
            if self.hostEntriesByID[id] == nil {
                self.hostEntriesByID[id] = NetworkEntry(
                    id: id,
                    name: serviceName,
                    kind: .bonjourHost(host: "\(serviceName).local", scheme: scheme, port: 0),
                    subtitle: label
                )
                self.rebuildHostList()
            }
            svc.delegate = self
            self.services.append(svc)
            svc.resolve(withTimeout: 4.0)
        }
    }

    nonisolated public func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        let serviceName = service.name
        let serviceType = service.type
        MainActor.assumeIsolated {
            let scheme = serviceType == "_smb._tcp." ? "smb" : (serviceType == "_afpovertcp._tcp." ? "afp" : "sftp")
            self.hostEntriesByID.removeValue(forKey: "bonjour.\(scheme).\(serviceName)")
            self.rebuildHostList()
        }
    }

    nonisolated public func netServiceDidResolveAddress(_ sender: NetService) {
        let hostName = sender.hostName
        let serviceName = sender.name
        let serviceType = sender.type
        let port = sender.port
        MainActor.assumeIsolated {
            guard let hostName, !hostName.isEmpty else { return }
            let scheme = serviceType == "_smb._tcp." ? "smb" : (serviceType == "_afpovertcp._tcp." ? "afp" : "sftp")
            let label = serviceType == "_smb._tcp." ? "SMB • \(hostName)" : (serviceType == "_afpovertcp._tcp." ? "AFP • \(hostName)" : "SFTP • \(hostName)")

            let id = "bonjour.\(scheme).\(serviceName)"
            let cleanedHost = hostName.hasSuffix(".") ? String(hostName.dropLast()) : hostName
            self.hostEntriesByID[id] = NetworkEntry(
                id: id,
                name: serviceName,
                kind: .bonjourHost(host: cleanedHost, scheme: scheme, port: port),
                subtitle: label
            )
            self.rebuildHostList()
        }
    }

    private func rebuildHostList() {
        discoveredHosts = hostEntriesByID.values.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}
