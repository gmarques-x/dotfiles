import Foundation

/// XDG Base Directory paths for VPN configuration and user-facing display.
public enum VPNPaths {
    public static var configHome: URL {
        configHome(environment: ProcessInfo.processInfo.environment)
    }

    public static func configHome(
        environment: [String: String],
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        if let raw = environment["XDG_CONFIG_HOME"], !raw.isEmpty {
            return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
        }
        return homeDirectory.appendingPathComponent(".config", isDirectory: true)
    }

    /// Per-app configuration directory (`~/.config/<slug>`).
    public static func appConfigDirectory(slug: String = "vpn") -> URL {
        configHome.appendingPathComponent(slug, isDirectory: true)
    }

    public static func appConfigDirectory(
        slug: String = "vpn",
        environment: [String: String],
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        configHome(environment: environment, homeDirectory: homeDirectory)
            .appendingPathComponent(slug, isDirectory: true)
    }

    /// Returns a human-friendly path replacing `$HOME` with `~`.
    public static func prettyPath(_ url: URL) -> String {
        prettyPath(url.path)
    }

    public static func prettyPath(
        _ path: String,
        homePath: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> String {
        if path == homePath {
            return "~"
        }
        if path.hasPrefix(homePath + "/") {
            return "~" + path.dropFirst(homePath.count)
        }
        return path
    }
}
