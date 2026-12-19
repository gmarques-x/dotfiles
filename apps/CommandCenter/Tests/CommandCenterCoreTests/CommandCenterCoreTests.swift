import CommandCenterCore
import Foundation
import Testing

@Test func nettopParserParsesCSVRows() {
    let sample = """
    ,bytes_in,bytes_out,
    kernel_task.0,30562,25116,
    mDNSResponder.485,20978740,5723856,
    Google Chrome Helper.5510,1048576,262144,
    """
    let rows = NettopParser.parse(csvOutput: sample)
    #expect(rows.count == 3)
    #expect(rows[0] == NettopRow(pid: 0, processName: "kernel_task", bytesIn: 30562, bytesOut: 25116))
    #expect(rows[1].pid == 485)
    #expect(rows[1].bytesIn == 20_978_740)
    #expect(rows[2].processName == "Google Chrome Helper")
    #expect(rows[2].pid == 5510)
}

@Test func lsofParserSortsListenFirstAndDeduplicates() {
    let sample = """
    COMMAND     PID     USER   FD   TYPE             DEVICE SIZE/OFF NODE NAME
    node       7304 gmarques   12u  IPv4 0x1      0t0  TCP 127.0.0.1:5173 (LISTEN)
    node       7304 gmarques   12u  IPv4 0x1      0t0  TCP 127.0.0.1:5173 (LISTEN)
    Chrome     5510 gmarques   22u  IPv4 0x2      0t0  TCP 10.0.0.2:51234->142.250.1.1:443 (ESTABLISHED)
    mDNS       485  _mdns      10u  IPv4 0x3      0t0  UDP *:5353
    """
    let sockets = LsofParser.parse(output: sample)
    #expect(sockets.count == 3)
    #expect(sockets[0].state == "LISTEN")
    #expect(sockets[0].processName == "node")
    #expect(sockets[1].state == "ESTABLISHED")
    #expect(sockets[2].proto == "UDP")
}

@Test func logStreamParserParsesNDJSONEvent() {
    let line = #"{"messageType":"Error","eventType":"logEvent","subsystem":"com.dotfiles.core","category":"themes","threadID":42,"activityIdentifier":7,"processID":912,"timestamp":"2026-12-19 12:27:58.687642+0000","processImagePath":"/Applications/Core.app/Contents/MacOS/Core","eventMessage":"Failed to reload palette"}"#
    let entry = LogStreamParser.parseNDJSONLine(line, id: 77)
    #expect(entry != nil)
    #expect(entry?.id == 77)
    #expect(entry?.level == .error)
    #expect(entry?.processName == "Core")
    #expect(entry?.pid == 912)
    #expect(entry?.subsystem == "com.dotfiles.core")
    #expect(entry?.timestamp == "12:27:58.687")
    #expect(entry?.message == "Failed to reload palette")
}

@Test func networkQualityParserConvertsBitsPerSecondToMbps() {
    let json = #"{"dl_throughput":524000000,"ul_throughput":212000000,"base_rtt":11.5,"responsiveness":1420.4,"dl_responsiveness":1500,"ul_responsiveness":1310,"interface_name":"en0","test_endpoint":"edge.apple.com"}"#
    let res = NetworkQualityParser.parse(jsonData: Data(json.utf8))
    #expect(res != nil)
    #expect(res?.downloadMbps == 524.0)
    #expect(res?.uploadMbps == 212.0)
    #expect(res?.baseRTTMs == 11.5)
    #expect(res?.responsivenessRPM == 1420)
    #expect(res?.interfaceName == "en0")
    #expect(res?.endpointName == "edge.apple.com")
}

@Test func launchctlParserFlagsCrashLoopServices() {
    let sample = """
    PID\tStatus\tLabel
    912\t0\tcom.dotfiles.core
    -\t255\tcom.openssh.ssh-agent
    -\t0\tcom.apple.quicklook
    """
    let agents = LaunchctlParser.parse(output: sample, domain: "gui/501")
    #expect(agents.count == 3)
    #expect(agents[0].label == "com.openssh.ssh-agent")
    #expect(agents[0].isCrashLoop == true)
    #expect(agents[1].label == "com.dotfiles.core")
    #expect(agents[1].status == "Running")
    #expect(agents[2].status == "Stopped")
}

@Test func telemetryRingBufferAndMbpsScaling() {
    var ring = TelemetryRingBuffer(capacity: 4, initialValue: 0)
    ring.push(10)
    ring.push(20)
    ring.push(30)
    ring.push(40)
    ring.push(50)
    #expect(ring.values == [20, 30, 40, 50])
    #expect(ring.latest == 50)
    #expect(ring.peak == 50)
    #expect(TelemetryRingBuffer.niceMbpsUpperBound(for: 3) == 10)
    #expect(TelemetryRingBuffer.niceMbpsUpperBound(for: 42) == 50)
    #expect(TelemetryRingBuffer.niceMbpsUpperBound(for: 780) == 1000)
}

@Test func processFilterEngineSortsByCPUAndMemory() {
    let list = [
        ProcessEntry(pid: 10, ppid: 1, name: "Alpha", user: "me", category: .app, cpuPercent: 12.0, memMB: 5200, threads: 10, state: "Running"),
        ProcessEntry(pid: 20, ppid: 1, name: "Beta", user: "me", category: .dev, cpuPercent: 64.0, memMB: 800, threads: 8, state: "Running"),
        ProcessEntry(pid: 30, ppid: 1, name: "Gamma", user: "root", category: .system, cpuPercent: 2.0, memMB: 120, threads: 4, state: "Sleeping")
    ]
    let byCPU = ProcessFilterEngine.filterAndSort(processes: list, category: .all, searchQuery: "", sortKey: .cpu, ascending: false)
    #expect(byCPU.map(\.name) == ["Beta", "Alpha", "Gamma"])

    let byMem = ProcessFilterEngine.filterAndSort(processes: list, category: .all, searchQuery: "", sortKey: .memMB, ascending: false)
    #expect(byMem.map(\.name) == ["Alpha", "Beta", "Gamma"])

    let issues = ProcessFilterEngine.filterAndSort(processes: list, category: .issues, searchQuery: "", sortKey: .cpu, ascending: false)
    #expect(issues.map(\.name) == ["Beta"])
}
