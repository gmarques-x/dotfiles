import Darwin
import Foundation

public enum LaunchctlParser {
    /// Parses `/bin/launchctl list` output (`PID\tStatus\tLabel`).
    public static func parse(output: String, domain: String) -> [LaunchAgentEntry] {
        var entries: [LaunchAgentEntry] = []

        for rawLine in output.split(whereSeparator: \.isNewline).dropFirst() {
            let cols = rawLine.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard cols.count >= 3 else { continue }

            let pidStr = cols[0].trimmingCharacters(in: .whitespaces)
            let statusStr = cols[1].trimmingCharacters(in: .whitespaces)
            let label = cols[2].trimmingCharacters(in: .whitespaces)
            if label.isEmpty { continue }

            let pid = pidStr == "-" ? nil : Int32(pidStr)
            let exitCode = Int32(statusStr) ?? 0
            let isCrashLoop = (pid == nil && exitCode != 0)
            let status: String
            if pid != nil {
                status = "Running"
            } else if isCrashLoop {
                status = "Crash Loop"
            } else {
                status = "Stopped"
            }

            entries.append(LaunchAgentEntry(
                label: label,
                domain: domain,
                status: status,
                pid: pid,
                lastExitCode: exitCode,
                isCrashLoop: isCrashLoop
            ))
        }

        return entries.sorted { a, b in
            if a.isCrashLoop != b.isCrashLoop { return a.isCrashLoop }
            let aSuite = a.label.hasPrefix("com.dotfiles.")
            let bSuite = b.label.hasPrefix("com.dotfiles.")
            if aSuite != bSuite { return aSuite }
            let aRunning = a.pid != nil
            let bRunning = b.pid != nil
            if aRunning != bRunning { return aRunning }
            return a.label.localizedCaseInsensitiveCompare(b.label) == .orderedAscending
        }
    }
}

public final class LaunchAgentsService: Sendable {
    public init() {}

    public var userDomain: String {
        "gui/\(getuid())"
    }

    public func listAgents() -> [LaunchAgentEntry] {
        let output = runLaunchctl(["list"])
        return LaunchctlParser.parse(output: output, domain: userDomain)
    }

    public func restart(label: String) -> (ok: Bool, message: String) {
        let target = "\(userDomain)/\(label)"
        let res = runLaunchctlDetailed(["kickstart", "-k", target])
        return (res.status == 0, res.status == 0 ? "Restarted \(label)" : (res.stderr.isEmpty ? "Failed to restart \(label)" : res.stderr))
    }

    public func stop(label: String) -> (ok: Bool, message: String) {
        let target = "\(userDomain)/\(label)"
        let res = runLaunchctlDetailed(["kill", "SIGTERM", target])
        return (res.status == 0, res.status == 0 ? "Stopped \(label)" : (res.stderr.isEmpty ? "Failed to stop \(label)" : res.stderr))
    }

    public func start(label: String) -> (ok: Bool, message: String) {
        let target = "\(userDomain)/\(label)"
        let res = runLaunchctlDetailed(["kickstart", target])
        return (res.status == 0, res.status == 0 ? "Started \(label)" : (res.stderr.isEmpty ? "Failed to start \(label)" : res.stderr))
    }

    private func runLaunchctl(_ args: [String]) -> String {
        runLaunchctlDetailed(args).stdout
    }

    private func runLaunchctlDetailed(_ args: [String]) -> (status: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        do {
            try process.run()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (
                status: process.terminationStatus,
                stdout: String(data: outData, encoding: .utf8) ?? "",
                stderr: (String(data: errData, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            )
        } catch {
            return (status: -1, stdout: "", stderr: error.localizedDescription)
        }
    }
}
