import AppKit
import Combine
import SwiftUI

@MainActor
final class DotsSyncModel: ObservableObject {
    @Published private(set) var statuses: [RepoStatus]
    @Published private(set) var isRefreshing = false
    @Published private(set) var syncingRepoIDs: Set<String> = []
    @Published private(set) var isSyncingAll = false
    @Published private(set) var lastChecked: Date?
    @Published var now = Date()

    private let repos: [ManagedRepo]
    private var pollTimer: Timer?
    private var wakeObserver: NSObjectProtocol?

    init(repos: [ManagedRepo] = ManagedRepo.defaultRepos()) {
        self.repos = repos
        self.statuses = repos.map { RepoStatus.placeholder(for: $0) }
        startLifecycleHooks()
        refresh(fetch: true)
    }

    deinit {
        pollTimer?.invalidate()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
    }

    var semaphoreColor: SemaphoreColor {
        if lastChecked == nil && isRefreshing {
            return .gray
        }
        return SemaphoreEvaluator.color(for: statuses)
    }

    var headline: String {
        if isSyncingAll { return "Syncing repositories…" }
        if !syncingRepoIDs.isEmpty {
            let names = statuses.filter { syncingRepoIDs.contains($0.id) }.map(\.repo.name)
            return "Syncing \(names.joined(separator: ", "))…"
        }
        if isRefreshing && lastChecked == nil { return "Checking GitHub…" }
        return SemaphoreEvaluator.headline(for: statuses)
    }

    var isBusy: Bool {
        isRefreshing || !syncingRepoIDs.isEmpty || isSyncingAll
    }

    var hasAnyActionNeeded: Bool {
        statuses.contains { $0.exists && $0.recommendedAction != .none }
    }

    var hasAnyClonedRepo: Bool {
        statuses.contains { $0.exists }
    }

    func refresh(fetch: Bool = true) {
        guard !isRefreshing else { return }
        isRefreshing = true
        let targetRepos = repos
        let previousSummaries = Dictionary(uniqueKeysWithValues: statuses.map { ($0.id, $0.lastSyncSummary) })

        Task {
            if fetch {
                await Task.detached(priority: .utility) {
                    RepoSyncEngine.ensureSSHKeysLoaded()
                }.value
            }

            let updated: [RepoStatus] = await withTaskGroup(of: (Int, RepoStatus).self) { group in
                for (index, repo) in targetRepos.enumerated() {
                    let prevSummary = previousSummaries[repo.id] ?? nil
                    group.addTask(priority: .utility) {
                        let status = RepoSyncEngine.inspect(repo: repo, fetch: fetch, lastSyncSummary: prevSummary)
                        return (index, status)
                    }
                }
                var results = Array<RepoStatus?>(repeating: nil, count: targetRepos.count)
                for await (index, status) in group {
                    results[index] = status
                }
                return results.compactMap { $0 }
            }

            self.statuses = updated
            self.lastChecked = Date()
            self.isRefreshing = false
        }
    }

    func refreshOnPopoverOpen() {
        // Always do an instant local check, and fetch if older than 30 seconds.
        let shouldFetch: Bool
        if let lastChecked {
            shouldFetch = Date().timeIntervalSince(lastChecked) > 30
        } else {
            shouldFetch = true
        }
        if !isBusy {
            refresh(fetch: shouldFetch)
        }
    }

    func syncRepo(_ repo: ManagedRepo) {
        guard !syncingRepoIDs.contains(repo.id), !isSyncingAll else { return }
        syncingRepoIDs.insert(repo.id)
        Task {
            let outcome = await Task.detached(priority: .userInitiated) {
                RepoSyncEngine.sync(repo: repo)
            }.value
            if let idx = self.statuses.firstIndex(where: { $0.id == repo.id }) {
                self.statuses[idx] = outcome.status
            }
            self.syncingRepoIDs.remove(repo.id)
            self.lastChecked = Date()
        }
    }

    func syncAll() {
        guard !isSyncingAll, syncingRepoIDs.isEmpty else { return }
        let targets = statuses
            .filter { $0.exists && $0.recommendedAction != .none }
            .map(\.repo)
        let reposToRun = targets.isEmpty ? statuses.filter(\.exists).map(\.repo) : targets
        guard !reposToRun.isEmpty else { return }

        isSyncingAll = true
        Task {
            for repo in reposToRun {
                self.syncingRepoIDs.insert(repo.id)
                let outcome = await Task.detached(priority: .userInitiated) {
                    RepoSyncEngine.sync(repo: repo)
                }.value
                if let idx = self.statuses.firstIndex(where: { $0.id == repo.id }) {
                    self.statuses[idx] = outcome.status
                }
                self.syncingRepoIDs.remove(repo.id)
            }
            self.isSyncingAll = false
            self.lastChecked = Date()
        }
    }

    private func startLifecycleHooks() {
        // Poll GitHub every 5 minutes
        pollTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isBusy else { return }
                self.refresh(fetch: true)
            }
        }

        // Re-check after Mac wakes from sleep
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                // Brief pause so Wi-Fi/Ethernet reconnects after wake
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard let self, !self.isBusy else { return }
                self.refresh(fetch: true)
            }
        }
    }
}

@main
struct DotsSyncApp: App {
    @StateObject private var model = DotsSyncModel()

    var body: some Scene {
        MenuBarExtra {
            DotsSyncPopover(model: model)
        } label: {
            Image(nsImage: SemaphoreIcon.menuBarImage(color: model.semaphoreColor, pulsing: model.isSyncingAll || !model.syncingRepoIDs.isEmpty))
                .accessibilityLabel("Dots Sync: \(model.semaphoreColor.accessibilityDescription)")
        }
        .menuBarExtraStyle(.window)
    }
}

private struct GlowingDot: View {
    let color: SemaphoreColor
    let size: CGFloat

    var body: some View {
        let swatch = SemaphorePalette.swatch(for: color)
        ZStack {
            Circle()
                .fill(swatch.swiftUI.opacity(color == .gray ? 0.25 : 0.45))
                .frame(width: size * 1.9, height: size * 1.9)
                .blur(radius: size * 0.45)
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color.white.opacity(0.65), swatch.swiftUI],
                        center: .topLeading,
                        startRadius: 0.5,
                        endRadius: size
                    )
                )
                .frame(width: size, height: size)
        }
        .frame(width: size * 1.8, height: size * 1.8)
    }
}

private struct DotsSyncPopover: View {
    @ObservedObject var model: DotsSyncModel
    private let clockTimer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            repoList
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 356)
        .onAppear {
            model.now = Date()
            model.refreshOnPopoverOpen()
        }
        .onReceive(clockTimer) { tick in
            model.now = tick
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            GlowingDot(color: model.semaphoreColor, size: 11)
            VStack(alignment: .leading, spacing: 2) {
                Text("Dots Sync")
                    .font(.headline)
                Text(model.headline)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.isRefreshing {
                ProgressView()
                    .controlSize(.small)
            } else {
                Button {
                    model.refresh(fetch: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.borderless)
                .help("Fetch all repositories from GitHub")
                .disabled(model.isBusy)
            }
        }
    }

    private var repoList: some View {
        VStack(spacing: 8) {
            ForEach(model.statuses) { status in
                RepoRow(
                    status: status,
                    isSyncing: model.syncingRepoIDs.contains(status.id),
                    disabled: model.isSyncingAll,
                    onSync: { model.syncRepo(status.repo) }
                )
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if model.hasAnyActionNeeded {
                Button("Sync All") {
                    model.syncAll()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(model.isBusy || !model.hasAnyClonedRepo)
            } else {
                Button("Sync All") {
                    model.syncAll()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.isBusy || !model.hasAnyClonedRepo)
            }

            Spacer()

            if let lastChecked = model.lastChecked {
                Text(relativeCheckLabel(from: lastChecked, to: model.now))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Button("Quit") {
                NSApp.terminate(nil)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(model.isSyncingAll || !model.syncingRepoIDs.isEmpty)
        }
    }

    private func relativeCheckLabel(from date: Date, to current: Date) -> String {
        let seconds = max(0, Int(current.timeIntervalSince(date)))
        if seconds < 45 { return "Checked just now" }
        let minutes = seconds / 60
        if minutes < 60 { return "Checked \(minutes)m ago" }
        let hours = minutes / 60
        return "Checked \(hours)h ago"
    }
}

private struct RepoRow: View {
    let status: RepoStatus
    let isSyncing: Bool
    let disabled: Bool
    let onSync: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            GlowingDot(color: status.dotColor, size: 8)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(status.repo.name)
                        .font(.system(.body, weight: .medium))
                        .foregroundStyle(status.exists ? .primary : .secondary)
                    if status.exists && !status.branch.isEmpty {
                        Text(status.branch)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                    }
                }

                Text(status.summaryText)
                    .font(.caption)
                    .foregroundStyle(statusTextColor)
                    .lineLimit(2)

                if let syncMsg = status.lastSyncSummary, status.isUpToDate {
                    Text(syncMsg)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                if let error = status.error, status.summaryText != error {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 6)

            actionControl
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .help(tooltipText)
    }

    private var statusTextColor: Color {
        guard status.exists else { return .secondary }
        if !status.hasUpstream || status.error != nil { return .red }
        if status.isOutdated { return Color(red: 0.96, green: 0.72, blue: 0.05) }
        if status.hasLocalChangesToPush { return Color(red: 0.18, green: 0.68, blue: 1.0) }
        return .secondary
    }

    private var tooltipText: String {
        if !status.exists {
            return "Expected at \(status.repo.path.path)"
        }
        if !status.dirtyFiles.isEmpty {
            let preview = status.dirtyFiles.prefix(8).joined(separator: "\n")
            let suffix = status.dirtyFiles.count > 8 ? "\n…and \(status.dirtyFiles.count - 8) more" : ""
            return "\(status.repo.path.path)\n\nUncommitted:\n\(preview)\(suffix)"
        }
        return status.repo.path.path
    }

    @ViewBuilder
    private var actionControl: some View {
        if isSyncing {
            ProgressView()
                .controlSize(.small)
                .frame(width: 56)
        } else if !status.exists {
            Text("Missing")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .frame(width: 56, alignment: .trailing)
        } else if status.recommendedAction != .none {
            Button(status.recommendedAction.buttonTitle, action: onSync)
                .buttonStyle(.borderedProminent)
                .tint(actionTint)
                .controlSize(.small)
                .disabled(disabled)
        } else {
            Button("Sync", action: onSync)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(disabled)
        }
    }

    private var actionTint: Color {
        switch status.recommendedAction {
        case .pull: return Color(red: 0.90, green: 0.64, blue: 0.0)
        case .push: return Color(red: 0.08, green: 0.56, blue: 1.0)
        case .sync: return .orange
        case .none: return .accentColor
        }
    }
}
