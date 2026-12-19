import CommandCenterCore
import CommandCenterUI
import Darwin
import Foundation
import Testing

@MainActor
@Suite("CommandCenterUI Store & Telemetry Tests")
struct CommandCenterUITests {
    private func makeEphemeralDefaults() -> (defaults: UserDefaults, suiteName: String) {
        let suite = "com.dotfiles.commandcenter.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (defaults, suite)
    }

    @Test func unprimedTelemetryRingBufferTracksRealTimestampsAndBaseline() {
        var ring = TelemetryRingBuffer(unprimedCapacity: 4)
        #expect(ring.values.isEmpty)
        #expect(ring.timestamps.isEmpty)
        #expect(ring.sampleCount == 0)
        #expect(ring.hasPrimedHistory == false)

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let t1 = t0.addingTimeInterval(2)
        let t2 = t0.addingTimeInterval(5)
        let t3 = t0.addingTimeInterval(7)
        let t4 = t0.addingTimeInterval(10)

        ring.push(12.5, at: t0)
        #expect(ring.sampleCount == 1)
        #expect(ring.hasPrimedHistory == false)

        ring.push(24.0, at: t1)
        #expect(ring.sampleCount == 2)
        #expect(ring.hasPrimedHistory == true)
        #expect(ring.timeSpanSeconds == 2.0)

        ring.push(35.0, at: t2)
        ring.push(40.0, at: t3)
        ring.push(55.0, at: t4)

        #expect(ring.values == [24.0, 35.0, 40.0, 55.0])
        #expect(ring.timestamps == [t1, t2, t3, t4])
        #expect(ring.timeSpanSeconds == 8.0)
        #expect(ring.latest == 55.0)
        #expect(ring.peak == 55.0)
    }

    @Test func unifiedProcessProtectionGuardsCriticalProcessesAndOwners() {
        #expect(ProcessEntry.isProtected(pid: 0, name: "kernel_task", user: "root") == true)
        #expect(ProcessEntry.isProtected(pid: 1, name: "launchd", user: "root") == true)
        #expect(ProcessEntry.isProtected(pid: getpid(), name: "xctest", user: "me") == true)
        #expect(ProcessEntry.isProtected(pid: 312, name: "WindowServer", user: "_windowserver") == true)
        #expect(ProcessEntry.isProtected(pid: 410, name: "loginwindow", user: "gmarques") == true)
        #expect(ProcessEntry.isProtected(pid: 9200, name: "node", user: "gmarques") == false)
    }

    @Test func storePendingKillConfirmationUsesAccurateTitles() {
        let (defaults, suite) = makeEphemeralDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CommandCenterStore(userDefaults: defaults)
        #expect(store.pendingKillPID == nil)

        store.requestSignal(pid: 4242, signal: SIGTERM, label: "SIGTERM", name: "node")
        #expect(store.pendingKillPID == 4242)
        #expect(store.pendingKillSignal == SIGTERM)
        #expect(store.pendingKillTargetName == "node")
        #expect(store.pendingKillConfirmTitle == "Confirm Quit")

        store.cancelPendingKill()
        #expect(store.pendingKillPID == nil)
        #expect(store.pendingKillTargetName == nil)

        store.requestSignal(pid: 4242, signal: SIGKILL, label: "SIGKILL", name: "node")
        #expect(store.pendingKillPID == 4242)
        #expect(store.pendingKillSignal == SIGKILL)
        #expect(store.pendingKillConfirmTitle == "Confirm Kill")
    }

    @Test func storePendingAgentConfirmationGatesStopAndRestart() {
        let (defaults, suite) = makeEphemeralDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CommandCenterStore(userDefaults: defaults)
        let runningAgent = LaunchAgentEntry(
            label: "com.dotfiles.core",
            domain: "gui/501",
            status: "Running",
            pid: 901,
            lastExitCode: 0,
            isCrashLoop: false
        )

        store.toggleAgent(runningAgent)
        #expect(store.pendingAgentAction == PendingAgentAction(agent: runningAgent, kind: .stop))

        store.cancelPendingAgentAction()
        #expect(store.pendingAgentAction == nil)

        store.requestAgentAction(runningAgent, kind: .restart)
        #expect(store.pendingAgentAction == PendingAgentAction(agent: runningAgent, kind: .restart))
    }

    @Test func storePauseStateAndTelemetryTimestampsUpdateCleanly() {
        let (defaults, suite) = makeEphemeralDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CommandCenterStore(userDefaults: defaults)
        #expect(store.isLiveSampling == true)
        #expect(store.hasPrimedHistory == false)

        let t0 = Date(timeIntervalSince1970: 1_700_000_100)
        let t1 = t0.addingTimeInterval(1.5)
        store.recordTelemetrySampleForTesting(
            SystemTelemetrySnapshot(
                timestamp: t0,
                cpu: CPUSample(totalPercent: 18),
                memory: MemorySample(usedBytes: 4_000_000_000, totalBytes: 16_000_000_000),
                network: NetworkSample(downMbps: 12, upMbps: 3)
            )
        )
        #expect(store.hasPrimedHistory == false)
        #expect(store.sampleCount == 1)

        store.recordTelemetrySampleForTesting(
            SystemTelemetrySnapshot(
                timestamp: t1,
                cpu: CPUSample(totalPercent: 25),
                memory: MemorySample(usedBytes: 5_000_000_000, totalBytes: 16_000_000_000),
                network: NetworkSample(downMbps: 44, upMbps: 9)
            )
        )
        #expect(store.hasPrimedHistory == true)
        #expect(store.cpuHistory.timestamps == [t0, t1])
        #expect(store.netDownMbpsHistory.values == [12, 44])

        store.toggleLiveSampling()
        #expect(store.isLiveSampling == false)
        #expect(store.toastMessage == "Live sampling paused")

        store.toggleLiveSampling()
        #expect(store.isLiveSampling == true)
        #expect(store.toastMessage == "Live sampling resumed")
    }

    @Test func storeSinglePassLogCountsAndSidebarWidthPersistence() {
        let (defaults, suite) = makeEphemeralDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CommandCenterStore(userDefaults: defaults)
        store.sidebarWidth = 264
        store.persistSidebarWidth()

        let reloaded = CommandCenterStore(userDefaults: defaults)
        #expect(reloaded.sidebarWidth == 264)

        reloaded.sidebarWidth = 999
        reloaded.persistSidebarWidth()
        #expect(reloaded.sidebarWidth == CommandCenterStore.maxSidebarWidth)

        let entries = [
            LogEntry(id: 1, timestamp: "12:00:00.000", level: .fault, processName: "Core", pid: 10, subsystem: "sub", category: "cat", threadID: "0x1", activityID: "0x1", message: "f1", rawJSON: "{}"),
            LogEntry(id: 2, timestamp: "12:00:01.000", level: .error, processName: "Core", pid: 10, subsystem: "sub", category: "cat", threadID: "0x1", activityID: "0x1", message: "e1", rawJSON: "{}"),
            LogEntry(id: 3, timestamp: "12:00:02.000", level: .error, processName: "VPN", pid: 11, subsystem: "sub", category: "cat", threadID: "0x1", activityID: "0x1", message: "e2", rawJSON: "{}"),
            LogEntry(id: 4, timestamp: "12:00:03.000", level: .debug, processName: "Files", pid: 12, subsystem: "sub", category: "cat", threadID: "0x1", activityID: "0x1", message: "d1", rawJSON: "{}")
        ]
        reloaded.ingestLogsForTesting(entries)

        #expect(reloaded.logCount(for: nil) == 4)
        #expect(reloaded.logCount(for: .fault) == 1)
        #expect(reloaded.logCount(for: .error) == 2)
        #expect(reloaded.logCount(for: .debug) == 1)
        #expect(reloaded.logCount(for: .warn) == 0)
        #expect(reloaded.faultAndErrorCount == 3)

        reloaded.clearLogs()
        #expect(reloaded.logCount(for: nil) == 0)
        #expect(reloaded.faultAndErrorCount == 0)
    }
}
