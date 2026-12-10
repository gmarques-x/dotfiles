import Foundation

enum SemaphoreColor: String, Equatable, Sendable {
    case green
    case yellow
    case red
    case blue
    case gray

    var accessibilityDescription: String {
        switch self {
        case .green: return "All repositories up to date"
        case .yellow: return "1 or 2 repositories outdated"
        case .red: return "3 or more repositories outdated"
        case .blue: return "Local changes ready to push"
        case .gray: return "Checking repositories"
        }
    }
}

enum RepoKind: String, Equatable, Sendable {
    case dotfiles
    case secondBrain = "second-brain"
    case agentSkills = "agent-skills"
    case pulse
    case generic

    var postPullInstallArgs: [String]? {
        switch self {
        case .dotfiles:
            return nil // handled by bin/dots-sync directly
        case .secondBrain:
            return ["install.sh", "--non-interactive", "--plain", "--skip-brew"]
        case .agentSkills:
            return ["install.sh", "--non-interactive", "--plain"]
        case .pulse:
            return ["install.sh", "--non-interactive", "--plain"]
        case .generic:
            return nil
        }
    }
}

enum RepoSyncAction: String, Equatable, Sendable {
    case none
    case pull
    case push
    case sync

    var buttonTitle: String {
        switch self {
        case .none: return "Sync"
        case .pull: return "Pull"
        case .push: return "Push"
        case .sync: return "Sync"
        }
    }
}

struct ManagedRepo: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let path: URL
    let kind: RepoKind

    static func defaultDeveloperDir(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let override = environment["DOTS_SYNC_DEV_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Developer", isDirectory: true)
    }

    static func defaultRepos(developerDir: URL = defaultDeveloperDir()) -> [ManagedRepo] {
        [
            ManagedRepo(id: "dotfiles", name: "dotfiles", path: developerDir.appendingPathComponent("dotfiles", isDirectory: true), kind: .dotfiles),
            ManagedRepo(id: "second-brain", name: "second-brain", path: developerDir.appendingPathComponent("second-brain", isDirectory: true), kind: .secondBrain),
            ManagedRepo(id: "agent-skills", name: "agent-skills", path: developerDir.appendingPathComponent("agent-skills", isDirectory: true), kind: .agentSkills),
            ManagedRepo(id: "pulse", name: "pulse", path: developerDir.appendingPathComponent("pulse", isDirectory: true), kind: .pulse),
        ]
    }
}

struct RepoStatus: Identifiable, Equatable, Sendable {
    var id: String { repo.id }
    let repo: ManagedRepo
    let exists: Bool
    let branch: String
    let hasUpstream: Bool
    let behind: Int
    let ahead: Int
    let dirtyFiles: [String]
    let error: String?
    let lastSyncSummary: String?

    var dirtyCount: Int { dirtyFiles.count }
    var isOutdated: Bool { exists && hasUpstream && behind > 0 }
    var hasLocalChangesToPush: Bool { exists && (ahead > 0 || dirtyCount > 0) }
    var isUpToDate: Bool { exists && hasUpstream && error == nil && behind == 0 && ahead == 0 && dirtyCount == 0 }

    var recommendedAction: RepoSyncAction {
        guard exists else { return .none }
        let needPull = isOutdated
        let needPush = hasLocalChangesToPush
        switch (needPull, needPush) {
        case (true, true): return .sync
        case (true, false): return .pull
        case (false, true): return .push
        case (false, false): return .none
        }
    }

    var dotColor: SemaphoreColor {
        guard exists else { return .gray }
        if !hasUpstream { return .red }
        if isOutdated { return .yellow }
        if hasLocalChangesToPush { return .blue }
        if error != nil { return .red }
        return .green
    }

    var summaryText: String {
        guard exists else { return "Not cloned" }
        if !hasUpstream { return "No upstream branch" }
        var parts: [String] = []
        if behind > 0 { parts.append("↓ \(behind) behind") }
        if ahead > 0 { parts.append("↑ \(ahead) ahead") }
        if dirtyCount > 0 {
            parts.append(dirtyCount == 1 ? "● 1 local change" : "● \(dirtyCount) local changes")
        }
        if !parts.isEmpty {
            return parts.joined(separator: " · ")
        }
        if let error, !error.isEmpty {
            return error
        }
        return "Up to date"
    }

    static func placeholder(for repo: ManagedRepo) -> RepoStatus {
        RepoStatus(
            repo: repo,
            exists: FileManager.default.fileExists(atPath: repo.path.appendingPathComponent(".git").path),
            branch: "",
            hasUpstream: true,
            behind: 0,
            ahead: 0,
            dirtyFiles: [],
            error: nil,
            lastSyncSummary: nil
        )
    }
}

enum SemaphoreEvaluator {
    /// Priority: Red (3 behind) > Yellow (1-2 behind) > Blue (local changes to push) > Green (all synced).
    static func color(for statuses: [RepoStatus]) -> SemaphoreColor {
        let cloned = statuses.filter(\.exists)
        guard !cloned.isEmpty else { return .gray }

        let outdatedCount = cloned.filter(\.isOutdated).count
        let pushCount = cloned.filter(\.hasLocalChangesToPush).count

        if outdatedCount >= 3 { return .red }
        if outdatedCount >= 1 { return .yellow }
        if pushCount >= 1 { return .blue }
        if cloned.allSatisfy({ $0.error != nil || !$0.hasUpstream }) { return .gray }
        return .green
    }

    static func headline(for statuses: [RepoStatus]) -> String {
        let cloned = statuses.filter(\.exists)
        guard !cloned.isEmpty else { return "No repositories found" }

        let outdated = cloned.filter(\.isOutdated).count
        let toPush = cloned.filter(\.hasLocalChangesToPush).count

        if outdated > 0 && toPush > 0 {
            return "\(outdated) outdated · \(toPush) to push"
        }
        if outdated > 0 {
            return outdated == 1 ? "1 repo outdated" : "\(outdated) repos outdated"
        }
        if toPush > 0 {
            return toPush == 1 ? "1 repo ready to push" : "\(toPush) repos ready to push"
        }
        if cloned.contains(where: { $0.error != nil || !$0.hasUpstream }) {
            return "Attention needed"
        }
        return "All \(cloned.count) up to date"
    }
}

struct CommandResult: Sendable {
    let status: Int32
    let stdout: String
    let stderr: String

    var combinedOutput: String {
        let parts = [stdout, stderr]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.joined(separator: "\n")
    }
}

struct SyncOutcome: Sendable {
    let status: RepoStatus
    let message: String
    let succeeded: Bool
}

enum RepoSyncEngine {
    static let defaultPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    static func buildEnvironment(extra: [String: String] = [:]) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let localBin = "\(home)/.local/bin"
        let currentPath = env["PATH"] ?? ""
        let segments = [localBin, defaultPath, currentPath].filter { !$0.isEmpty }
        env["PATH"] = segments.joined(separator: ":")
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["HOME"] = env["HOME"] ?? home
        for (k, v) in extra {
            env[k] = v
        }
        return env
    }

    static func runCommand(
        _ executable: String,
        args: [String],
        cwd: URL? = nil,
        extraEnv: [String: String] = [:],
        timeout: TimeInterval = 30
    ) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        if let cwd { process.currentDirectoryURL = cwd }
        process.environment = buildEnvironment(extra: extraEnv)

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice

        final class Box: @unchecked Sendable {
            var data = Data()
        }
        let outBox = Box()
        let errBox = Box()
        let group = DispatchGroup()

        do {
            try process.run()
        } catch {
            return CommandResult(status: 127, stdout: "", stderr: error.localizedDescription)
        }

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            outBox.data = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }

        let timedOut = done.wait(timeout: .now() + timeout) == .timedOut
        if timedOut {
            process.terminate()
            _ = done.wait(timeout: .now() + 2)
        }
        group.wait()

        let stdout = String(data: outBox.data, encoding: .utf8) ?? ""
        let stderr = timedOut
            ? "Command timed out after \(Int(timeout))s"
            : (String(data: errBox.data, encoding: .utf8) ?? "")
        return CommandResult(status: timedOut ? 124 : process.terminationStatus, stdout: stdout, stderr: stderr)
    }

    static func ensureSSHKeysLoaded() {
        let check = runCommand("/usr/bin/ssh-add", args: ["-L"], timeout: 5)
        if check.status != 0 {
            _ = runCommand(
                "/usr/bin/ssh-add",
                args: ["--apple-load-keychain"],
                extraEnv: ["SSH_ASKPASS_REQUIRE": "never"],
                timeout: 10
            )
        }
    }

    static func parsePorcelain(_ output: String) -> [String] {
        output
            .split(whereSeparator: \.isNewline)
            .map { line in
                let raw = String(line)
                if raw.count > 3 {
                    return String(raw.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                }
                return raw.trimmingCharacters(in: .whitespaces)
            }
            .filter { !$0.isEmpty }
    }

    static func parseAheadBehind(_ output: String) -> (behind: Int, ahead: Int) {
        let parts = output.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0 == "\t" || $0 == " " })
        guard parts.count >= 2, let behind = Int(parts[0]), let ahead = Int(parts[1]) else {
            return (0, 0)
        }
        return (behind, ahead)
    }

    static func stripANSI(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "\u{001B}\\[[0-9;]*[A-Za-z]") else {
            return text
        }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
    }

    static func conciseError(from result: CommandResult, fallback: String) -> String {
        let cleaned = stripANSI(result.combinedOutput)
        let lines = cleaned
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if let last = lines.last {
            return String(last.prefix(140))
        }
        return fallback
    }

    static func inspect(repo: ManagedRepo, fetch: Bool, lastSyncSummary: String? = nil) -> RepoStatus {
        let gitMarker = repo.path.appendingPathComponent(".git").path
        guard FileManager.default.fileExists(atPath: gitMarker) else {
            return RepoStatus(
                repo: repo,
                exists: false,
                branch: "",
                hasUpstream: false,
                behind: 0,
                ahead: 0,
                dirtyFiles: [],
                error: nil,
                lastSyncSummary: lastSyncSummary
            )
        }

        var fetchError: String?
        if fetch {
            let fetchRes = runCommand(
                "/usr/bin/git",
                args: ["-C", repo.path.path, "fetch", "--quiet"],
                extraEnv: ["LC_ALL": "C"],
                timeout: 25
            )
            if fetchRes.status != 0 {
                fetchError = conciseError(from: fetchRes, fallback: "Fetch failed (offline?)")
            }
        }

        let branchRes = runCommand(
            "/usr/bin/git",
            args: ["-C", repo.path.path, "branch", "--show-current"],
            extraEnv: ["LC_ALL": "C"],
            timeout: 10
        )
        let branchName = branchRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let branch = branchName.isEmpty ? "HEAD" : branchName

        let upstreamRes = runCommand(
            "/usr/bin/git",
            args: ["-C", repo.path.path, "rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}"],
            extraEnv: ["LC_ALL": "C"],
            timeout: 10
        )
        let hasUpstream = upstreamRes.status == 0

        var behind = 0
        var ahead = 0
        if hasUpstream {
            let countRes = runCommand(
                "/usr/bin/git",
                args: ["-C", repo.path.path, "rev-list", "--left-right", "--count", "@{u}...HEAD"],
                extraEnv: ["LC_ALL": "C"],
                timeout: 10
            )
            if countRes.status == 0 {
                let parsed = parseAheadBehind(countRes.stdout)
                behind = parsed.behind
                ahead = parsed.ahead
            }
        }

        let statusRes = runCommand(
            "/usr/bin/git",
            args: ["-C", repo.path.path, "status", "--porcelain"],
            extraEnv: ["LC_ALL": "C"],
            timeout: 10
        )
        let dirtyFiles = statusRes.status == 0 ? parsePorcelain(statusRes.stdout) : []

        return RepoStatus(
            repo: repo,
            exists: true,
            branch: branch,
            hasUpstream: hasUpstream,
            behind: behind,
            ahead: ahead,
            dirtyFiles: dirtyFiles,
            error: fetchError,
            lastSyncSummary: lastSyncSummary
        )
    }

    static func computerName() -> String {
        let res = runCommand("/usr/sbin/scutil", args: ["--get", "ComputerName"], timeout: 5)
        let name = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if res.status == 0 && !name.isEmpty {
            return name
        }
        let host = ProcessInfo.processInfo.hostName.split(separator: ".").first.map(String.init) ?? "Mac"
        return host.isEmpty ? "Mac" : host
    }

    static func sync(repo: ManagedRepo) -> SyncOutcome {
        let gitMarker = repo.path.appendingPathComponent(".git").path
        guard FileManager.default.fileExists(atPath: gitMarker) else {
            let st = inspect(repo: repo, fetch: false)
            return SyncOutcome(status: st, message: "Repository not cloned", succeeded: false)
        }

        ensureSSHKeysLoaded()

        // For dotfiles, delegate directly to bin/dots-sync --only dotfiles so selective install.sh logic stays single-sourced.
        if repo.kind == .dotfiles {
            let dotsSyncBin = repo.path.appendingPathComponent("bin/dots-sync")
            if FileManager.default.isExecutableFile(atPath: dotsSyncBin.path) {
                let res = runCommand(
                    "/usr/bin/env",
                    args: ["bash", dotsSyncBin.path, "--only", "dotfiles"],
                    cwd: repo.path,
                    extraEnv: ["DOTFILES_NONINTERACTIVE": "1"],
                    timeout: 240
                )
                if res.status == 0 {
                    let refreshed = inspect(repo: repo, fetch: false, lastSyncSummary: "Synced")
                    return SyncOutcome(status: refreshed, message: "Synced", succeeded: true)
                } else {
                    let msg = conciseError(from: res, fallback: "dots-sync failed")
                    let refreshed = inspect(repo: repo, fetch: false)
                    let withError = RepoStatus(
                        repo: refreshed.repo,
                        exists: refreshed.exists,
                        branch: refreshed.branch,
                        hasUpstream: refreshed.hasUpstream,
                        behind: refreshed.behind,
                        ahead: refreshed.ahead,
                        dirtyFiles: refreshed.dirtyFiles,
                        error: msg,
                        lastSyncSummary: nil
                    )
                    return SyncOutcome(status: withError, message: msg, succeeded: false)
                }
            }
        }

        return syncStandardRepo(repo)
    }

    /// Full dots-sync behavior for sibling repos:
    /// 1. Auto-commit dirty files ("Update from <Mac>")
    /// 2. Record upstream SHA, pull --rebase --autostash
    /// 3. Push local commits if ahead
    /// 4. If remote commits arrived and install.sh exists, re-apply non-interactively
    static func syncStandardRepo(_ repo: ManagedRepo) -> SyncOutcome {
        func fail(_ message: String) -> SyncOutcome {
            let current = inspect(repo: repo, fetch: false)
            let errored = RepoStatus(
                repo: current.repo,
                exists: current.exists,
                branch: current.branch,
                hasUpstream: current.hasUpstream,
                behind: current.behind,
                ahead: current.ahead,
                dirtyFiles: current.dirtyFiles,
                error: message,
                lastSyncSummary: nil
            )
            return SyncOutcome(status: errored, message: message, succeeded: false)
        }

        let upstreamCheck = runCommand(
            "/usr/bin/git",
            args: ["-C", repo.path.path, "rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}"],
            extraEnv: ["LC_ALL": "C"],
            timeout: 10
        )
        guard upstreamCheck.status == 0 else {
            return fail("No upstream branch configured")
        }

        var didCommit = false
        var didPull = false
        var didPush = false
        var didApply = false

        // 1. Auto-commit uncommitted local changes
        let porcelain = runCommand(
            "/usr/bin/git",
            args: ["-C", repo.path.path, "status", "--porcelain"],
            extraEnv: ["LC_ALL": "C"],
            timeout: 10
        )
        if !parsePorcelain(porcelain.stdout).isEmpty {
            let addRes = runCommand("/usr/bin/git", args: ["-C", repo.path.path, "add", "-A"], timeout: 15)
            guard addRes.status == 0 else {
                return fail(conciseError(from: addRes, fallback: "git add failed"))
            }
            let diffRes = runCommand(
                "/usr/bin/git",
                args: ["-C", repo.path.path, "diff", "--cached", "--name-status"],
                extraEnv: ["LC_ALL": "C"],
                timeout: 10
            )
            let mac = computerName()
            let commitRes = runCommand(
                "/usr/bin/git",
                args: ["-C", repo.path.path, "commit", "--quiet", "-m", "Update from \(mac)", "-m", diffRes.stdout],
                timeout: 20
            )
            guard commitRes.status == 0 else {
                return fail(conciseError(from: commitRes, fallback: "git commit failed"))
            }
            didCommit = true
        }

        // 2. Pull with rebase & autostash, tracking remote delta even if a background fetch already updated @{u}
        let beforeRes = runCommand("/usr/bin/git", args: ["-C", repo.path.path, "merge-base", "HEAD", "@{u}"], timeout: 10)
        let beforeSHA = beforeRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        let pullRes = runCommand(
            "/usr/bin/git",
            args: ["-C", repo.path.path, "pull", "--rebase", "--autostash", "--quiet"],
            extraEnv: ["LC_ALL": "C"],
            timeout: 45
        )
        guard pullRes.status == 0 else {
            return fail(conciseError(from: pullRes, fallback: "git pull failed"))
        }

        let afterRes = runCommand("/usr/bin/git", args: ["-C", repo.path.path, "rev-parse", "@{u}"], timeout: 10)
        let afterSHA = afterRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if !beforeSHA.isEmpty && !afterSHA.isEmpty && beforeSHA != afterSHA {
            didPull = true
        }

        // 3. Push local commits if ahead
        let aheadRes = runCommand(
            "/usr/bin/git",
            args: ["-C", repo.path.path, "rev-list", "--count", "@{u}..HEAD"],
            extraEnv: ["LC_ALL": "C"],
            timeout: 10
        )
        let aheadCount = Int(aheadRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        if aheadCount > 0 {
            let pushRes = runCommand(
                "/usr/bin/git",
                args: ["-C", repo.path.path, "push", "--quiet"],
                extraEnv: ["LC_ALL": "C"],
                timeout: 45
            )
            guard pushRes.status == 0 else {
                return fail(conciseError(from: pushRes, fallback: "git push failed"))
            }
            didPush = true
        }

        // 4. Re-apply installer when remote commits arrived
        if didPull, let installArgs = repo.kind.postPullInstallArgs {
            let installScript = repo.path.appendingPathComponent("install.sh")
            if FileManager.default.fileExists(atPath: installScript.path) {
                let applyRes = runCommand(
                    "/usr/bin/env",
                    args: ["bash"] + installArgs,
                    cwd: repo.path,
                    timeout: 180
                )
                guard applyRes.status == 0 else {
                    return fail(conciseError(from: applyRes, fallback: "Post-pull install.sh failed"))
                }
                didApply = true
            }
        }

        var verbs: [String] = []
        if didCommit { verbs.append("Committed") }
        if didPull { verbs.append("Pulled") }
        if didPush { verbs.append("Pushed") }
        if didApply { verbs.append("Applied") }
        let summary = verbs.isEmpty ? "Up to date" : verbs.joined(separator: " & ")

        let refreshed = inspect(repo: repo, fetch: false, lastSyncSummary: summary)
        return SyncOutcome(status: refreshed, message: summary, succeeded: true)
    }
}
