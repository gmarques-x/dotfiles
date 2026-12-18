import Foundation

/// Resolves dotfiles repository, CLI, XDG user themes store, and active state paths.
public struct DotfilesPaths: Equatable, Sendable {
    public let dotfilesDirectory: URL
    public let themesCLIURL: URL
    public let userThemesDirectory: URL
    public let activeThemeStateURL: URL

    public init(
        dotfilesDirectory: URL,
        themesCLIURL: URL,
        userThemesDirectory: URL,
        activeThemeStateURL: URL
    ) {
        self.dotfilesDirectory = dotfilesDirectory
        self.themesCLIURL = themesCLIURL
        self.userThemesDirectory = userThemesDirectory
        self.activeThemeStateURL = activeThemeStateURL
    }

    public var builtInThemesDirectory: URL {
        dotfilesDirectory.appendingPathComponent("themes", isDirectory: true)
    }

    public var palettesManifestURL: URL {
        builtInThemesDirectory.appendingPathComponent("palettes.json", isDirectory: false)
    }

    public var userThemesStoreURL: URL {
        userThemesDirectory.appendingPathComponent("user-themes.json", isDirectory: false)
    }

    public var userWallpapersDirectory: URL {
        userThemesDirectory.appendingPathComponent("wallpapers", isDirectory: true)
    }

    public static func resolve(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) -> DotfilesPaths {
        let dotfilesDir = resolveDotfilesDirectory(
            environment: environment,
            homeDirectory: homeDirectory,
            fileManager: fileManager
        )
        let cliInRepo = dotfilesDir
            .appendingPathComponent("bin", isDirectory: true)
            .appendingPathComponent("themes", isDirectory: false)
        let localBinCLI = homeDirectory
            .appendingPathComponent(".local", isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true)
            .appendingPathComponent("themes", isDirectory: false)
        let cliURL = fileManager.isExecutableFile(atPath: cliInRepo.path) ? cliInRepo : localBinCLI

        let userThemesDir: URL
        if let override = environment["THEMES_USER_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            userThemesDir = URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            let xdgData: URL
            if let raw = environment["XDG_DATA_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
                xdgData = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
            } else {
                xdgData = homeDirectory
                    .appendingPathComponent(".local", isDirectory: true)
                    .appendingPathComponent("share", isDirectory: true)
            }
            userThemesDir = xdgData
                .appendingPathComponent("dotfiles", isDirectory: true)
                .appendingPathComponent("themes", isDirectory: true)
        }

        let xdgState: URL
        if let raw = environment["XDG_STATE_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            xdgState = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            xdgState = homeDirectory
                .appendingPathComponent(".local", isDirectory: true)
                .appendingPathComponent("state", isDirectory: true)
        }
        let activeStateURL = xdgState
            .appendingPathComponent("dotfiles", isDirectory: true)
            .appendingPathComponent("theme", isDirectory: false)

        return DotfilesPaths(
            dotfilesDirectory: dotfilesDir,
            themesCLIURL: cliURL,
            userThemesDirectory: userThemesDir,
            activeThemeStateURL: activeStateURL
        )
    }

    private static func resolveDotfilesDirectory(
        environment: [String: String],
        homeDirectory: URL,
        fileManager: FileManager
    ) -> URL {
        if let envDot = environment["DOTFILES"]?.trimmingCharacters(in: .whitespacesAndNewlines), !envDot.isEmpty {
            let candidate = URL(fileURLWithPath: (envDot as NSString).expandingTildeInPath, isDirectory: true)
            if hasManifest(in: candidate, fileManager: fileManager) {
                return candidate
            }
        }

        let localBinThemes = homeDirectory
            .appendingPathComponent(".local", isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true)
            .appendingPathComponent("themes", isDirectory: false)
        if fileManager.fileExists(atPath: localBinThemes.path) {
            let resolved = localBinThemes.resolvingSymlinksInPath()
            let candidate = resolved.deletingLastPathComponent().deletingLastPathComponent()
            if hasManifest(in: candidate, fileManager: fileManager) {
                return candidate
            }
        }

        let fallback = homeDirectory
            .appendingPathComponent("Developer", isDirectory: true)
            .appendingPathComponent("dotfiles", isDirectory: true)
        return fallback
    }

    private static func hasManifest(in directory: URL, fileManager: FileManager) -> Bool {
        let manifest = directory
            .appendingPathComponent("themes", isDirectory: true)
            .appendingPathComponent("palettes.json", isDirectory: false)
        return fileManager.fileExists(atPath: manifest.path)
    }
}
