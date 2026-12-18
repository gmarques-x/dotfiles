import Foundation

/// Runs `bin/themes --json-events` asynchronously and streams per-target status events.
public final class ThemeApplyRunner: Sendable {
    public let paths: DotfilesPaths
    public let environmentOverrides: [String: String]

    public init(paths: DotfilesPaths = .resolve(), environmentOverrides: [String: String] = [:]) {
        self.paths = paths
        self.environmentOverrides = environmentOverrides
    }

    public func apply(
        themeID: String,
        onlyTarget: String? = nil,
        wallpaperOverride: URL? = nil,
        onEvent: @escaping @Sendable (ThemeApplyEvent) -> Void
    ) async -> Int32 {
        let cliURL = paths.themesCLIURL
        let dotfilesPath = paths.dotfilesDirectory.path
        let userThemesPath = paths.userThemesDirectory.path
        let xdgStatePath = paths.activeThemeStateURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .path
        let overrides = environmentOverrides

        return await Task.detached(priority: .userInitiated) {
            guard FileManager.default.isExecutableFile(atPath: cliURL.path) else {
                onEvent(ThemeApplyEvent(
                    target: onlyTarget ?? "themes",
                    status: "error",
                    detail: "Themes CLI not found at \(cliURL.path)"
                ))
                return Int32(127)
            }

            let process = Process()
            process.executableURL = cliURL
            var args: [String] = ["--json-events"]
            if let onlyTarget, !onlyTarget.isEmpty {
                args.append(contentsOf: ["--only", onlyTarget])
            }
            if let wallpaperOverride {
                args.append(contentsOf: ["--wallpaper", wallpaperOverride.path])
            }
            args.append(themeID)
            process.arguments = args

            var env = ProcessInfo.processInfo.environment
            env["DOTFILES"] = dotfilesPath
            env["THEMES_USER_DIR"] = userThemesPath
            if env["XDG_STATE_HOME"] == nil {
                env["XDG_STATE_HOME"] = xdgStatePath
            }
            let existingPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
            if !existingPath.contains("/opt/homebrew/bin") {
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(existingPath)"
            }
            for (k, v) in overrides {
                env[k] = v
            }
            process.environment = env

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            do {
                try process.run()
            } catch {
                onEvent(ThemeApplyEvent(
                    target: onlyTarget ?? "themes",
                    status: "error",
                    detail: "Failed to launch themes CLI: \(error.localizedDescription)"
                ))
                return Int32(1)
            }

            let decoder = JSONDecoder()
            let readHandle = stdoutPipe.fileHandleForReading
            var buffer = Data()

            while true {
                let chunk = readHandle.availableData
                if chunk.isEmpty {
                    break
                }
                buffer.append(chunk)
                while let newlineRange = buffer.firstRange(of: Data([0x0A])) {
                    let lineData = buffer.subdata(in: buffer.startIndex..<newlineRange.lowerBound)
                    buffer.removeSubrange(buffer.startIndex...newlineRange.lowerBound)
                    if let event = try? decoder.decode(ThemeApplyEvent.self, from: lineData) {
                        onEvent(event)
                    }
                }
            }
            if !buffer.isEmpty, let event = try? decoder.decode(ThemeApplyEvent.self, from: buffer) {
                onEvent(event)
            }

            process.waitUntilExit()
            let status = process.terminationStatus
            if status != 0 {
                let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                let errText = String(data: errData, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !errText.isEmpty {
                    onEvent(ThemeApplyEvent(
                        target: onlyTarget ?? "themes",
                        status: "error",
                        detail: errText
                    ))
                }
            }
            return status
        }.value
    }
}
