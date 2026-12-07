import Foundation

var failures = 0

func expect<T: Equatable>(_ actual: T, _ expected: T, _ label: String) {
    if actual != expected {
        failures += 1
        fputs("FAIL: \(label) (got \(actual), want \(expected))\n", stderr)
    }
}

func expectTrue(_ condition: Bool, _ label: String) {
    if !condition {
        failures += 1
        fputs("FAIL: \(label)\n", stderr)
    }
}

func makeStatus(
    _ name: String,
    kind: RepoKind = .generic,
    exists: Bool = true,
    hasUpstream: Bool = true,
    behind: Int = 0,
    ahead: Int = 0,
    dirty: [String] = [],
    error: String? = nil
) -> RepoStatus {
    let repo = ManagedRepo(id: name, name: name, path: URL(fileURLWithPath: "/tmp/\(name)"), kind: kind)
    return RepoStatus(
        repo: repo,
        exists: exists,
        branch: "main",
        hasUpstream: hasUpstream,
        behind: behind,
        ahead: ahead,
        dirtyFiles: dirty,
        error: error,
        lastSyncSummary: nil
    )
}

// MARK: - 1. Semaphore color & priority tests

do {
    let allSynced = [
        makeStatus("dotfiles"),
        makeStatus("second-brain"),
        makeStatus("agent-skills"),
        makeStatus("lab-vpn"),
    ]
    expect(SemaphoreEvaluator.color(for: allSynced), .green, "all 4 synced -> green")
    expect(SemaphoreEvaluator.headline(for: allSynced), "All 4 up to date", "all 4 headline")

    let oneOutdated = [
        makeStatus("dotfiles", behind: 2),
        makeStatus("second-brain"),
        makeStatus("agent-skills"),
        makeStatus("lab-vpn"),
    ]
    expect(SemaphoreEvaluator.color(for: oneOutdated), .yellow, "1 outdated -> yellow")

    let twoOutdated = [
        makeStatus("dotfiles", behind: 1),
        makeStatus("second-brain", behind: 3),
        makeStatus("agent-skills"),
        makeStatus("lab-vpn"),
    ]
    expect(SemaphoreEvaluator.color(for: twoOutdated), .yellow, "2 outdated -> yellow")

    let threeOutdated = [
        makeStatus("dotfiles", behind: 1),
        makeStatus("second-brain", behind: 1),
        makeStatus("agent-skills", behind: 1),
        makeStatus("lab-vpn"),
    ]
    expect(SemaphoreEvaluator.color(for: threeOutdated), .red, "3 outdated -> red")

    let fourOutdated = [
        makeStatus("dotfiles", behind: 1),
        makeStatus("second-brain", behind: 1),
        makeStatus("agent-skills", behind: 1),
        makeStatus("lab-vpn", behind: 4),
    ]
    expect(SemaphoreEvaluator.color(for: fourOutdated), .red, "4 outdated -> red")

    let localAhead = [
        makeStatus("dotfiles"),
        makeStatus("second-brain"),
        makeStatus("agent-skills", ahead: 1),
        makeStatus("lab-vpn"),
    ]
    expect(SemaphoreEvaluator.color(for: localAhead), .blue, "0 outdated + 1 ahead -> blue")

    let localDirty = [
        makeStatus("dotfiles", dirty: ["README.md"]),
        makeStatus("second-brain"),
        makeStatus("agent-skills"),
        makeStatus("lab-vpn"),
    ]
    expect(SemaphoreEvaluator.color(for: localDirty), .blue, "0 outdated + 1 dirty -> blue")

    // Priority: Red (3-4 behind) > Yellow (1-2 behind) > Blue (push) > Green
    let mixedYellowBlue = [
        makeStatus("dotfiles", behind: 1),
        makeStatus("second-brain", ahead: 2),
        makeStatus("agent-skills", dirty: ["a.md"]),
        makeStatus("lab-vpn"),
    ]
    expect(SemaphoreEvaluator.color(for: mixedYellowBlue), .yellow, "mixed 1 outdated + 2 push -> yellow wins")

    let mixedRedBlue = [
        makeStatus("dotfiles", behind: 1),
        makeStatus("second-brain", behind: 1),
        makeStatus("agent-skills", behind: 2),
        makeStatus("lab-vpn", ahead: 1, dirty: ["x"]),
    ]
    expect(SemaphoreEvaluator.color(for: mixedRedBlue), .red, "mixed 3 outdated + 1 push -> red wins")

    // Missing repos are ignored gracefully
    let partialMissing = [
        makeStatus("dotfiles"),
        makeStatus("second-brain", exists: false),
        makeStatus("agent-skills"),
        makeStatus("lab-vpn", exists: false),
    ]
    expect(SemaphoreEvaluator.color(for: partialMissing), .green, "2 synced + 2 missing -> green")

    let allMissing = [
        makeStatus("dotfiles", exists: false),
        makeStatus("second-brain", exists: false),
    ]
    expect(SemaphoreEvaluator.color(for: allMissing), .gray, "all missing -> gray")
}

// MARK: - 2. Recommended action & parser tests

do {
    expect(makeStatus("a").recommendedAction, .none, "clean -> .none")
    expect(makeStatus("a", behind: 2).recommendedAction, .pull, "behind -> .pull")
    expect(makeStatus("a", ahead: 1).recommendedAction, .push, "ahead -> .push")
    expect(makeStatus("a", dirty: ["x"]).recommendedAction, .push, "dirty -> .push")
    expect(makeStatus("a", behind: 1, ahead: 1).recommendedAction, .sync, "diverged -> .sync")
    expect(makeStatus("a", behind: 1, dirty: ["x"]).recommendedAction, .sync, "behind+dirty -> .sync")

    let parsed = RepoSyncEngine.parsePorcelain(" M README.md\n?? new file.txt\nA  staged.swift\n")
    expect(parsed, ["README.md", "new file.txt", "staged.swift"], "parsePorcelain")
    let counts = RepoSyncEngine.parseAheadBehind("3\t2\n")
    expect(counts.behind, 3, "parseAheadBehind behind")
    expect(counts.ahead, 2, "parseAheadBehind ahead")
    expect(RepoSyncEngine.stripANSI("\u{001B}[32m✓\u{001B}[0m Synced"), "✓ Synced", "stripANSI")
}

// MARK: - 3. Real Git bare-remote integration tests (isolated temp dir)

func runGit(_ args: [String], cwd: URL? = nil) {
    let res = RepoSyncEngine.runCommand("/usr/bin/git", args: args, cwd: cwd, extraEnv: ["LC_ALL": "C"], timeout: 15)
    if res.status != 0 {
        failures += 1
        fputs("FAIL: git \(args.joined(separator: " ")) failed: \(res.combinedOutput)\n", stderr)
    }
}

do {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("dots-sync-test-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }

    let bare = root.appendingPathComponent("remote.git", isDirectory: true)
    let peer = root.appendingPathComponent("peer", isDirectory: true)
    let local = root.appendingPathComponent("agent-skills", isDirectory: true)
    let installMarker = root.appendingPathComponent("install-ran.log")

    runGit(["init", "--bare", bare.path])
    runGit(["clone", bare.path, peer.path])
    runGit(["-C", peer.path, "config", "user.name", "Test User"])
    runGit(["-C", peer.path, "config", "user.email", "test@example.com"])
    runGit(["-C", peer.path, "config", "commit.gpgsign", "false"])

    // Seed initial commit with an install.sh stub that logs its invocation
    let installStub = """
    #!/usr/bin/env bash
    printf '%s\\n' "$*" >> "\(installMarker.path)"
    """
    try installStub.write(to: peer.appendingPathComponent("install.sh"), atomically: true, encoding: .utf8)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: peer.appendingPathComponent("install.sh").path)
    try "v1\n".write(to: peer.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
    runGit(["-C", peer.path, "add", "-A"])
    runGit(["-C", peer.path, "commit", "-m", "Initial commit"])
    runGit(["-C", peer.path, "push", "-u", "origin", "HEAD"])

    // Clone local working copy
    runGit(["clone", bare.path, local.path])
    runGit(["-C", local.path, "config", "user.name", "Test User"])
    runGit(["-C", local.path, "config", "user.email", "test@example.com"])
    runGit(["-C", local.path, "config", "commit.gpgsign", "false"])

    let repo = ManagedRepo(id: "agent-skills", name: "agent-skills", path: local, kind: .agentSkills)

    // 3a. Initial status: up to date
    let s0 = RepoSyncEngine.inspect(repo: repo, fetch: true)
    expectTrue(s0.isUpToDate, "git: initial clone is up to date")
    expect(SemaphoreEvaluator.color(for: [s0]), .green, "git: initial clone green")

    // 3b. Remote gets a new commit -> inspect detects behind=1 -> Pull & apply runs install.sh
    try "v2 from remote\n".write(to: peer.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
    runGit(["-C", peer.path, "add", "-A"])
    runGit(["-C", peer.path, "commit", "-m", "Remote update"])
    runGit(["-C", peer.path, "push"])

    let s1 = RepoSyncEngine.inspect(repo: repo, fetch: true)
    expect(s1.behind, 1, "git: detects 1 commit behind")
    expect(s1.recommendedAction, .pull, "git: recommends pull")
    expect(SemaphoreEvaluator.color(for: [s1]), .yellow, "git: 1 behind -> yellow")

    let pullOutcome = RepoSyncEngine.sync(repo: repo)
    expectTrue(pullOutcome.succeeded, "git: pull sync succeeds")
    expectTrue(pullOutcome.status.isUpToDate, "git: up to date after pull")
    let localReadme = try String(contentsOf: local.appendingPathComponent("README.md"), encoding: .utf8)
    expect(localReadme, "v2 from remote\n", "git: pulled content matches remote")
    let installLog1 = (try? String(contentsOf: installMarker, encoding: .utf8)) ?? ""
    expectTrue(installLog1.contains("--non-interactive --plain"), "git: post-pull install.sh ran with non-interactive flags")

    // 3c. Local uncommitted change -> inspect detects blue/push -> sync auto-commits & pushes without re-running install.sh
    try "local tweak\n".write(to: local.appendingPathComponent("local.txt"), atomically: true, encoding: .utf8)
    let s2 = RepoSyncEngine.inspect(repo: repo, fetch: false)
    expect(s2.dirtyCount, 1, "git: detects 1 local dirty file")
    expect(s2.recommendedAction, .push, "git: recommends push")
    expect(SemaphoreEvaluator.color(for: [s2]), .blue, "git: dirty local -> blue")

    let pushOutcome = RepoSyncEngine.sync(repo: repo)
    expectTrue(pushOutcome.succeeded, "git: push sync succeeds")
    expectTrue(pushOutcome.status.isUpToDate, "git: clean and synced after push")
    let installLog2 = (try? String(contentsOf: installMarker, encoding: .utf8)) ?? ""
    expect(installLog2, installLog1, "git: push-only sync does not re-run install.sh")

    // Verify peer receives the auto-committed local file
    runGit(["-C", peer.path, "pull", "--ff-only"])
    let peerLocalTxt = try String(contentsOf: peer.appendingPathComponent("local.txt"), encoding: .utf8)
    expect(peerLocalTxt, "local tweak\n", "git: pushed commit arrived at remote")

    // 3d. Diverged state (remote commit + local uncommitted file) -> sync commits, rebases, pushes, and applies
    try "v3 remote\n".write(to: peer.appendingPathComponent("remote3.txt"), atomically: true, encoding: .utf8)
    runGit(["-C", peer.path, "add", "-A"])
    runGit(["-C", peer.path, "commit", "-m", "Remote 3"])
    runGit(["-C", peer.path, "push"])

    try "local 3\n".write(to: local.appendingPathComponent("local3.txt"), atomically: true, encoding: .utf8)
    let s3 = RepoSyncEngine.inspect(repo: repo, fetch: true)
    expect(s3.behind, 1, "git: diverged behind=1")
    expect(s3.dirtyCount, 1, "git: diverged dirty=1")
    expect(s3.recommendedAction, .sync, "git: diverged recommends .sync")
    expect(SemaphoreEvaluator.color(for: [s3]), .yellow, "git: diverged prioritizes yellow over blue")

    let divergedOutcome = RepoSyncEngine.sync(repo: repo)
    expectTrue(divergedOutcome.succeeded, "git: diverged sync succeeds")
    expectTrue(divergedOutcome.status.isUpToDate, "git: diverged repo up to date after sync")
    expectTrue(fm.fileExists(atPath: local.appendingPathComponent("remote3.txt").path), "git: diverged pulled remote3.txt")
    let installLines = ((try? String(contentsOf: installMarker, encoding: .utf8)) ?? "")
        .split(whereSeparator: \.isNewline)
    expect(installLines.count, 2, "git: diverged pull triggered install.sh a second time")
}

if failures == 0 {
    print("all DotsSync Swift tests passed")
    exit(0)
} else {
    fputs("\(failures) DotsSync Swift test(s) failed\n", stderr)
    exit(1)
}
