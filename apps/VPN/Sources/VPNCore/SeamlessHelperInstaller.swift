import Foundation

public enum SeamlessHelperError: LocalizedError, Equatable, Sendable {
    case cancelledByUser
    case installationFailed(String)
    case uninstallationFailed(String)
    case invalidUsername

    public var errorDescription: String? {
        switch self {
        case .cancelledByUser:
            return "Administrator authentication was cancelled."
        case .installationFailed(let message):
            return "Could not install Seamless Mode helper: \(message)"
        case .uninstallationFailed(let message):
            return "Could not remove Seamless Mode helper: \(message)"
        case .invalidUsername:
            return "Could not determine a valid macOS username for sudoers rule."
        }
    }
}

/// Manages an optional locked-down root helper (`/usr/local/libexec/vpn-wg-helper`) and scoped sudoers rule
/// (`/etc/sudoers.d/vpn`) so VPN can toggle WireGuard tunnels and read live `wg show` stats with zero prompts.
public enum SeamlessHelperInstaller {
    public static let helperPath = "/usr/local/libexec/vpn-wg-helper"
    public static let sudoersPath = "/etc/sudoers.d/vpn"
    public static let helperVersion = "2"
    public static let supportedVersions: Set<String> = ["1", "2"]

    /// Validates an interface name (`^[a-zA-Z0-9_=+.-]{1,15}$`) used by `wg-quick`.
    public static func isValidInterfaceName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 15 else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_=+.-")
        return name.unicodeScalars.allSatisfy { allowed.contains($0) } && !name.contains("..")
    }

    /// Validates a macOS utun device name (`^utun[0-9]{1,4}$`).
    public static func isValidUtunName(_ name: String) -> Bool {
        guard name.hasPrefix("utun") else { return false }
        let digits = name.dropFirst(4)
        return !digits.isEmpty && digits.count <= 4 && digits.allSatisfy(\.isASCII) && digits.allSatisfy(\.isNumber)
    }

    /// Returns the installed helper version when the root-owned helper is present and passwordless sudo works.
    public static func installedHelperVersion() -> String? {
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: helperPath) else { return nil }
        let result = ProcessRunner.runSync(
            executable: "/usr/bin/sudo",
            arguments: ["-n", helperPath, "version"]
        )
        guard result.exitCode == 0 else { return nil }
        let version = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return supportedVersions.contains(version) ? version : nil
    }

    /// Returns true if the root-owned helper binary is installed and passwordless sudo works for it.
    public static func isInstalled() -> Bool {
        installedHelperVersion() != nil
    }

    /// Returns true when the installed helper supports the `resolve <iface>` subcommand (v2+).
    public static func supportsResolveSubcommand() -> Bool {
        installedHelperVersion() == helperVersion
    }

    /// Builds the strictly scoped root helper script bound to a single profiles directory.
    public static func renderHelperScript(
        profilesDirectoryPath: String,
        bashPath: String,
        wgQuickPath: String,
        wgPath: String
    ) -> String {
        let escapedProfiles = shellSingleQuote(profilesDirectoryPath)
        let escapedBash = shellSingleQuote(bashPath)
        let escapedWgQuick = shellSingleQuote(wgQuickPath)
        let escapedWg = shellSingleQuote(wgPath)

        return """
        #!/bin/sh
        # VPN locked-down WireGuard helper (v\(helperVersion))
        # Owned by root:wheel (0755). Accepts only validated WireGuard actions on VPN profiles.
        set -eu

        export LC_ALL=C
        export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        PROFILES_DIR=\(escapedProfiles)
        BASH_BIN=\(escapedBash)
        WG_QUICK_BIN=\(escapedWgQuick)
        WG_BIN=\(escapedWg)

        validate_iface() {
            case "$1" in
                ""|*".."*|*[!a-zA-Z0-9_=+.-]*)
                    echo "Invalid interface name" >&2
                    exit 2
                    ;;
            esac
            if [ "${#1}" -gt 15 ]; then
                echo "Interface name exceeds 15 chars" >&2
                exit 2
            fi
        }

        validate_utun() {
            case "$1" in
                utun[0-9]|utun[0-9][0-9]|utun[0-9][0-9][0-9]|utun[0-9][0-9][0-9][0-9])
                    ;;
                *)
                    echo "Invalid utun interface" >&2
                    exit 2
                    ;;
            esac
        }

        resolve_conf() {
            validate_iface "$1"
            conf="$PROFILES_DIR/$1.conf"
            if [ ! -f "$conf" ] || [ -L "$conf" ]; then
                echo "Profile config not found or is a symlink" >&2
                exit 3
            fi
            printf '%s' "$conf"
        }

        cmd="${1:-}"
        case "$cmd" in
            version)
                echo "\(helperVersion)"
                ;;
            interfaces)
                exec "$WG_BIN" show interfaces
                ;;
            resolve)
                [ $# -eq 2 ] || exit 2
                validate_iface "$2"
                name_file="/var/run/wireguard/$2.name"
                if [ ! -f "$name_file" ] || [ -L "$name_file" ]; then
                    exit 1
                fi
                utun="$(tr -d ' \t\r\n' < "$name_file")"
                validate_utun "$utun"
                printf '%s\n' "$utun"
                ;;
            show)
                [ $# -eq 2 ] || exit 2
                validate_utun "$2"
                exec "$WG_BIN" show "$2" dump
                ;;
            up)
                [ $# -eq 2 ] || exit 2
                conf="$(resolve_conf "$2")"
                exec "$BASH_BIN" "$WG_QUICK_BIN" up "$conf"
                ;;
            down)
                [ $# -eq 2 ] || exit 2
                conf="$(resolve_conf "$2")"
                exec "$BASH_BIN" "$WG_QUICK_BIN" down "$conf"
                ;;
            *)
                echo "Unsupported command" >&2
                exit 2
                ;;
        esac
        """
    }

    /// Renders the scoped sudoers drop-in entry for a single macOS user.
    public static func renderSudoersRule(username: String) throws -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-")
        guard !username.isEmpty, username.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            throw SeamlessHelperError.invalidUsername
        }
        return "\(username) ALL=(root) NOPASSWD: \(helperPath)\n"
    }

    /// Installs the helper script and validated `/etc/sudoers.d/vpn` via one native macOS admin prompt.
    public static func install(
        profilesDirectory: URL,
        toolchain: WireGuardToolchainStatus,
        username: String = NSUserName()
    ) async throws {
        guard let bashPath = toolchain.bashPath,
              let wgQuickPath = toolchain.wgQuickPath,
              let wgPath = toolchain.wgPath else {
            throw SeamlessHelperError.installationFailed("Missing WireGuard toolchain (\(toolchain.missingTools.joined(separator: ", "))).")
        }

        let helperScript = renderHelperScript(
            profilesDirectoryPath: profilesDirectory.path,
            bashPath: bashPath,
            wgQuickPath: wgQuickPath,
            wgPath: wgPath
        )
        let sudoersRule = try renderSudoersRule(username: username)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vpn-helper-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let tmpHelper = tempDir.appendingPathComponent("vpn-wg-helper")
        let tmpSudoers = tempDir.appendingPathComponent("vpn.sudoers")
        try Data(helperScript.utf8).write(to: tmpHelper)
        try Data(sudoersRule.utf8).write(to: tmpSudoers)

        let shellCommand = """
        set -e
        /bin/mkdir -p /usr/local/libexec /etc/sudoers.d
        /usr/bin/install -o root -g wheel -m 0755 \(shellSingleQuote(tmpHelper.path)) \(shellSingleQuote(helperPath))
        /usr/sbin/visudo -cf \(shellSingleQuote(tmpSudoers.path)) >/dev/null
        /usr/bin/install -o root -g wheel -m 0440 \(shellSingleQuote(tmpSudoers.path)) \(shellSingleQuote(sudoersPath))
        """

        let result = await ProcessRunner.runWithAdminPrivileges(shellCommand: shellCommand)
        if result.exitCode != 0 {
            let msg = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if msg.localizedCaseInsensitiveContains("User canceled") || msg.contains("-128") {
                throw SeamlessHelperError.cancelledByUser
            }
            throw SeamlessHelperError.installationFailed(msg.isEmpty ? "Exit status \(result.exitCode)" : msg)
        }
    }

    /// Removes the installed helper script and sudoers drop-in via a single macOS admin prompt.
    public static func uninstall() async throws {
        let shellCommand = """
        set -e
        /bin/rm -f \(shellSingleQuote(sudoersPath)) \(shellSingleQuote(helperPath))
        """
        let result = await ProcessRunner.runWithAdminPrivileges(shellCommand: shellCommand)
        if result.exitCode != 0 {
            let msg = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if msg.localizedCaseInsensitiveContains("User canceled") || msg.contains("-128") {
                throw SeamlessHelperError.cancelledByUser
            }
            throw SeamlessHelperError.uninstallationFailed(msg.isEmpty ? "Exit status \(result.exitCode)" : msg)
        }
    }

    public static func shellSingleQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
