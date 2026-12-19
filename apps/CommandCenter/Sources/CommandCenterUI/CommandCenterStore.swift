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

@MainActor
@Observable
public final class CommandCenterStore {
    // MARK: - Navigation & Chrome State
    public var activeSection: CommandCenterSection = .overview
    public var sidebarVisible: Bool = true
    public var sidebarWidth: CGFloat = 216
    public var isResizingSidebar: Bool = false
    public var sidebarResizeStartWidth: CGFloat = 216
    public var inspectorVisible: Bool = true
    public var searchQuery: String = ""
    public var searchFocusTrigger: Int = 0
    public var hoveredID: String?
    public var chartHoverX: [String: CGFloat] = [:]
    public var hoveredCoreIndex: Int?
    public var isLiveSampling: Bool = true

    // MARK: - Telemetry & Chart Toggles
    public private(set) var hardware: HardwareInfo = SystemMetricsCollector.readHardwareInfo()
    public private(set) var telemetry: SystemTelemetrySnapshot = SystemTelemetrySnapshot()
    public private(set) var cpuHistory = TelemetryRingBuffer(capacity: 60, initialValue: 0)
    public private(set) var memHistory = TelemetryRingBuffer(capacity: 60, initialValue: 0)
    public private(set) var netDownMbpsHistory = TelemetryRingBuffer(capacity: 60, initialValue: 0)
    public private(set) var netUpMbpsHistory = TelemetryRingBuffer(capacity: 60, initialValue: 0)

    public var showCPUSeries: Bool = true
    public var showMemSeries: Bool = true
    public var showDownSeries: Bool = true
    public var showUpSeries: Bool = true

    // MARK: - Processes
    public private(set) var processes: [ProcessEntry] = []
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
    public var processScrollTopToken: Int = 0

    // MARK: - Network & Speed Test
    public var speedTest = SpeedTestSnapshot()
    public var networkBandwidthSort: NetworkBandwidthSort = .total
    public private(set) var sockets: [SocketEntry] = []

    // MARK: - Unified Console Logs
    public private(set) var logs: [LogEntry] = []
    public var selectedLogLevel: LogLevel? // nil == All
    public var logEntityFilter: String?
    public var logAutoScroll: Bool = true
    public var selectedLogID: UInt64?
    public var includeDebugLogs: Bool = false

    // MARK: - Launch Agents
    public private(set) var launchAgents: [LaunchAgentEntry] = []
    public var launchAgentFilter: LaunchAgentFilter = .all

    // MARK: - Feedback
    public var toastMessage: String?
    public var toastIsWarning: Bool = false
    public var alertErrorMessage: String?

    // MARK: - Services (Ignored by Observation)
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

    private static let maxLogBuffer = 1_500

    public init() {}

    // MARK: - Lifecycle

    public func start() {
        guard !hasStarted else { return }
        hasStarted = true

        hardware = SystemMetricsCollector.readHardwareInfo()
        sampleFastMetricsOnce()

        // Prime CPU/net deltas immediately after 200ms so first screen shows real numbers
        samplingTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled else { return }
            self.sampleFastMetricsOnce()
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
            await self.refreshSecondaryData(includeSocketsAndAgents: true)
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                tick += 1
                if self.isLiveSampling || self.speedTest.isRunning {
                    await self.refreshSecondaryData(includeSocketsAndAgents: tick % 2 == 0)
                }
            }
        }

        startLogStream()
    }

    public func shutdown() {
        hasStarted = false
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
        sampleFastMetricsOnce()
        Task { [weak self] in
            await self?.refreshSecondaryData(includeSocketsAndAgents: true)
        }
    }

    public func toggleLiveSampling() {
        isLiveSampling.toggle()
        showToast(isLiveSampling ? "Live sampling resumed" : "Live sampling paused", warning: !isLiveSampling)
    }

    public func toggleSidebar() {
        withAnimation(.easeInOut(duration: 0.16)) {
            sidebarVisible.toggle()
        }
    }

    public func focusSearch() {
        searchFocusTrigger += 1
    }

    // MARK: - Computed Lists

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

    public var faultAndErrorCount: Int {
        logs.reduce(0) { $0 + (($1.level == .fault || $1.level == .error) ? 1 : 0) }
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
        return processes.first(where: { $0.pid == pid }) ?? filteredProcesses.first
    }

    public var selectedLog: LogEntry? {
        guard let id = selectedLogID else { return nil }
        return logs.first(where: { $0.id == id })
    }

    public func logCount(for level: LogLevel?) -> Int {
        guard let level else { return logs.count }
        return logs.reduce(0) { $0 + ($1.level == level ? 1 : 0) }
    }

    // MARK: - Actions & Navigation

    public func drillDownToProcesses(sortBy key: ProcessSortKey) {
        processCategory = .all
        processSortKey = key
        processSortAscending = false
        pendingKillPID = nil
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

    public func requestSignal(pid: Int32, signal: Int32, label: String) {
        pendingKillPID = pid
        pendingKillSignal = signal
        pendingKillSignalLabel = label
    }

    public func cancelPendingKill() {
        pendingKillPID = nil
    }

    public func confirmPendingKill() {
        guard let pid = pendingKillPID else { return }
        let sig = pendingKillSignal
        let label = pendingKillSignalLabel
        let targetName = processes.first(where: { $0.pid == pid })?.name ?? "PID \(pid)"
        pendingKillPID = nil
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
        startLogStream()
    }

    public func clearLogs() {
        logs.removeAll()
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

        showToast("Speed test started (networkQuality)", warning: false)

        // Poll live interface counters every 500ms while networkQuality runs so graphs react in real time
        speedTestPollTask?.cancel()
        speedTestPollTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, !Task.isCancelled, self.speedTest.isRunning else { return }
                tick += 1
                let sample = self.metricsCollector.sampleNetwork()
                self.netDownMbpsHistory.push(sample.downMbps)
                self.netUpMbpsHistory.push(sample.upMbps)
                self.telemetry = SystemTelemetrySnapshot(
                    timestamp: Date(),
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

    // MARK: - Launch Agents Actions

    public func restartAgent(_ agent: LaunchAgentEntry) {
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            let result = self.launchAgentsService.restart(label: agent.label)
            let updated = self.launchAgentsService.listAgents()
            await MainActor.run {
                self.launchAgents = updated
                self.showToast(result.message, warning: !result.ok)
            }
        }
    }

    public func toggleAgent(_ agent: LaunchAgentEntry) {
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            let result = agent.pid == nil
                ? self.launchAgentsService.start(label: agent.label)
                : self.launchAgentsService.stop(label: agent.label)
            let updated = self.launchAgentsService.listAgents()
            await MainActor.run {
                self.launchAgents = updated
                self.showToast(result.message, warning: !result.ok)
            }
        }
    }

    // MARK: - Private Sampling

    private func sampleFastMetricsOnce() {
        let snap = metricsCollector.sampleAll()
        let procList = processCollector.sampleProcesses(bandwidthByPID: bandwidthByPID)

        telemetry = snap
        cpuHistory.push(snap.cpu.totalPercent)
        memHistory.push(snap.memory.usedPercent)
        if !speedTest.isRunning {
            netDownMbpsHistory.push(snap.network.downMbps)
            netUpMbpsHistory.push(snap.network.upMbps)
        }
        processes = procList

        // Maintain short per-PID CPU sparkline history (24 samples)
        var nextHistory = processCPUHistory
        for entry in procList {
            var arr = nextHistory[entry.pid] ?? Array(repeating: entry.cpuPercent, count: 16)
            arr.append(entry.cpuPercent)
            if arr.count > 24 {
                arr.removeFirst(arr.count - 24)
            }
            nextHistory[entry.pid] = arr
        }
        // Trim dead PIDs occasionally
        if nextHistory.count > procList.count + 80 {
            let alive = Set(procList.map(\.pid))
            nextHistory = nextHistory.filter { alive.contains($0.key) }
        }
        processCPUHistory = nextHistory

        if selectedProcessPID == nil, let first = filteredProcesses.first {
            selectedProcessPID = first.pid
        }
    }

    private func refreshSecondaryData(includeSocketsAndAgents: Bool) async {
        let iface = telemetry.network.primaryInterface
        let (bw, socks, agents) = await Task.detached(priority: .utility) { [networkCollector, launchAgentsService] in
            let b = networkCollector.sampleBandwidthDeltas(defaultInterface: iface)
            let s = includeSocketsAndAgents ? networkCollector.sampleSockets() : []
            let a = includeSocketsAndAgents ? launchAgentsService.listAgents() : []
            return (b, s, a)
        }.value

        bandwidthByPID = bw
        if includeSocketsAndAgents {
            sockets = socks
            launchAgents = agents
        }
    }

    private func startLogStream() {
        logStreamer.start(includeDebug: includeDebugLogs) { [weak self] batch in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.logs.append(contentsOf: batch)
                if self.logs.count > Self.maxLogBuffer {
                    self.logs.removeFirst(self.logs.count - Self.maxLogBuffer)
                }
            }
        }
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
    }

    private func showToast(_ message: String, warning: Bool) {
        toastMessage = message
        toastIsWarning = warning
        toastClearTask?.cancel()
        toastClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(2600))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    private static func shortClockNow() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: Date())
    }
}
