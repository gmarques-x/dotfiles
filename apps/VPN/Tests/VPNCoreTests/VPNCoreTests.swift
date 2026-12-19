import Foundation
import Testing
@testable import VPNCore

private let samplePrivateKey = Data(repeating: 0x11, count: 32).base64EncodedString()
private let samplePublicKey = Data(repeating: 0x22, count: 32).base64EncodedString()
private let samplePresharedKey = Data(repeating: 0x33, count: 32).base64EncodedString()

private var sampleFullTunnelConfig: String {
    """
    # Home lab WireGuard config
    [Interface]
    PrivateKey = \(samplePrivateKey)
    Address = 10.66.66.2/32, fd42:42:42::2/128
    DNS = 10.66.66.1, 1.1.1.1
    MTU = 1420

    [Peer]
    PublicKey = \(samplePublicKey)
    PresharedKey = \(samplePresharedKey)
    Endpoint = vpn.homelab.example:51820 # home gateway
    AllowedIPs = 0.0.0.0/0, ::/0
    PersistentKeepalive = 25
    """
}

private var sampleSplitTunnelConfig: String {
    """
    [Interface]
    PrivateKey = \(samplePrivateKey)
    Address = 10.20.0.5/24
    DNS = 10.20.0.1

    [Peer]
    PublicKey = \(samplePublicKey)
    Endpoint = 203.0.113.10:51820
    AllowedIPs = 10.20.0.0/24, 192.168.50.0/24
    """
}

// MARK: - VPNPaths & Defaults Tests

@Test func pathsResolveXDGAndPrettyHome() {
    let fakeHome = URL(fileURLWithPath: "/Users/alice", isDirectory: true)
    let defaultDir = VPNPaths.appConfigDirectory(slug: "vpn", environment: [:], homeDirectory: fakeHome)
    #expect(defaultDir.path == "/Users/alice/.config/vpn")

    let customDir = VPNPaths.appConfigDirectory(
        slug: "vpn",
        environment: ["XDG_CONFIG_HOME": "/tmp/xdg-cfg"],
        homeDirectory: fakeHome
    )
    #expect(customDir.path == "/tmp/xdg-cfg/vpn")

    #expect(VPNPaths.prettyPath("/Users/alice/.config/vpn/config.json", homePath: "/Users/alice") == "~/.config/vpn/config.json")
    #expect(VPNPaths.prettyPath("/Users/alice", homePath: "/Users/alice") == "~")
    #expect(VPNPaths.prettyPath("/opt/homebrew/bin/wg", homePath: "/Users/alice") == "/opt/homebrew/bin/wg")
}

// MARK: - WireGuardConfigParser Tests

@Test func parseFullTunnelWireGuardConfig() throws {
    let summary = try WireGuardConfigParser.parseSummary(from: sampleFullTunnelConfig)
    #expect(summary.addresses == ["10.66.66.2/32", "fd42:42:42::2/128"])
    #expect(summary.dnsServers == ["10.66.66.1", "1.1.1.1"])
    #expect(summary.mtu == 1420)
    #expect(summary.routingMode == .fullTunnel)
    #expect(summary.primaryEndpoint == "vpn.homelab.example:51820")
    #expect(summary.peers.count == 1)
    #expect(summary.peers[0].hasPresharedKey == true)
    #expect(summary.peers[0].persistentKeepalive == 25)
}

@Test func parseSplitTunnelWireGuardConfig() throws {
    let summary = try WireGuardConfigParser.parseSummary(from: sampleSplitTunnelConfig)
    #expect(summary.routingMode == .splitTunnel)
    #expect(summary.allAllowedIPs == ["10.20.0.0/24", "192.168.50.0/24"])
    #expect(summary.peers[0].hasPresharedKey == false)
}

@Test func rejectMalformedWireGuardConfigs() {
    #expect(throws: WireGuardConfigError.emptyContent) {
        try WireGuardConfigParser.parseSummary(from: "   \n  ")
    }
    #expect(throws: WireGuardConfigError.missingInterfaceSection) {
        try WireGuardConfigParser.parseSummary(from: "[Peer]\nPublicKey = \(samplePublicKey)")
    }
    #expect(throws: WireGuardConfigError.missingPrivateKey) {
        try WireGuardConfigParser.parseSummary(from: "[Interface]\nAddress = 10.0.0.2/32\n[Peer]\nPublicKey = \(samplePublicKey)")
    }
    #expect(throws: WireGuardConfigError.invalidKeyFormat("PrivateKey")) {
        try WireGuardConfigParser.parseSummary(from: "[Interface]\nPrivateKey = not-a-key\n[Peer]\nPublicKey = \(samplePublicKey)")
    }
    #expect(throws: WireGuardConfigError.missingPeers) {
        try WireGuardConfigParser.parseSummary(from: "[Interface]\nPrivateKey = \(samplePrivateKey)")
    }
}

@Test func sanitizeInterfaceNamesEnforcesWgQuickLimits() {
    #expect(WireGuardConfigParser.sanitizeInterfaceName(from: "macbook-air.conf.enc") == "macbook-air")
    #expect(WireGuardConfigParser.sanitizeInterfaceName(from: "My Very Long Home Lab VPN Profile.conf").count <= 15)
    #expect(WireGuardConfigParser.sanitizeInterfaceName(from: "###.conf") == "vpn")

    let dotPair = WireGuardConfigParser.sanitizeInterfaceName(from: "lab..home.conf")
    #expect(dotPair == "lab.home")
    #expect(SeamlessHelperInstaller.isValidInterfaceName(dotPair))

    let multiDots = WireGuardConfigParser.sanitizeInterfaceName(from: "a....b")
    #expect(multiDots == "a.b")
    #expect(SeamlessHelperInstaller.isValidInterfaceName(multiDots))

    let onlyDots = WireGuardConfigParser.sanitizeInterfaceName(from: "...")
    #expect(onlyDots == "vpn")
    #expect(SeamlessHelperInstaller.isValidInterfaceName(onlyDots))

    let first = WireGuardConfigParser.sanitizeInterfaceName(from: "home lab", existing: [])
    #expect(first == "home-lab")

    let second = WireGuardConfigParser.sanitizeInterfaceName(from: "home lab", existing: [first])
    #expect(second == "home-lab-2")

    let longExisting = Set(["abcdefghijklmno"])
    let dedupLong = WireGuardConfigParser.sanitizeInterfaceName(from: "abcdefghijklmnopqr", existing: longExisting)
    #expect(dedupLong.count <= 15)
    #expect(dedupLong == "abcdefghijklm-2")
}

// MARK: - OpenSSLProfileDecryptor Tests

@Test func openSSLRoundTripModernPBKDF2AndLegacy() throws {
    let openssl = try #require(OpenSSLProfileDecryptor.locateOpenSSL())
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("vpn-openssl-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let plainURL = tempDir.appendingPathComponent("lab.conf")
    try Data(sampleSplitTunnelConfig.utf8).write(to: plainURL)

    // Modern PBKDF2 encryption
    let modernEncURL = tempDir.appendingPathComponent("lab-modern.conf.enc")
    let encModern = ProcessRunner.runSync(
        executable: openssl,
        arguments: ["enc", "-aes-256-cbc", "-salt", "-pbkdf2", "-pass", "pass:secret-pass-123", "-in", plainURL.path, "-out", modernEncURL.path]
    )
    #expect(encModern.exitCode == 0)
    #expect(OpenSSLProfileDecryptor.isEncryptedFile(at: modernEncURL) == true)
    #expect(OpenSSLProfileDecryptor.isEncryptedFile(at: plainURL) == false)

    let decryptedModern = try OpenSSLProfileDecryptor.decryptWireGuardConfig(
        at: modernEncURL,
        passphrase: "secret-pass-123",
        opensslPath: openssl
    )
    #expect(decryptedModern.contains("10.20.0.5/24"))

    // Wrong passphrase must fail and leave encrypted file untouched
    let encryptedBytesBefore = try Data(contentsOf: modernEncURL)
    #expect(throws: OpenSSLDecryptError.wrongPassphraseOrUnsupportedCipher) {
        try OpenSSLProfileDecryptor.decryptWireGuardConfig(
            at: modernEncURL,
            passphrase: "wrong-password",
            opensslPath: openssl
        )
    }
    #expect(try Data(contentsOf: modernEncURL) == encryptedBytesBefore)

    // Legacy non-PBKDF2 (-md sha256) encryption
    let legacyEncURL = tempDir.appendingPathComponent("lab-legacy.conf.enc")
    let encLegacy = ProcessRunner.runSync(
        executable: openssl,
        arguments: ["enc", "-aes-256-cbc", "-salt", "-md", "sha256", "-pass", "pass:legacy-pass", "-in", plainURL.path, "-out", legacyEncURL.path]
    )
    #expect(encLegacy.exitCode == 0)

    let decryptedLegacy = try OpenSSLProfileDecryptor.decryptWireGuardConfig(
        at: legacyEncURL,
        passphrase: "legacy-pass",
        opensslPath: openssl
    )
    #expect(decryptedLegacy.contains("10.20.0.5/24"))

    // OWASP 600,000-iteration PBKDF2-SHA256 encrypted via system /usr/bin/openssl (LibreSSL)
    let owaspEncURL = tempDir.appendingPathComponent("lab-owasp-600k.conf.enc")
    let encOwasp = ProcessRunner.runSync(
        executable: "/usr/bin/openssl",
        arguments: ["enc", "-aes-256-cbc", "-pbkdf2", "-iter", "600000", "-md", "sha256", "-pass", "pass:owasp-lab-pass", "-in", plainURL.path, "-out", owaspEncURL.path]
    )
    #expect(encOwasp.exitCode == 0)
    let decryptedOwasp = try OpenSSLProfileDecryptor.decryptWireGuardConfig(
        at: owaspEncURL,
        passphrase: "owasp-lab-pass",
        opensslPath: openssl
    )
    #expect(decryptedOwasp.contains("10.20.0.5/24"))

    // Non-WireGuard encrypted payload must be rejected even with the right passphrase
    let junkPlain = tempDir.appendingPathComponent("notes.txt")
    let junkEnc = tempDir.appendingPathComponent("notes.enc")
    try Data("just some plain notes\n".utf8).write(to: junkPlain)
    let encJunk = ProcessRunner.runSync(
        executable: openssl,
        arguments: ["enc", "-aes-256-cbc", "-salt", "-pbkdf2", "-pass", "pass:notes-pass", "-in", junkPlain.path, "-out", junkEnc.path]
    )
    #expect(encJunk.exitCode == 0)
    #expect(throws: OpenSSLDecryptError.wrongPassphraseOrUnsupportedCipher) {
        try OpenSSLProfileDecryptor.decryptWireGuardConfig(
            at: junkEnc,
            passphrase: "notes-pass",
            opensslPath: openssl
        )
    }
}

@Test @MainActor func openSSLAsyncDecryptAndManagerImportAsync() async throws {
    let openssl = try #require(OpenSSLProfileDecryptor.locateOpenSSL())
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("vpn-async-decrypt-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let plainURL = tempDir.appendingPathComponent("homelab.conf")
    let encURL = tempDir.appendingPathComponent("homelab.conf.enc")
    try Data(sampleSplitTunnelConfig.utf8).write(to: plainURL)

    let encResult = ProcessRunner.runSync(
        executable: openssl,
        arguments: ["enc", "-aes-256-cbc", "-salt", "-pbkdf2", "-pass", "pass:async-secret", "-in", plainURL.path, "-out", encURL.path]
    )
    #expect(encResult.exitCode == 0)

    let decrypted = try await OpenSSLProfileDecryptor.decryptWireGuardConfigAsync(
        at: encURL,
        passphrase: "async-secret",
        opensslPath: openssl
    )
    #expect(decrypted.contains("10.20.0.5/24"))

    let storeDir = tempDir.appendingPathComponent("store", isDirectory: true)
    let manager = VPNConnectionManager(store: VPNProfileStore(baseDirectory: storeDir), backend: MockVPNBackend())

    await #expect(throws: OpenSSLDecryptError.wrongPassphraseOrUnsupportedCipher) {
        try await manager.importEncryptedProfileAsync(
            from: encURL,
            passphrase: "wrong-password",
            displayName: "Home Lab"
        )
    }
    #expect(manager.profiles.isEmpty)

    let profile = try await manager.importEncryptedProfileAsync(
        from: encURL,
        passphrase: "async-secret",
        displayName: "Home Lab"
    )
    #expect(profile.displayName == "Home Lab")
    #expect(profile.importedFromEncrypted == true)
    #expect(manager.profiles.count == 1)
}

// MARK: - VPNProfileStore Tests

@Test func profileStoreDefaultsToVPNConfigAndRecoversOnCorruptJSON() throws {
    let defaultStore = VPNProfileStore()
    let expectedDir = VPNPaths.appConfigDirectory(slug: "vpn")
    #expect(defaultStore.baseDirectory == expectedDir)
    #expect(defaultStore.configFileURL == expectedDir.appendingPathComponent("config.json", isDirectory: false))
    #expect(defaultStore.configFileURL.path.hasSuffix("/vpn/config.json"))
    if ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"]?.isEmpty ?? true {
        #expect(defaultStore.configFileURL.path.hasSuffix("/.config/vpn/config.json"))
    }

    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("vpn-corrupt-store-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let store = VPNProfileStore(baseDirectory: tempDir)
    let corruptPayload = "{ invalid json !!"
    try Data(corruptPayload.utf8).write(to: store.configFileURL)

    let loaded = store.load()
    #expect(loaded.config == .default)
    let loadError = try #require(loaded.error)
    #expect(loadError.contains("Failed to read config.json"))
    // Corrupt file must remain untouched on disk until user fixes or saves.
    #expect(try String(contentsOf: store.configFileURL, encoding: .utf8) == corruptPayload)
}

@Test func profileStoreCRUDPermissionsAndNoSecretLeak() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("vpn-store-test-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let store = VPNProfileStore(baseDirectory: tempDir)
    let initial = store.load()
    #expect(initial.error == nil)
    #expect(initial.config.profiles.isEmpty)

    let imported = try store.importWireGuardProfile(
        configText: sampleFullTunnelConfig,
        displayName: "Home Lab",
        sourcePath: "/tmp/macbook-air.conf.enc",
        importedFromEncrypted: true,
        into: initial.config
    )
    #expect(imported.updatedConfig.profiles.count == 1)
    #expect(imported.updatedConfig.defaultProfileID == imported.profile.id)
    #expect(imported.profile.interfaceName == "Home-Lab")

    // Stored .conf must be 0600 and profiles directory must be 0700
    let confURL = store.configFileURL(for: imported.profile)
    let confAttrs = try FileManager.default.attributesOfItem(atPath: confURL.path)
    let confMode = (confAttrs[.posixPermissions] as? NSNumber)?.intValue
    #expect(confMode == 0o600)

    let dirAttrs = try FileManager.default.attributesOfItem(atPath: store.profilesDirectory.path)
    let dirMode = (dirAttrs[.posixPermissions] as? NSNumber)?.intValue
    #expect(dirMode == 0o700)

    // config.json must never contain the private key or preshared key
    let configJSON = try String(contentsOf: store.configFileURL, encoding: .utf8)
    #expect(!configJSON.contains(samplePrivateKey))
    #expect(!configJSON.contains(samplePresharedKey))

    // Reload, rename, and delete
    let reloaded = store.load()
    #expect(reloaded.error == nil)
    #expect(reloaded.config.profiles.count == 1)

    let renamed = try store.renameProfile(id: imported.profile.id, newName: "Warden Lab", in: reloaded.config)
    #expect(renamed.profiles[0].displayName == "Warden Lab")
    #expect(renamed.profiles[0].interfaceName == "Home-Lab")

    let deleted = try store.deleteProfile(id: imported.profile.id, in: renamed)
    #expect(deleted.profiles.isEmpty)
    #expect(deleted.defaultProfileID == nil)
    #expect(!FileManager.default.fileExists(atPath: confURL.path))
}

// MARK: - WireGuardDumpParser & Formatters Tests

@Test func parseWireGuardDumpAndComputeRates() throws {
    let t0 = Date(timeIntervalSince1970: 1_750_000_000)
    let dump1 = """
    (hidden)\t\(samplePublicKey)\t51820\toff
    \(samplePublicKey)\t(none)\t198.51.100.4:51820\t10.20.0.0/24\t1749999990\t10240\t2048\t25
    """
    let first = try #require(WireGuardDumpParser.parse(dumpOutput: dump1, utunInterface: "utun6", previous: nil, now: t0))
    #expect(first.utunInterface == "utun6")
    #expect(first.endpoint == "198.51.100.4:51820")
    #expect(first.rxBytes == 10240)
    #expect(first.txBytes == 2048)
    #expect(first.rxBytesPerSecond == 0)
    #expect(first.hasDetailedStats == true)

    let t1 = t0.addingTimeInterval(2.0)
    let dump2 = """
    (hidden)\t\(samplePublicKey)\t51820\toff
    \(samplePublicKey)\t(none)\t198.51.100.4:51820\t10.20.0.0/24\t1749999990\t30720\t6144\t25
    """
    let second = try #require(WireGuardDumpParser.parse(dumpOutput: dump2, utunInterface: "utun6", previous: first, now: t1))
    #expect(second.rxBytesPerSecond == 10240.0)
    #expect(second.txBytesPerSecond == 2048.0)

    #expect(VPNFormatters.formatBytes(512) == "512 B")
    #expect(VPNFormatters.formatBytes(1536) == "1.5 KB")
    #expect(VPNFormatters.formatRate(2048) == "2.0 KB/s")
    #expect(VPNFormatters.formatDuration(since: t0, now: t0.addingTimeInterval(3665)) == "1:01:05")
    #expect(VPNFormatters.formatHandshakeAge(t0.addingTimeInterval(-12), now: t0) == "12s ago")
}

// MARK: - SeamlessHelperInstaller Validation Tests

@Test func helperValidationRejectsTraversalAndInjection() throws {
    #expect(SeamlessHelperInstaller.helperPath == "/usr/local/libexec/vpn-wg-helper")
    #expect(SeamlessHelperInstaller.sudoersPath == "/etc/sudoers.d/vpn")

    #expect(SeamlessHelperInstaller.isValidInterfaceName("macbook-air") == true)
    #expect(SeamlessHelperInstaller.isValidInterfaceName("lab_01.wg") == true)
    #expect(SeamlessHelperInstaller.isValidInterfaceName("../etc/passwd") == false)
    #expect(SeamlessHelperInstaller.isValidInterfaceName("foo..bar") == false)
    #expect(SeamlessHelperInstaller.isValidInterfaceName("a/b") == false)
    #expect(SeamlessHelperInstaller.isValidInterfaceName("has space") == false)
    #expect(SeamlessHelperInstaller.isValidInterfaceName("") == false)
    #expect(SeamlessHelperInstaller.isValidInterfaceName("1234567890123456") == false)

    #expect(SeamlessHelperInstaller.isValidUtunName("utun4") == true)
    #expect(SeamlessHelperInstaller.isValidUtunName("utun12") == true)
    #expect(SeamlessHelperInstaller.isValidUtunName("utun") == false)
    #expect(SeamlessHelperInstaller.isValidUtunName("utun12345") == false)
    #expect(SeamlessHelperInstaller.isValidUtunName("utun4;rm") == false)
    #expect(SeamlessHelperInstaller.isValidUtunName("en0") == false)

    let rule = try SeamlessHelperInstaller.renderSudoersRule(username: "alice")
    #expect(rule == "alice ALL=(root) NOPASSWD: /usr/local/libexec/vpn-wg-helper\n")

    #expect(throws: SeamlessHelperError.invalidUsername) {
        try SeamlessHelperInstaller.renderSudoersRule(username: "alice ALL=(ALL)")
    }

    // Smoke-test rendered helper script execution (version + rejecting traversal)
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("vpn-helper-script-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let scriptURL = tempDir.appendingPathComponent("helper.sh")
    let script = SeamlessHelperInstaller.renderHelperScript(
        profilesDirectoryPath: tempDir.path,
        bashPath: "/opt/homebrew/bin/bash",
        wgQuickPath: "/opt/homebrew/bin/wg-quick",
        wgPath: "/opt/homebrew/bin/wg"
    )
    let forbiddenApp = "ar" + "vpn"
    let forbiddenBrand = "ar" + "gon"
    #expect(!script.localizedCaseInsensitiveContains(forbiddenApp))
    #expect(!script.localizedCaseInsensitiveContains(forbiddenBrand))
    #expect(script.contains("# VPN locked-down WireGuard helper"))
    #expect(script.contains("export LC_ALL=C"))

    try Data(script.utf8).write(to: scriptURL)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

    let ver = ProcessRunner.runSync(executable: scriptURL.path, arguments: ["version"])
    #expect(ver.exitCode == 0)
    #expect(ver.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == SeamlessHelperInstaller.helperVersion)

    let bad = ProcessRunner.runSync(executable: scriptURL.path, arguments: ["up", "../evil"])
    #expect(bad.exitCode == 2)

    let badResolve = ProcessRunner.runSync(executable: scriptURL.path, arguments: ["resolve", "../evil"])
    #expect(badResolve.exitCode == 2)
    #expect(script.contains("resolve)"))
}

// MARK: - VPNConnectionManager State Machine Tests

private final class MockVPNBackend: VPNBackendProtocol, @unchecked Sendable {
    let protocolKind: VPNProtocolKind = .wireguard
    var activeInterfaces: [String: String] = [:]
    var cancelNextConnect = false
    var nextDisconnectError: Error?
    var keepInterfaceActiveOnDisconnectError = false
    var connectedCalls: [String] = []
    var disconnectedCalls: [String] = []
    var pauseNextConnect = false
    var pauseNextDisconnect = false
    private var connectStartedContinuation: CheckedContinuation<Void, Never>?
    private var connectReleaseContinuation: CheckedContinuation<Void, Never>?
    private var disconnectStartedContinuation: CheckedContinuation<Void, Never>?
    private var disconnectReleaseContinuation: CheckedContinuation<Void, Never>?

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

    func waitUntilDisconnectStarts() async {
        await withCheckedContinuation { cont in
            disconnectStartedContinuation = cont
        }
    }

    func releasePausedDisconnect() {
        disconnectReleaseContinuation?.resume()
        disconnectReleaseContinuation = nil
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
        if cancelNextConnect {
            cancelNextConnect = false
            throw WireGuardBackendError.cancelledByUser
        }
        connectedCalls.append(profile.interfaceName)
        let utun = "utun9"
        activeInterfaces[profile.interfaceName] = utun
        return ActiveTunnelInfo(
            profileID: profile.id,
            interfaceName: profile.interfaceName,
            utunInterface: utun,
            connectedAt: Date(),
            telemetry: TunnelTelemetry(utunInterface: utun, rxBytes: 100, txBytes: 50, hasDetailedStats: true)
        )
    }

    func disconnect(profile: VPNProfile, configFileURL: URL) async throws {
        if pauseNextDisconnect {
            pauseNextDisconnect = false
            await withCheckedContinuation { cont in
                disconnectReleaseContinuation = cont
                disconnectStartedContinuation?.resume()
                disconnectStartedContinuation = nil
            }
        }
        disconnectedCalls.append(profile.interfaceName)
        if let err = nextDisconnectError {
            nextDisconnectError = nil
            if !keepInterfaceActiveOnDisconnectError {
                activeInterfaces.removeValue(forKey: profile.interfaceName)
            }
            throw err
        }
        activeInterfaces.removeValue(forKey: profile.interfaceName)
    }

    func detectActiveInterface(interfaceName: String) async -> String? {
        activeInterfaces[interfaceName]
    }

    func fetchTelemetry(interfaceName: String, utunInterface: String, previous: TunnelTelemetry?) async -> TunnelTelemetry? {
        guard activeInterfaces[interfaceName] == utunInterface else { return nil }
        return TunnelTelemetry(utunInterface: utunInterface, rxBytes: 200, txBytes: 100, hasDetailedStats: true)
    }
}

@Test @MainActor func connectionManagerConnectSwitchCancelAndDisconnect() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("vpn-manager-test-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let store = VPNProfileStore(baseDirectory: tempDir)
    let backend = MockVPNBackend()
    let manager = VPNConnectionManager(store: store, backend: backend)

    let confA = tempDir.appendingPathComponent("lab-a.conf")
    let confB = tempDir.appendingPathComponent("lab-b.conf")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    try Data(sampleSplitTunnelConfig.utf8).write(to: confA)
    try Data(sampleFullTunnelConfig.utf8).write(to: confB)

    let profileA = try manager.importPlainProfile(from: confA, displayName: "Lab A")
    let profileB = try manager.importPlainProfile(from: confB, displayName: "Lab B")

    // Cancelled auth returns cleanly to disconnected
    backend.cancelNextConnect = true
    await manager.connect(profileID: profileA.id)
    #expect(manager.state == .disconnected)

    // Connect to A
    await manager.connect(profileID: profileA.id)
    #expect(manager.state.isConnected == true)
    #expect(manager.activeProfile?.id == profileA.id)
    #expect(backend.connectedCalls == [profileA.interfaceName])

    // Switch to B disconnects A first
    await manager.connect(profileID: profileB.id)
    #expect(manager.state.isConnected == true)
    #expect(manager.activeProfile?.id == profileB.id)
    #expect(backend.disconnectedCalls == [profileA.interfaceName])
    #expect(backend.connectedCalls == [profileA.interfaceName, profileB.interfaceName])

    // Disconnect cleanly
    await manager.disconnect()
    #expect(manager.state == .disconnected)
    #expect(backend.disconnectedCalls == [profileA.interfaceName, profileB.interfaceName])
}

@Test @MainActor func connectionManagerRecoversFromDisconnectErrorsWithoutWedging() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("vpn-disconnect-error-test-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let store = VPNProfileStore(baseDirectory: tempDir)
    let backend = MockVPNBackend()
    let manager = VPNConnectionManager(store: store, backend: backend)

    let confA = tempDir.appendingPathComponent("lab-a.conf")
    let confB = tempDir.appendingPathComponent("lab-b.conf")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    try Data(sampleSplitTunnelConfig.utf8).write(to: confA)
    try Data(sampleFullTunnelConfig.utf8).write(to: confB)

    let profileA = try manager.importPlainProfile(from: confA, displayName: "Lab A")
    let profileB = try manager.importPlainProfile(from: confB, displayName: "Lab B")

    // Case 1: disconnect throws when kernel tunnel has already gone down -> resets to .disconnected
    await manager.connect(profileID: profileA.id)
    #expect(manager.state.isConnected == true)

    backend.keepInterfaceActiveOnDisconnectError = false
    backend.nextDisconnectError = WireGuardBackendError.commandFailed("boom")
    await manager.disconnect()
    #expect(manager.state == .disconnected)
    #expect(manager.state.isTransitioning == false)
    #expect(manager.lastError == "boom")

    // Case 2: disconnect throws while kernel tunnel is still active -> reconciles back to .connected
    await manager.connect(profileID: profileA.id)
    #expect(manager.state.isConnected == true)

    backend.keepInterfaceActiveOnDisconnectError = true
    backend.nextDisconnectError = WireGuardBackendError.commandFailed("still up")
    await manager.disconnect()
    #expect(manager.state.isConnected == true)
    #expect(manager.state.isTransitioning == false)
    #expect(manager.activeProfile?.id == profileA.id)
    #expect(manager.lastError == "still up")

    // Case 3: switching profiles fails on teardown of A while tunnel drops -> resets to .disconnected
    backend.keepInterfaceActiveOnDisconnectError = false
    backend.nextDisconnectError = WireGuardBackendError.commandFailed("switch teardown failed")
    await manager.connect(profileID: profileB.id)
    #expect(manager.state == .disconnected)
    #expect(manager.state.isTransitioning == false)
    #expect(manager.lastError == "switch teardown failed")
}

@Test @MainActor func connectionManagerRecoversGracefullyFromCorruptConfig() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("vpn-manager-corrupt-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let store = VPNProfileStore(baseDirectory: tempDir)
    let corruptPayload = "not-json"
    try Data(corruptPayload.utf8).write(to: store.configFileURL)

    let manager = VPNConnectionManager(store: store, backend: MockVPNBackend())
    #expect(manager.config == .default)
    #expect(manager.hasConfigLoadError == true)
    #expect(manager.lastError?.contains("Failed to read config.json") == true)
    #expect(manager.state == .disconnected)

    // Startup Launch at Login sync must NOT overwrite a corrupt config.json
    manager.syncLaunchAtLoginOnStartup(isEnabled: true)
    #expect(manager.config.launchAtLogin == false)
    #expect(manager.lastError?.contains("Failed to read config.json") == true)
    #expect(try String(contentsOf: store.configFileURL, encoding: .utf8) == corruptPayload)

    // Valid config does sync launchAtLogin on startup
    let validDir = tempDir.appendingPathComponent("valid", isDirectory: true)
    let validStore = VPNProfileStore(baseDirectory: validDir)
    try validStore.save(VPNAppConfig(launchAtLogin: false))
    let validManager = VPNConnectionManager(store: validStore, backend: MockVPNBackend())
    #expect(validManager.hasConfigLoadError == false)
    validManager.syncLaunchAtLoginOnStartup(isEnabled: true)
    #expect(validManager.config.launchAtLogin == true)
    #expect(validStore.load().config.launchAtLogin == true)
}

@Test @MainActor func connectionManagerRefusesProfileDeletionWhileTransitioning() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("vpn-delete-transition-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let store = VPNProfileStore(baseDirectory: tempDir)
    let backend = MockVPNBackend()
    let manager = VPNConnectionManager(store: store, backend: backend)

    let confA = tempDir.appendingPathComponent("lab-a.conf")
    try Data(sampleSplitTunnelConfig.utf8).write(to: confA)
    let profileA = try manager.importPlainProfile(from: confA, displayName: "Lab A")
    let storedConfURL = store.configFileURL(for: profileA)
    #expect(FileManager.default.fileExists(atPath: storedConfURL.path))

    // Deleting during .connecting must be refused without mutating profiles or deleting .conf
    backend.pauseNextConnect = true
    let connectWait = Task { await backend.waitUntilConnectStarts() }
    let connectTask = Task { await manager.connect(profileID: profileA.id) }
    await connectWait.value

    #expect(manager.state == .connecting(profileA.id))
    await manager.deleteProfile(id: profileA.id)
    #expect(manager.lastError == "Cannot delete a profile while connecting or disconnecting.")
    #expect(manager.config.profiles.map(\.id) == [profileA.id])
    #expect(FileManager.default.fileExists(atPath: storedConfURL.path))

    backend.releasePausedConnect()
    await connectTask.value
    #expect(manager.state.isConnected == true)

    // Deleting during .disconnecting must also be refused without mutating profiles or deleting .conf
    backend.pauseNextDisconnect = true
    let disconnectWait = Task { await backend.waitUntilDisconnectStarts() }
    let disconnectTask = Task { await manager.disconnect() }
    await disconnectWait.value

    #expect(manager.state == .disconnecting(profileA.id))
    await manager.deleteProfile(id: profileA.id)
    #expect(manager.lastError == "Cannot delete a profile while connecting or disconnecting.")
    #expect(manager.config.profiles.map(\.id) == [profileA.id])
    #expect(FileManager.default.fileExists(atPath: storedConfURL.path))

    backend.releasePausedDisconnect()
    await disconnectTask.value
    #expect(manager.state == .disconnected)

    // Once settled, deletion succeeds cleanly
    await manager.deleteProfile(id: profileA.id)
    #expect(manager.config.profiles.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: storedConfURL.path))
}

@Test @MainActor func connectionManagerDisconnectForQuitHonorsConfigSetting() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("vpn-quit-disconnect-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let store = VPNProfileStore(baseDirectory: tempDir)
    let backend = MockVPNBackend()
    let manager = VPNConnectionManager(store: store, backend: backend)

    let conf = tempDir.appendingPathComponent("lab-quit.conf")
    try Data(sampleSplitTunnelConfig.utf8).write(to: conf)
    let profile = try manager.importPlainProfile(from: conf, displayName: "Lab Quit")

    await manager.connect(profileID: profile.id)
    #expect(manager.state.isConnected == true)

    manager.updateSettings(disconnectOnQuit: false)
    await manager.disconnectForQuitIfNeeded()
    #expect(manager.state.isConnected == true)
    #expect(backend.disconnectedCalls.isEmpty)

    manager.updateSettings(disconnectOnQuit: true)
    await manager.disconnectForQuitIfNeeded()
    #expect(manager.state == .disconnected)
    #expect(backend.disconnectedCalls == [profile.interfaceName])
}

@Test func wireGuardBackendDetectsUnreadableRootOwnedNameFilesAndParsesWgQuickOutput() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("vpn-run-dir-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer {
        // Restore permissions before cleanup
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempDir.appendingPathComponent("macbook-air.name").path)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempDir.appendingPathComponent("office.name").path)
        try? FileManager.default.removeItem(at: tempDir)
    }

    let nameFile = tempDir.appendingPathComponent("macbook-air.name")
    let sockFile = tempDir.appendingPathComponent("utun4.sock")
    try Data("utun4\n".utf8).write(to: nameFile)
    try Data().write(to: sockFile)

    // 1. Readable .name file resolves directly
    let direct = await WireGuardBackend.resolveUtunName(
        interfaceName: "macbook-air",
        runDirectory: tempDir.path,
        privilegedResolver: { _ in nil }
    )
    #expect(direct == "utun4")

    // 2. Unreadable 0000 (simulating 0400 root:daemon) falls back to sole utun*.sock in run directory
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: nameFile.path)
    let fallbackSingle = await WireGuardBackend.resolveUtunName(
        interfaceName: "macbook-air",
        runDirectory: tempDir.path,
        privilegedResolver: { _ in nil }
    )
    #expect(fallbackSingle == "utun4")

    // 3. Multiple tunnels with unreadable .name: refuses to guess without privileged resolver,
    //    and succeeds when privileged resolver (v2 helper `resolve`) returns the utun
    let secondName = tempDir.appendingPathComponent("office.name")
    let secondSock = tempDir.appendingPathComponent("utun5.sock")
    try Data("utun5\n".utf8).write(to: secondName)
    try Data().write(to: secondSock)
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: secondName.path)

    let ambiguous = await WireGuardBackend.resolveUtunName(
        interfaceName: "macbook-air",
        runDirectory: tempDir.path,
        privilegedResolver: { _ in nil }
    )
    #expect(ambiguous == nil)

    let viaHelper = await WireGuardBackend.resolveUtunName(
        interfaceName: "macbook-air",
        runDirectory: tempDir.path,
        privilegedResolver: { iface in iface == "macbook-air" ? "utun4" : nil }
    )
    #expect(viaHelper == "utun4")

    // 4. shouldAttemptDisconnect must stay true whenever .name exists on disk even if unreadable
    #expect(WireGuardBackend.shouldAttemptDisconnect(detectedUtun: nil, interfaceName: "macbook-air", runDirectory: tempDir.path) == true)
    #expect(WireGuardBackend.shouldAttemptDisconnect(detectedUtun: nil, interfaceName: "nonexistent", runDirectory: tempDir.path) == false)
    #expect(WireGuardBackend.shouldAttemptDisconnect(detectedUtun: "utun4", interfaceName: "nonexistent", runDirectory: tempDir.path) == true)

    // 5. Parse utun name from wg-quick up stdout/stderr
    let wgOut = """
    [#] wireguard-go utun
    [+] Interface for macbook-air is utun4
    [#] wg setconf utun4 /dev/fd/63
    """
    #expect(WireGuardBackend.parseUtunFromWgQuickOutput(wgOut, interfaceName: "macbook-air") == "utun4")
    #expect(WireGuardBackend.parseUtunFromWgQuickOutput(wgOut, interfaceName: "other") == nil)
}
