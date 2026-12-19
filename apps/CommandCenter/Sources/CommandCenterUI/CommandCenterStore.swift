import AppKit
import CommandCenterCore
import Darwin
import Foundation
import SwiftUI

public enum LaunchAgentFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case running = "Running"
    case crashLoop = "Crash Loop"
    case stopped = "Stopped"

    public var id: String { rawValue }
}

public enum CommandCenterSection: String, CaseIterable, Identifiable, Sendable {
    case overview = "Overview"
    case processes = "Processes"
    case network = "Network"
    case logs = "Live Logs"
    case agents = "Launch Agents"

    public var id: String { rawValue }
}

public enum AgentActionKind: String, Equatable, Sendable {
    case stop = "Stop"
    case restart = "Restart"
}

public struct PendingAgentAction: Equatable, Identifiable, Sendable {
    public var id: String { "\(agent.id)-\(kind.rawValue)" }
    public let agent: LaunchAgentEntry
    public let kind: AgentActionKind

    public init(agent: LaunchAgentEntry, kind: AgentActionKind) {
        self.agent = agent
        self.kind = kind
    }
}

@MainActor
@Observable
public final class CommandCenterStore {
    public static let sidebarWidthDefaultsKey = "CommandCenterSidebarWidth"
    public static let minSidebarWidth: CGFloat = 176
    public static let maxSidebarWidth: CGFloat = 310
    public static let defaultSidebarWidth: CGFloat = 216

    // MARK: - Navigation & Chrome State
    public var activeSection: CommandCenterSection = .overview
    public var sidebarVisible: Bool = true
    public var sidebarWidth: CGFloat
    public var isResizingSidebar: Bool = false
    public var sidebarResizeStartWidth: CGFloat = 216
    public var inspectorVisible: Bool = true
    public var searchQuery: String = ""
    public var searchFocusTrigger: Int = 0
    public var isLiveSampling: Bool = true

    // MARK: - Telemetry & Chart Toggles
    public private(set) var hardware: HardwareInfo = SystemMetricsCollector.readHardwareInfo()
    public private(set) var telemetry: SystemTelemetrySnapshot = SystemTelemetrySnapshot()
    public private(set) var cpuHistory = TelemetryRingBuffer(unprimedCapacity: 60)
    public private(set) var memHistory = TelemetryRingBuffer(unprimedCapacity: 60)
    public private(set) var netDownMbpsHistory = TelemetryRingBuffer(unprimedCapacity: 60)
    public private(set) var netUpMbpsHistory = TelemetryRingBuffer(unprimedCapacity: 60)

    public var showCPUSeries: Bool = true
    public var showMemSeries: Bool = true
    public var showDownSeries: Bool = true
    public var showUpSeries: Bool = true

    // MARK: - Processes
    public private(set) var processes: [ProcessEntry] = []
    public private(set) var processesByPID: [Int32: ProcessEntry] = [:]
    public private(set) var processCPUHistory: [Int32: [Double]] = [:]
    public var processCategory: ProcessCategory = .all
    public var processSortKey: ProcessSortKey = .cpu
    public var processSortAscending: Bool = false
    public var selectedProcessPID: Int32?
    public private(set) var selectedProcessArgs: String = ""
    public private(set) var selectedProcessOpenFiles: [String] = []
    public var pendingKillPID: Int32?
    public var pendingKillSignal: Int32 = SIGKILL
    public var pendingKillSignalLabel: String = "SIGKILL"
    public var pendingKillTargetName: String?
    public var processScrollTopToken: Int = 0

    // MARK: - Network & Speed Test
    public var speedTest = SpeedTestSnapshot()
    public var networkBandwidthSort: NetworkBandwidthSort = .total
    public private(set) var sockets: [SocketEntry] = []

    // MARK: - Unified Console Logs
    public private(set) var logs: [LogEntry] = []
    public private(set) var logCountsByLevel: [LogLevel: Int] = [:]
    public private(set) var faultAndErrorCount: Int = 0
    public var selectedLogLevel: LogLevel? // nil == All
    public var logEntityFilter: String?
    public var logAutoScroll: Bool = true
    public var selectedLogID: UInt64?
    public var includeDebugLogs: Bool = false

    // MARK: - Launch Agents
    public private(set) var launchAgents: [LaunchAgentEntry] = []
    public var launchAgentFilter: LaunchAgentFilter = .all
    public var pendingAgentAction: PendingAgentAction?
    public private(set) var inFlightAgentLabels: Set<String> = []

    // MARK: - Feedback
    public var toastMessage: String?
    public var toastIsWarning: Bool = false
    public var alertErrorMessage: String?

    // MARK: - Services (Ignored by Observation)
    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private let metricsCollector = SystemMetricsCollector()
    @ObservationIgnored private let processCollector = ProcessCollector()
    @ObservationIgnored private let networkCollector = NetworkCollector()
    @ObservationIgnored private let speedTestRunner = SpeedTestRunner()
    @ObservationIgnored private let logStreamer = UnifiedLogStreamer()
    @ObservationIgnored private let launchAgentsService = LaunchAgentsService()

    @ObservationIgnored private var samplingTask: Task<Void, Never>?
    @ObservationIgnored private var secondaryTask: Task<Void, Never>?
    @ObservationIgnored private var speedTestPollTask: Task<Void, Never>?
    @ObservationIgnored private var inspectorLoadTask: Task<Void, Never>?
    @ObservationIgnored private var toastClearTask: Task<Void, Never>?
    @ObservationIgnored private var bandwidthByPID: [Int32: (downMbps: Double, upMbps: Double, iface: String)] = [:]
    @ObservationIgnored private var localLogID: UInt64 = 10_000_000
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var hasStartedLogStream = false
    @ObservationIgnored private var fastSampleGeneration: UInt64 = 0
    @ObservationIgnored private var isSamplingFastMetrics = false
    @ObservationIgnored private var secondaryGeneration: UInt64 = 0
    @ObservationIgnored private var speedTestPollTick = 0

    private static let maxLogBuffer = 1_500

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        let savedWidth = userDefaults.object(forKey: Self.sidebarWidthDefaultsKey) as? Double
        let clamped = Self.clampSidebarWidth(savedWidth.map { CGFloat($0) } ?? Self.defaultSidebarWidth)
        self.sidebarWidth = clamped
        self.sidebarResizeStartWidth = clamped
    }

    public static func clampSidebarWidth(_ width: CGFloat) -> CGFloat {
        min(max(width, minSidebarWidth), maxSidebarWidth)
    }

    public func persistSidebarWidth() {
        let clamped = Self.clampSidebarWidth(sidebarWidth)
        sidebarWidth = clamped
        userDefaults.set(Double(clamped), forKey: Self.sidebarWidthDefaultsKey)
    }

    public var sampleCount: Int {
        cpuHistory.sampleCount
    }

    public var hasPrimedHistory: Bool {
        cpuHistory.hasPrimedHistory
    }

    public var pendingKillConfirmTitle: String {
        switch pendingKillSignal {
        case SIGTERM: return "Confirm Quit"
        case SIGKILL: return "Confirm Kill"
        case SIGSTOP: return "Confirm Suspend"
        case SIGCONT: return "Confirm Resume"
        default: return "Confirm Signal"
        }
    }

    // MARK: - Lifecycle

    public func start() {
        guard !hasStarted else { return }
        hasStarted = true

        hardware = SystemMetricsCollector.readHardwareInfo()
        sampleFastMetricsOnce()

        // Prime CPU/net deltas immediately after 250ms so first screen shows real numbers
        samplingTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled else { return }
            if self.isLiveSampling {
                self.sampleFastMetricsOnce()
            }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                if self.isLiveSampling {
                    self.sampleFastMetricsOnce()
                }
            }
        }

        secondaryTask = Task { [weak self] in
            guard let self else { return }
            if self.isLiveSampling {
                await self.refreshSecondaryData(includeSocketsAndAgents: true)
            }
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                tick += 1
                if self.isLiveSampling {
                    await self.refreshSecondaryData(includeSocketsAndAgents: tick % 2 == 0)
                }
            }
        }

        if isLiveSampling {
            startLogStream()
        }
    }

    public func shutdown() {
        hasStarted = false
        hasStartedLogStream = false
        fastSampleGeneration &+= 1
        secondaryGeneration &+= 1
        isSamplingFastMetrics = false
        samplingTask?.cancel()
        samplingTask = nil
        secondaryTask?.cancel()
        secondaryTask = nil
        speedTestPollTask?.cancel()
        speedTestPollTask = nil
        inspectorLoadTask?.cancel()
        inspectorLoadTask = nil
        toastClearTask?.cancel()
        toastClearTask = nil
        speedTestRunner.stop()
        logStreamer.stop()
    }

    public func refreshNow() {
        sampleFastMetricsOnce(force: true)
        Task { [weak self] in
            await self?.refreshSecondaryData(includeSocketsAndAgents: true, force: true)
        }
    }

    public func toggleLiveSampling() {
        setLiveSampling(!isLiveSampling)
    }

    public func setLiveSampling(_ enabled: Bool) {
        guard isLiveSampling != enabled else { return }
        isLiveSampling = enabled
        if enabled {
            if hasStarted {
                if hasStartedLogStream {
                    logStreamer.resume(includeDebug: includeDebugLogs)
                } else {
                    startLogStream()
                }
                if speedTest.isRunning {
                    startSpeedTestPolling()
                }
                sampleFastMetricsOnce()
            }
            showToast("Live sampling resumed", warning: false)
        } else {
            logStreamer.pause()
            speedTestPollTask?.cancel()
            speedTestPollTask = nil
            showToast("Live sampling paused", warning: true)
        }
    }

    public func toggleSidebar() {
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: .easeInOut(duration: 0.16)
        ) {
            sidebarVisible.toggle()
        }
    }

    public func focusSearch() {
        searchFocusTrigger += 1
    }

    // MARK: - Computed Lists & O(1) Lookups

    public func process(forPID pid: Int32) -> ProcessEntry? {
        processesByPID[pid]
    }

    public func isProtectedProcess(pid: Int32, fallbackName: String? = nil) -> Bool {
        if let entry = processesByPID[pid] {
            return entry.isProtected
        }
        return ProcessEntry.isProtected(pid: pid, name: fallbackName)
    }

    public var filteredProcesses: [ProcessEntry] {
        ProcessFilterEngine.filterAndSort(
            processes: processes,
            category: processCategory,
            searchQuery: searchQuery,
            sortKey: processSortKey,
            ascending: processSortAscending
        )
    }

    public var topCPUProcesses: [ProcessEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return processes
            .filter { q.isEmpty || $0.name.lowercased().contains(q) || String($0.pid).contains(q) }
            .sorted { $0.cpuPercent > $1.cpuPercent }
            .prefix(6)
            .map { $0 }
    }

    public var topBandwidthProcesses: [ProcessEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let active = processes.filter { entry in
            (entry.downMbps > 0.005 || entry.upMbps > 0.005)
                && (q.isEmpty || entry.name.lowercased().contains(q) || String(entry.pid).contains(q) || entry.interfaceName.lowercased().contains(q))
        }
        return active.sorted { a, b in
            switch networkBandwidthSort {
            case .total: return a.totalMbps > b.totalMbps
            case .down: return a.downMbps > b.downMbps
            case .up: return a.upMbps > b.upMbps
            }
        }
    }

    public var filteredSockets: [SocketEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return sockets }
        return sockets.filter {
            $0.endpoint.lowercased().contains(q)
                || $0.processName.lowercased().contains(q)
                || String($0.pid).contains(q)
        }
    }

    public var filteredLogs: [LogEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let entity = logEntityFilter?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return logs.filter { entry in
            if let selectedLogLevel, entry.level != selectedLogLevel {
                return false
            }
            if let entity, !entity.isEmpty {
                if !entry.processName.lowercased().contains(entity) && !entry.subsystem.lowercased().contains(entity) {
                    return false
                }
            }
            if q.isEmpty { return true }
            return entry.message.lowercased().contains(q)
                || entry.processName.lowercased().contains(q)
                || entry.subsystem.lowercased().contains(q)
                || String(entry.pid).contains(q)
        }
    }

    public var recentIssuesLogs: [LogEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return logs
            .filter { $0.level == .fault || $0.level == .error || $0.level == .warn }
            .filter { q.isEmpty || $0.message.lowercased().contains(q) || $0.processName.lowercased().contains(q) }
            .suffix(5)
            .reversed()
    }

    public var crashLoopAgentCount: Int {
        launchAgents.reduce(0) { $0 + ($1.isCrashLoop ? 1 : 0) }
    }

    public var filteredLaunchAgents: [LaunchAgentEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return launchAgents.filter { agent in
            switch launchAgentFilter {
            case .all:
                break
            case .running:
                guard agent.pid != nil else { return false }
            case .crashLoop:
                guard agent.isCrashLoop else { return false }
            case .stopped:
                guard agent.pid == nil && !agent.isCrashLoop else { return false }
            }
            if q.isEmpty { return true }
            return agent.label.lowercased().contains(q) || agent.status.lowercased().contains(q)
        }
    }

    public func launchAgentCount(for filter: LaunchAgentFilter) -> Int {
        switch filter {
        case .all: return launchAgents.count
        case .running: return launchAgents.reduce(0) { $0 + ($1.pid != nil ? 1 : 0) }
        case .crashLoop: return crashLoopAgentCount
        case .stopped: return launchAgents.reduce(0) { $0 + ($1.pid == nil && !$1.isCrashLoop ? 1 : 0) }
        }
    }

    public var selectedProcess: ProcessEntry? {
        guard let pid = selectedProcessPID else { return filteredProcesses.first }
        return processesByPID[pid] ?? filteredProcesses.first
    }

    public var selectedLog: LogEntry? {
        guard let id = selectedLogID else { return nil }
        return logs.first(where: { $0.id == id })
    }

    public func logCount(for level: LogLevel?) -> Int {
        guard let level else { return logs.count }
        return logCountsByLevel[level] ?? 0
    }

    // MARK: - Actions & Navigation

    public func drillDownToProcesses(sortBy key: ProcessSortKey) {
        processCategory = .all
        processSortKey = key
        processSortAscending = false
        pendingKillPID = nil
        pendingKillTargetName = nil
        activeSection = .processes
        if let top = filteredProcesses.first {
            selectProcess(pid: top.pid)
        }
        processScrollTopToken += 1
    }

    public func toggleProcessSort(key: ProcessSortKey) {
        if processSortKey == key {
            processSortAscending.toggle()
        } else {
            processSortKey = key
            processSortAscending = (key == .name || key == .user || key == .state)
        }
    }

    public func selectProcess(pid: Int32) {
        selectedProcessPID = pid
        pendingKillPID = nil
        pendingKillTargetName = nil
        inspectorLoadTask?.cancel()
        selectedProcessArgs = ""
        selectedProcessOpenFiles = []
        inspectorLoadTask = Task.detached(priority: .utility) { [weak self] in
            let args = ProcessCollector.fetchArguments(pid: pid)
            let files = ProcessCollector.fetchOpenFilesAndSockets(pid: pid)
            await MainActor.run {
                guard let self, self.selectedProcessPID == pid else { return }
                self.selectedProcessArgs = args
                self.selectedProcessOpenFiles = files
            }
        }
    }

    public func inspectProcess(pid: Int32) {
        selectProcess(pid: pid)
        inspectorVisible = true
        activeSection = .processes
    }

    public func requestSignal(pid: Int32, signal: Int32, label: String, name: String? = nil) {
        pendingKillPID = pid
        pendingKillSignal = signal
        pendingKillSignalLabel = label
        pendingKillTargetName = name ?? processesByPID[pid]?.name ?? "PID \(pid)"
    }

    public func cancelPendingKill() {
        pendingKillPID = nil
        pendingKillTargetName = nil
    }

    public func confirmPendingKill() {
        guard let pid = pendingKillPID else { return }
        let sig = pendingKillSignal
        let label = pendingKillSignalLabel
        let targetName = pendingKillTargetName ?? processesByPID[pid]?.name ?? "PID \(pid)"
        pendingKillPID = nil
        pendingKillTargetName = nil
        executeSignal(pid: pid, signal: sig, label: label, name: targetName)
    }

    public func executeSignal(pid: Int32, signal: Int32, label: String, name: String) {
        do {
            try ProcessCollector.sendSignal(pid: pid, signal: signal)
            appendLocalLog(
                level: .warn,
                processName: "CommandCenter",
                category: "signal",
                message: "Sent \(label) to \(name) [\(pid)]"
            )
            showToast("Sent \(label) to \(name) (\(pid))", warning: true)
            refreshNow()
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    public func viewLogs(for entity: String) {
        logEntityFilter = entity
        selectedLogLevel = nil
        activeSection = .logs
    }

    public func toggleDebugLogs() {
        includeDebugLogs.toggle()
        if isLiveSampling {
            startLogStream()
        }
    }

    public func clearLogs() {
        logs.removeAll()
        recomputeLogCounts()
        selectedLogID = nil
        showToast("Console buffer cleared", warning: false)
    }

    public func exportLogsToClipboard() {
        let lines = filteredLogs.map { "\($0.timestamp)\t\($0.level.rawValue)\t\($0.processName)[\($0.pid)]\t\($0.subsystem)\t\($0.message)" }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(lines.joined(separator: "\n"), forType: .string)
        showToast("Copied \(lines.count) log lines to clipboard", warning: false)
    }

    public func copyLogJSON(_ entry: LogEntry) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(entry.rawJSON, forType: .string)
        showToast("Copied log entry JSON", warning: false)
    }

    public func jumpToLog(_ entry: LogEntry) {
        selectedLogID = entry.id
        selectedLogLevel = nil
        logEntityFilter = nil
        activeSection = .logs
    }

    // MARK: - Speed Test (Shared between Overview & Network)

    public func toggleSpeedTest() {
        if speedTest.isRunning {
            speedTestRunner.stop()
            speedTestPollTask?.cancel()
            speedTestPollTask = nil
            speedTest.isRunning = false
            speedTest.phase = .stopped
            appendLocalLog(
                level: .warn,
                processName: "CommandCenter",
                category: "networkQuality",
                message: "Speed test stopped by user"
            )
            showToast("Speed test stopped", warning: true)
            return
        }

        speedTest.isRunning = true
        speedTest.phase = .latency
        speedTest.progress = 0.08
        speedTest.downloadMbps = 0
        speedTest.downloadPeakMbps = 0
        speedTest.uploadMbps = 0
        speedTest.uploadPeakMbps = 0
        speedTest.baseRTTMs = nil
        speedTest.loadedRTTMs = nil
        speedTest.responsivenessRPM = nil
        speedTest.downloadRPM = nil
        speedTest.uploadRPM = nil
        speedTest.errorMessage = nil
        speedTestPollTick = 0

        showToast("Speed test started (networkQuality)", warning: false)

        if isLiveSampling {
            startSpeedTestPolling()
        }

        speedTestRunner.run { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.speedTestPollTask?.cancel()
                self.speedTestPollTask = nil
                self.speedTest.isRunning = false

                switch result {
                case .success(let res):
                    self.speedTest.phase = .complete
                    self.speedTest.progress = 1.0
                    self.speedTest.downloadMbps = res.downloadMbps
                    self.speedTest.downloadPeakMbps = max(self.speedTest.downloadPeakMbps, res.downloadMbps)
                    self.speedTest.uploadMbps = res.uploadMbps
                    self.speedTest.uploadPeakMbps = max(self.speedTest.uploadPeakMbps, res.uploadMbps)
                    self.speedTest.baseRTTMs = res.baseRTTMs
                    self.speedTest.responsivenessRPM = res.responsivenessRPM
                    self.speedTest.downloadRPM = res.downloadRPM
                    self.speedTest.uploadRPM = res.uploadRPM
                    self.speedTest.interfaceName = res.interfaceName
                    self.speedTest.endpointName = res.endpointName
                    self.speedTest.lastRunTimestamp = Self.shortClockNow()
                    if let rpm = res.responsivenessRPM, rpm > 0 {
                        self.speedTest.loadedRTTMs = 60_000.0 / Double(rpm)
                    }
                    self.appendLocalLog(
                        level: .info,
                        processName: "CommandCenter",
                        category: "networkQuality",
                        message: String(
                            format: "Speed test complete · ↓ %.1f Mbps · ↑ %.1f Mbps · %@ RPM",
                            res.downloadMbps,
                            res.uploadMbps,
                            res.responsivenessRPM.map(String.init) ?? "—"
                        )
                    )
                    self.showToast(
                        String(format: "Speed test complete: ↓ %.0f · ↑ %.0f Mbps", res.downloadMbps, res.uploadMbps),
                        warning: false
                    )
                case .failure(let error):
                    self.speedTest.phase = .failed
                    self.speedTest.progress = 0
                    self.speedTest.errorMessage = error.localizedDescription
                    self.showToast("Speed test failed: \(error.localizedDescription)", warning: true)
                }
            }
        }
    }

    private func startSpeedTestPolling() {
        speedTestPollTask?.cancel()
        speedTestPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, !Task.isCancelled, self.speedTest.isRunning, self.isLiveSampling else { return }
                self.speedTestPollTick += 1
                let tick = self.speedTestPollTick
                let sample = await Task.detached(priority: .utility) { [metricsCollector = self.metricsCollector] in
                    metricsCollector.sampleNetwork()
                }.value
                guard !Task.isCancelled, self.speedTest.isRunning, self.isLiveSampling else { return }
                let now = Date()
                self.netDownMbpsHistory.push(sample.downMbps, at: now)
                self.netUpMbpsHistory.push(sample.upMbps, at: now)
                self.telemetry = SystemTelemetrySnapshot(
                    timestamp: now,
                    cpu: self.telemetry.cpu,
                    memory: self.telemetry.memory,
                    thermal: self.telemetry.thermal,
                    disk: self.telemetry.disk,
                    network: sample
                )
                self.speedTest.downloadMbps = sample.downMbps
                self.speedTest.uploadMbps = sample.upMbps
                self.speedTest.downloadPeakMbps = max(self.speedTest.downloadPeakMbps, sample.downMbps)
                self.speedTest.uploadPeakMbps = max(self.speedTest.uploadPeakMbps, sample.upMbps)
                self.speedTest.progress = min(0.94, 0.08 + Double(tick) * 0.032)
                if sample.upMbps > sample.downMbps * 1.15 && sample.upMbps > 15 {
                    self.speedTest.phase = .upload
                } else if sample.downMbps > 15 {
                    self.speedTest.phase = .download
                }
            }
        }
    }

    // MARK: - Launch Agents Actions

    public func requestAgentAction(_ agent: LaunchAgentEntry, kind: AgentActionKind) {
        guard !inFlightAgentLabels.contains(agent.label) else { return }
        pendingAgentAction = PendingAgentAction(agent: agent, kind: kind)
    }

    public func cancelPendingAgentAction() {
        pendingAgentAction = nil
    }

    public func confirmPendingAgentAction() {
        guard let pending = pendingAgentAction else { return }
        pendingAgentAction = nil
        switch pending.kind {
        case .restart:
            restartAgent(pending.agent)
        case .stop:
            stopAgent(pending.agent)
        }
    }

    public func restartAgent(_ agent: LaunchAgentEntry) {
        guard !inFlightAgentLabels.contains(agent.label) else { return }
        inFlightAgentLabels.insert(agent.label)
        Task.detached(priority: .userInitiated) { [weak self, launchAgentsService] in
            let result = launchAgentsService.restart(label: agent.label)
            let updated = launchAgentsService.listAgents()
            await MainActor.run {
                guard let self else { return }
                self.inFlightAgentLabels.remove(agent.label)
                self.launchAgents = updated
                self.showToast(result.message, warning: !result.ok)
            }
        }
    }

    public func stopAgent(_ agent: LaunchAgentEntry) {
        guard !inFlightAgentLabels.contains(agent.label) else { return }
        inFlightAgentLabels.insert(agent.label)
        Task.detached(priority: .userInitiated) { [weak self, launchAgentsService] in
            let result = launchAgentsService.stop(label: agent.label)
            let updated = launchAgentsService.listAgents()
            await MainActor.run {
                guard let self else { return }
                self.inFlightAgentLabels.remove(agent.label)
                self.launchAgents = updated
                self.showToast(result.message, warning: !result.ok)
            }
        }
    }

    public func startAgent(_ agent: LaunchAgentEntry) {
        guard !inFlightAgentLabels.contains(agent.label) else { return }
        inFlightAgentLabels.insert(agent.label)
        Task.detached(priority: .userInitiated) { [weak self, launchAgentsService] in
            let result = launchAgentsService.start(label: agent.label)
            let updated = launchAgentsService.listAgents()
            await MainActor.run {
                guard let self else { return }
                self.inFlightAgentLabels.remove(agent.label)
                self.launchAgents = updated
                self.showToast(result.message, warning: !result.ok)
            }
        }
    }

    public func toggleAgent(_ agent: LaunchAgentEntry) {
        if agent.pid == nil {
            startAgent(agent)
        } else {
            requestAgentAction(agent, kind: .stop)
        }
    }

    // MARK: - Testing & Seed Helpers

    public func recordTelemetrySampleForTesting(_ snap: SystemTelemetrySnapshot) {
        applyTelemetrySample(snap)
    }

    public func ingestLogsForTesting(_ entries: [LogEntry]) {
        appendLogBatch(entries)
    }

    // MARK: - Private Sampling

    private func sampleFastMetricsOnce(force: Bool = false) {
        if !force && isSamplingFastMetrics {
            return
        }
        fastSampleGeneration &+= 1
        let generation = fastSampleGeneration
        isSamplingFastMetrics = true

        let bwSnapshot = bandwidthByPID
        let runningAppsSnapshot = Self.snapshotRunningApps()
        let isManualRefresh = force

        Task.detached(priority: .utility) { [weak self, metricsCollector, processCollector] in
            let snap = metricsCollector.sampleAll()
            let procList = processCollector.sampleProcesses(
                bandwidthByPID: bwSnapshot,
                runningApps: runningAppsSnapshot
            )
            await MainActor.run {
                guard let self else { return }
                if self.fastSampleGeneration == generation {
                    self.isSamplingFastMetrics = false
                }
                guard self.fastSampleGeneration == generation else { return }
                guard self.isLiveSampling || isManualRefresh else { return }
                self.applySampleResult(snap: snap, procList: procList)
            }
        }
    }

    private func applyTelemetrySample(_ snap: SystemTelemetrySnapshot) {
        telemetry = snap
        cpuHistory.push(snap.cpu.totalPercent, at: snap.timestamp)
        memHistory.push(snap.memory.usedPercent, at: snap.timestamp)
        if !speedTest.isRunning {
            netDownMbpsHistory.push(snap.network.downMbps, at: snap.timestamp)
            netUpMbpsHistory.push(snap.network.upMbps, at: snap.timestamp)
        }
    }

    private func applySampleResult(snap: SystemTelemetrySnapshot, procList: [ProcessEntry]) {
        applyTelemetrySample(snap)
        processes = procList
        var byPID: [Int32: ProcessEntry] = [:]
        byPID.reserveCapacity(procList.count)
        for entry in procList {
            byPID[entry.pid] = entry
        }
        processesByPID = byPID

        // Maintain short per-PID CPU sparkline history (up to 24 real samples)
        var nextHistory = processCPUHistory
        for entry in procList {
            var arr = nextHistory[entry.pid] ?? []
            arr.append(entry.cpuPercent)
            if arr.count > 24 {
                arr.removeFirst(arr.count - 24)
            }
            nextHistory[entry.pid] = arr
        }
        // Trim dead PIDs occasionally
        if nextHistory.count > procList.count + 80 {
            nextHistory = nextHistory.filter { byPID[$0.key] != nil }
        }
        processCPUHistory = nextHistory

        if selectedProcessPID == nil, let first = filteredProcesses.first {
            selectedProcessPID = first.pid
        }
    }

    private static func snapshotRunningApps() -> [Int32: ProcessCollector.RunningAppMeta] {
        var map: [Int32: ProcessCollector.RunningAppMeta] = [:]
        for app in NSWorkspace.shared.runningApplications {
            let title = app.localizedName ?? ""
            map[app.processIdentifier] = (
                name: title,
                bundleID: app.bundleIdentifier,
                isRegular: app.activationPolicy == .regular
            )
        }
        return map
    }

    private func refreshSecondaryData(includeSocketsAndAgents: Bool, force: Bool = false) async {
        secondaryGeneration &+= 1
        let generation = secondaryGeneration
        let isManualRefresh = force
        let iface = telemetry.network.primaryInterface
        let (bw, socks, agents) = await Task.detached(priority: .utility) { [networkCollector, launchAgentsService] in
            let b = networkCollector.sampleBandwidthDeltas(defaultInterface: iface)
            let s = includeSocketsAndAgents ? networkCollector.sampleSockets() : []
            let a = includeSocketsAndAgents ? launchAgentsService.listAgents() : []
            return (b, s, a)
        }.value

        guard secondaryGeneration == generation else { return }
        guard isLiveSampling || isManualRefresh else { return }

        bandwidthByPID = bw
        if includeSocketsAndAgents {
            sockets = socks
            launchAgents = agents
        }
    }

    private func startLogStream() {
        hasStartedLogStream = true
        logStreamer.start(includeDebug: includeDebugLogs) { [weak self] batch in
            Task { @MainActor [weak self] in
                guard let self, self.isLiveSampling else { return }
                self.appendLogBatch(batch)
            }
        }
    }

    private func appendLogBatch(_ batch: [LogEntry]) {
        guard !batch.isEmpty else { return }
        logs.append(contentsOf: batch)
        if logs.count > Self.maxLogBuffer {
            logs.removeFirst(logs.count - Self.maxLogBuffer)
        }
        recomputeLogCounts()
    }

    private func appendLocalLog(level: LogLevel, processName: String, category: String, message: String) {
        localLogID += 1
        let entry = LogEntry(
            id: localLogID,
            timestamp: Self.shortClockNow(),
            level: level,
            processName: processName,
            pid: getpid(),
            subsystem: "com.dotfiles.command-center",
            category: category,
            threadID: "0x0",
            activityID: "0x0",
            message: message,
            rawJSON: "{\"subsystem\":\"com.dotfiles.command-center\",\"category\":\"\(category)\",\"message\":\"\(message)\"}"
        )
        logs.append(entry)
        if logs.count > Self.maxLogBuffer {
            logs.removeFirst(logs.count - Self.maxLogBuffer)
        }
        recomputeLogCounts()
    }

    private func recomputeLogCounts() {
        var counts: [LogLevel: Int] = [:]
        var faultsAndErrors = 0
        for entry in logs {
            counts[entry.level, default: 0] += 1
            if entry.level == .fault || entry.level == .error {
                faultsAndErrors += 1
            }
        }
        logCountsByLevel = counts
        faultAndErrorCount = faultsAndErrors
    }

    private func showToast(_ message: String, warning: Bool) {
        DotfilesMotion.withReducedMotion(DotfilesMotion.systemReduceMotion) {
            toastMessage = message
            toastIsWarning = warning
        }
        toastClearTask?.cancel()
        toastClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(2600))
            guard !Task.isCancelled else { return }
            DotfilesMotion.withReducedMotion(DotfilesMotion.systemReduceMotion) {
                self?.toastMessage = nil
            }
        }
    }

    private static func shortClockNow() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: Date())
    }
}
