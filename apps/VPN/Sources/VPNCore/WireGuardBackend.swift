import Foundation

public enum WireGuardBackendError: LocalizedError, Sendable {
    case missingToolchain([String])
    case configFileMissing(String)
    case invalidInterfaceName(String)
    case cancelledByUser
    case commandFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingToolchain(let tools):
            return "Missing WireGuard dependencies: \(tools.joined(separator: ", ")). Install via Homebrew: brew install wireguard-tools bash"
        case .configFileMissing(let path):
            return "WireGuard profile file not found at \(path)."
        case .invalidInterfaceName(let name):
            return "Invalid WireGuard interface name '\(name)'."
        case .cancelledByUser:
            return "Administrator authentication was cancelled."
        case .commandFailed(let detail):
            return detail
        }
    }
}

/// WireGuard backend implementation driving Homebrew's `wg-quick` + `wireguard-go`
/// with automatic seamless helper support and native macOS admin prompt fallback.
public final class WireGuardBackend: VPNBackendProtocol, @unchecked Sendable {
    public static let wireGuardRunDirectory = "/var/run/wireguard"

    public let protocolKind: VPNProtocolKind = .wireguard

    public init() {}

    public func toolchainStatus() -> WireGuardToolchainStatus {
        WireGuardToolchainStatus(
            wgQuickPath: firstExecutable(["/opt/homebrew/bin/wg-quick", "/usr/local/bin/wg-quick"]),
            wgPath: firstExecutable(["/opt/homebrew/bin/wg", "/usr/local/bin/wg"]),
            wireguardGoPath: firstExecutable(["/opt/homebrew/bin/wireguard-go", "/usr/local/bin/wireguard-go"]),
            bashPath: firstModernBash(),
            opensslPath: OpenSSLProfileDecryptor.locateOpenSSL(),
            seamlessHelperInstalled: SeamlessHelperInstaller.isInstalled()
        )
    }

    public func connect(profile: VPNProfile, configFileURL: URL) async throws -> ActiveTunnelInfo {
        let status = toolchainStatus()
        guard status.isReady else {
            throw WireGuardBackendError.missingToolchain(status.missingTools)
        }
        guard SeamlessHelperInstaller.isValidInterfaceName(profile.interfaceName) else {
            throw WireGuardBackendError.invalidInterfaceName(profile.interfaceName)
        }
        guard FileManager.default.fileExists(atPath: configFileURL.path) else {
            throw WireGuardBackendError.configFileMissing(configFileURL.path)
        }

        // If already up externally, attach cleanly instead of failing with "already exists".
        if let existingUtun = await detectActiveInterface(interfaceName: profile.interfaceName) {
            let telemetry = await fetchTelemetry(
                interfaceName: profile.interfaceName,
                utunInterface: existingUtun,
                previous: nil
            )
            return ActiveTunnelInfo(
                profileID: profile.id,
                interfaceName: profile.interfaceName,
                utunInterface: existingUtun,
                connectedAt: Date(),
                telemetry: telemetry
            )
        }

        let result: ProcessResult
        if status.seamlessHelperInstalled {
            result = await ProcessRunner.run(
                executable: "/usr/bin/sudo",
                arguments: ["-n", SeamlessHelperInstaller.helperPath, "up", profile.interfaceName]
            )
        } else {
            guard let bash = status.bashPath, let wgQuick = status.wgQuickPath else {
                throw WireGuardBackendError.missingToolchain(status.missingTools)
            }
            let cmd = "export PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin; " +
                "\(SeamlessHelperInstaller.shellSingleQuote(bash)) " +
                "\(SeamlessHelperInstaller.shellSingleQuote(wgQuick)) up " +
                "\(SeamlessHelperInstaller.shellSingleQuote(configFileURL.path))"
            result = await ProcessRunner.runWithAdminPrivileges(shellCommand: cmd)
        }

        if result.exitCode != 0 {
            throw classifyError(result)
        }

        let detectedUtun = await detectActiveInterface(interfaceName: profile.interfaceName)
        let utun = detectedUtun ?? Self.parseUtunFromWgQuickOutput(
            result.stdout + "\n" + result.stderr,
            interfaceName: profile.interfaceName
        )
        let telemetry: TunnelTelemetry?
        if let utun {
            telemetry = await fetchTelemetry(
                interfaceName: profile.interfaceName,
                utunInterface: utun,
                previous: nil
            )
        } else {
            telemetry = nil
        }

        return ActiveTunnelInfo(
            profileID: profile.id,
            interfaceName: profile.interfaceName,
            utunInterface: utun,
            connectedAt: Date(),
            telemetry: telemetry
        )
    }

    public func disconnect(profile: VPNProfile, configFileURL: URL) async throws {
        let status = toolchainStatus()
        guard status.isReady else {
            throw WireGuardBackendError.missingToolchain(status.missingTools)
        }
        guard SeamlessHelperInstaller.isValidInterfaceName(profile.interfaceName) else {
            throw WireGuardBackendError.invalidInterfaceName(profile.interfaceName)
        }

        // If already torn down externally, succeed cleanly.
        // Check both resolved utun AND on-disk .name existence because wg-quick writes
        // /var/run/wireguard/<iface>.name with mode 0400 (root-only readable).
        let detectedUtun = await detectActiveInterface(interfaceName: profile.interfaceName)
        if !Self.shouldAttemptDisconnect(detectedUtun: detectedUtun, interfaceName: profile.interfaceName) {
            return
        }

        let result: ProcessResult
        if status.seamlessHelperInstalled {
            result = await ProcessRunner.run(
                executable: "/usr/bin/sudo",
                arguments: ["-n", SeamlessHelperInstaller.helperPath, "down", profile.interfaceName]
            )
        } else {
            guard let bash = status.bashPath, let wgQuick = status.wgQuickPath else {
                throw WireGuardBackendError.missingToolchain(status.missingTools)
            }
            let target = FileManager.default.fileExists(atPath: configFileURL.path)
                ? configFileURL.path
                : profile.interfaceName
            let cmd = "export PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin; " +
                "\(SeamlessHelperInstaller.shellSingleQuote(bash)) " +
                "\(SeamlessHelperInstaller.shellSingleQuote(wgQuick)) down " +
                "\(SeamlessHelperInstaller.shellSingleQuote(target))"
            result = await ProcessRunner.runWithAdminPrivileges(shellCommand: cmd)
        }

        if result.exitCode != 0 {
            let combined = (result.stderr + "\n" + result.stdout).lowercased()
            if combined.contains("is not a wireguard interface") {
                return
            }
            throw classifyError(result)
        }
    }

    /// Returns true when a disconnect command should be executed (either the active utun was
    /// resolved or `/var/run/wireguard/<interfaceName>.name` still exists on disk even if unreadable).
    public static func shouldAttemptDisconnect(
        detectedUtun: String?,
        interfaceName: String,
        runDirectory: String = wireGuardRunDirectory
    ) -> Bool {
        if detectedUtun != nil {
            return true
        }
        guard SeamlessHelperInstaller.isValidInterfaceName(interfaceName) else {
            return false
        }
        let nameFile = (runDirectory as NSString).appendingPathComponent("\(interfaceName).name")
        return FileManager.default.fileExists(atPath: nameFile)
    }

    /// Parses `[+] Interface for <interfaceName> is <utunX>` from `wg-quick up` output.
    public static func parseUtunFromWgQuickOutput(_ output: String, interfaceName: String) -> String? {
        guard SeamlessHelperInstaller.isValidInterfaceName(interfaceName) else { return nil }
        let marker = "Interface for \(interfaceName) is "
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard let range = line.range(of: marker) else { continue }
            let candidate = line[range.upperBound...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .split(whereSeparator: \.isWhitespace)
                .first
                .map(String.init)
            if let candidate, SeamlessHelperInstaller.isValidUtunName(candidate) {
                return candidate
            }
        }
        return nil
    }

    /// Resolves `<interfaceName>` → `utunX` even when `/var/run/wireguard/<interfaceName>.name`
    /// has mode `0400` (`root:daemon`), trying direct read, then the privileged helper's `resolve`
    /// subcommand (v2+), then unambiguous single-tunnel `.sock` matching in `/var/run/wireguard`.
    public static func resolveUtunName(
        interfaceName: String,
        runDirectory: String = wireGuardRunDirectory,
        privilegedResolver: @escaping @Sendable (String) async -> String?
    ) async -> String? {
        guard SeamlessHelperInstaller.isValidInterfaceName(interfaceName) else { return nil }
        let nameFile = (runDirectory as NSString).appendingPathComponent("\(interfaceName).name")

        if let raw = try? String(contentsOfFile: nameFile, encoding: .utf8) {
            let utun = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if SeamlessHelperInstaller.isValidUtunName(utun) {
                return utun
            }
        }

        let fm = FileManager.default
        guard fm.fileExists(atPath: nameFile) else {
            return nil
        }

        if let resolved = await privilegedResolver(interfaceName) {
            let utun = resolved.trimmingCharacters(in: .whitespacesAndNewlines)
            if SeamlessHelperInstaller.isValidUtunName(utun) {
                return utun
            }
        }

        // Unambiguous non-root fallback: /var/run/wireguard is 0755, so when <iface>.name is the
        // only .name entry and there is a single utun*.sock, they belong to the same tunnel.
        if let entries = try? fm.contentsOfDirectory(atPath: runDirectory) {
            let nameFiles = entries.filter { $0.hasSuffix(".name") }
            if nameFiles == ["\(interfaceName).name"] {
                let utunSocks = entries.compactMap { entry -> String? in
                    guard entry.hasSuffix(".sock") else { return nil }
                    let stem = String(entry.dropLast(5))
                    return SeamlessHelperInstaller.isValidUtunName(stem) ? stem : nil
                }
                if utunSocks.count == 1 {
                    return utunSocks[0]
                }
            }
        }

        return nil
    }

    /// Detects whether `<interfaceName>` is currently active on macOS and returns its `utunX` device name.
    public func detectActiveInterface(interfaceName: String) async -> String? {
        guard SeamlessHelperInstaller.isValidInterfaceName(interfaceName) else { return nil }

        let utun = await Self.resolveUtunName(interfaceName: interfaceName) { iface in
            guard SeamlessHelperInstaller.supportsResolveSubcommand() else { return nil }
            let result = await ProcessRunner.run(
                executable: "/usr/bin/sudo",
                arguments: ["-n", SeamlessHelperInstaller.helperPath, "resolve", iface]
            )
            guard result.exitCode == 0 else { return nil }
            return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let utun else {
            return nil
        }

        // Verify the utun device actually exists in the kernel network stack.
        let ifconfig = await ProcessRunner.run(executable: "/sbin/ifconfig", arguments: [utun])
        guard ifconfig.exitCode == 0 else { return nil }

        // If seamless helper is installed, also verify wireguard-go is still attached to that utun.
        if SeamlessHelperInstaller.isInstalled() {
            let active = await ProcessRunner.run(
                executable: "/usr/bin/sudo",
                arguments: ["-n", SeamlessHelperInstaller.helperPath, "interfaces"]
            )
            if active.exitCode == 0 {
                let ifaces = Set(active.stdout.split(whereSeparator: \.isWhitespace).map(String.init))
                guard ifaces.contains(utun) else { return nil }
            }
        }

        return utun
    }

    public func fetchTelemetry(
        interfaceName: String,
        utunInterface: String,
        previous: TunnelTelemetry?
    ) async -> TunnelTelemetry? {
        guard SeamlessHelperInstaller.isValidUtunName(utunInterface) else { return nil }

        if SeamlessHelperInstaller.isInstalled() {
            let dump = await ProcessRunner.run(
                executable: "/usr/bin/sudo",
                arguments: ["-n", SeamlessHelperInstaller.helperPath, "show", utunInterface]
            )
            if dump.exitCode == 0,
               let parsed = WireGuardDumpParser.parse(
                dumpOutput: dump.stdout,
                utunInterface: utunInterface,
                previous: previous
               ) {
                return parsed
            }
        }

        // Non-root fallback: confirm utun is still up.
        let check = await ProcessRunner.run(executable: "/sbin/ifconfig", arguments: [utunInterface])
        guard check.exitCode == 0 else { return nil }
        return TunnelTelemetry(utunInterface: utunInterface, hasDetailedStats: false)
    }

    private func classifyError(_ result: ProcessResult) -> WireGuardBackendError {
        let stderr = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        let stdout = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let combined = stderr.isEmpty ? stdout : stderr

        if combined.localizedCaseInsensitiveContains("User canceled") || combined.contains("-128") {
            return .cancelledByUser
        }
        // Trim noisy `wg-quick` trace lines, keeping the most informative error line.
        let meaningful = combined
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("[#]") }
            .suffix(3)
            .joined(separator: " — ")
        return .commandFailed(meaningful.isEmpty ? "WireGuard command failed (exit \(result.exitCode))." : meaningful)
    }

    private func firstExecutable(_ candidates: [String]) -> String? {
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    /// `wg-quick` requires Bash 4+ (macOS's `/bin/bash` is 3.2). Prefer Homebrew Bash 5+.
    private func firstModernBash() -> String? {
        let candidates = ["/opt/homebrew/bin/bash", "/usr/local/bin/bash"]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }
}
