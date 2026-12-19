import AppKit
import Darwin
import Foundation

public struct ProcessFilterEngine {
    public static func filterAndSort(
        processes: [ProcessEntry],
        category: ProcessCategory,
        searchQuery: String,
        sortKey: ProcessSortKey,
        ascending: Bool
    ) -> [ProcessEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let filtered = processes.filter { entry in
            switch category {
            case .all:
                break
            case .app:
                guard entry.category == .app else { return false }
            case .dev:
                guard entry.category == .dev else { return false }
            case .system:
                guard entry.category == .system else { return false }
            case .issues:
                guard entry.isIssue else { return false }
            }

            if q.isEmpty { return true }
            return entry.name.lowercased().contains(q)
                || String(entry.pid).contains(q)
                || entry.user.lowercased().contains(q)
                || entry.binaryPath.lowercased().contains(q)
        }

        return filtered.sorted { a, b in
            let order: ComparisonResult
            switch sortKey {
            case .name:
                order = a.name.localizedCaseInsensitiveCompare(b.name)
            case .pid:
                order = a.pid == b.pid ? .orderedSame : (a.pid < b.pid ? .orderedAscending : .orderedDescending)
            case .user:
                order = a.user.localizedCaseInsensitiveCompare(b.user)
            case .cpu:
                order = a.cpuPercent == b.cpuPercent ? .orderedSame : (a.cpuPercent < b.cpuPercent ? .orderedAscending : .orderedDescending)
            case .memMB:
                order = a.memMB == b.memMB ? .orderedSame : (a.memMB < b.memMB ? .orderedAscending : .orderedDescending)
            case .threads:
                order = a.threads == b.threads ? .orderedSame : (a.threads < b.threads ? .orderedAscending : .orderedDescending)
            case .state:
                order = a.state.localizedCaseInsensitiveCompare(b.state)
            }
            if order == .orderedSame {
                return a.pid < b.pid
            }
            return ascending ? (order == .orderedAscending) : (order == .orderedDescending)
        }
    }
}

public enum ProcessSignalError: LocalizedError, Sendable {
    case protectedPID(Int32)
    case syscallFailed(Int32, String)

    public var errorDescription: String? {
        switch self {
        case .protectedPID(let pid):
            return "Refusing to signal protected process (PID \(pid))."
        case .syscallFailed(_, let msg):
            return msg
        }
    }
}

public final class ProcessCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var prevCPUTimesNs: [Int32: UInt64] = [:]
    private var prevSampleTime: TimeInterval = 0
    private var userCache: [uid_t: String] = [:]
    private let timebaseNumer: UInt64
    private let timebaseDenom: UInt64

    private static let devKeywords: Set<String> = [
        "swift", "swift-frontend", "swiftc", "clang", "clang++", "xcodebuild", "sourcekit-lsp",
        "node", "vite", "next-server", "bun", "deno", "npm", "pnpm", "yarn",
        "python", "python3", "ruby", "go", "rustc", "cargo", "java", "gradle",
        "postgres", "mysqld", "redis-server", "sqlite3", "dockerd", "orbstack", "orbstack-helper",
        "containerd", "nvim", "vim", "git", "rg", "jq", "ghostty", "tmux"
    ]

    public init() {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        timebaseNumer = UInt64(max(1, info.numer))
        timebaseDenom = UInt64(max(1, info.denom))
    }

    public typealias RunningAppMeta = (name: String, bundleID: String?, isRegular: Bool)

    public func sampleProcesses(
        bandwidthByPID: [Int32: (downMbps: Double, upMbps: Double, iface: String)] = [:],
        runningApps: [Int32: RunningAppMeta]? = nil
    ) -> [ProcessEntry] {
        let runningAppsMap: [Int32: RunningAppMeta]
        if let runningApps {
            runningAppsMap = runningApps
        } else {
            runningAppsMap = MainActor.assumeIsolatedIfMain {
                var map: [Int32: RunningAppMeta] = [:]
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
        }

        let estimated = proc_listallpids(nil, 0)
        let capacity = max(512, Int(estimated) + 128)
        var pids = [Int32](repeating: 0, count: capacity)
        let bytesReturned = proc_listallpids(&pids, Int32(capacity * MemoryLayout<Int32>.stride))
        let count = bytesReturned > 0 ? Int(bytesReturned) : 0

        let nowUptime = ProcessInfo.processInfo.systemUptime
        let nowWall = Date().timeIntervalSince1970

        var nextCPUTimes: [Int32: UInt64] = [:]
        nextCPUTimes.reserveCapacity(count)

        let (prevMap, prevTime) = lock.withLock { (prevCPUTimesNs, prevSampleTime) }
        let elapsedNs: Double = (prevTime > 0 && nowUptime > prevTime) ? (nowUptime - prevTime) * 1_000_000_000.0 : 0

        var entries: [ProcessEntry] = []
        entries.reserveCapacity(count)

        for i in 0..<count {
            let pid = pids[i]
            if pid < 0 { continue }

            var taskInfo = proc_taskallinfo()
            let taskSize = Int32(MemoryLayout<proc_taskallinfo>.stride)
            let gotTask = proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &taskInfo, taskSize)
            guard gotTask == taskSize else { continue }

            let totalMach = taskInfo.ptinfo.pti_total_user &+ taskInfo.ptinfo.pti_total_system
            let totalNs = (totalMach &* timebaseNumer) / timebaseDenom
            nextCPUTimes[pid] = totalNs

            let cpuPercent: Double
            if elapsedNs > 0, let prevNs = prevMap[pid], totalNs >= prevNs {
                cpuPercent = min(1600.0, max(0.0, (Double(totalNs - prevNs) / elapsedNs) * 100.0))
            } else {
                cpuPercent = 0.0
            }

            // Physical memory footprint via rusage v4, falling back to resident size
            var rusage = rusage_info_v4()
            let memBytes: UInt64
            let ruResult = withUnsafeMutablePointer(to: &rusage) { ptr -> Int32 in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { opaque in
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, opaque)
                }
            }
            if ruResult == 0 && rusage.ri_phys_footprint > 0 {
                memBytes = rusage.ri_phys_footprint
            } else {
                memBytes = taskInfo.ptinfo.pti_resident_size
            }
            let memMB = Double(memBytes) / 1_048_576.0

            let ppid = Int32(taskInfo.pbsd.pbi_ppid)
            let uid = taskInfo.pbsd.pbi_uid
            let userName = resolveUsername(uid: uid)

            // Resolve binary path & name
            var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
            let pathLen = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
            let binaryPath: String
            if pathLen > 0 {
                binaryPath = String(decoding: pathBuf.prefix(Int(pathLen)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            } else {
                binaryPath = ""
            }

            let rawBSDName = withUnsafePointer(to: taskInfo.pbsd.pbi_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: 32) { cStr in
                    String(cString: cStr)
                }
            }
            let rawComm = withUnsafePointer(to: taskInfo.pbsd.pbi_comm) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: 16) { cStr in
                    String(cString: cStr)
                }
            }

            let appMeta = runningAppsMap[pid]
            let name: String
            if let appName = appMeta?.name, !appName.isEmpty {
                name = appName
            } else if !binaryPath.isEmpty {
                name = URL(fileURLWithPath: binaryPath).lastPathComponent
            } else if !rawBSDName.isEmpty {
                name = rawBSDName
            } else if !rawComm.isEmpty {
                name = rawComm
            } else {
                name = "pid \(pid)"
            }

            let category = classify(
                name: name,
                binaryPath: binaryPath,
                user: userName,
                isGUIApp: appMeta?.isRegular == true
            )

            let startSec = TimeInterval(taskInfo.pbsd.pbi_start_tvsec)
            let uptimeStr: String
            if startSec > 0 && nowWall > startSec {
                uptimeStr = formatDuration(nowWall - startSec)
            } else {
                uptimeStr = "—"
            }

            let stateStr: String
            switch taskInfo.pbsd.pbi_status {
            case UInt32(SSTOP): stateStr = "Suspended"
            case UInt32(SZOMB): stateStr = "Zombie"
            case UInt32(SRUN): stateStr = cpuPercent > 0.2 ? "Running" : "Sleeping"
            default: stateStr = cpuPercent > 0.8 ? "Running" : "Sleeping"
            }

            let bw = bandwidthByPID[pid]
            entries.append(ProcessEntry(
                pid: pid,
                ppid: ppid,
                name: name,
                user: userName,
                category: category,
                cpuPercent: cpuPercent,
                memMB: memMB,
                downMbps: bw?.downMbps ?? 0,
                upMbps: bw?.upMbps ?? 0,
                interfaceName: bw?.iface ?? "—",
                threads: Int(taskInfo.ptinfo.pti_threadnum),
                state: stateStr,
                arch: "arm64",
                uptime: uptimeStr,
                binaryPath: binaryPath,
                bundleIdentifier: appMeta?.bundleID,
                isProtected: ProcessEntry.isProtected(pid: pid, name: name, user: userName)
            ))
        }

        lock.withLock {
            prevCPUTimesNs = nextCPUTimes
            prevSampleTime = nowUptime
        }

        return entries
    }

    public static func sendSignal(pid: Int32, signal: Int32) throws {
        if ProcessEntry.isProtected(pid: pid) {
            throw ProcessSignalError.protectedPID(pid)
        }
        let rc = Darwin.kill(pid, signal)
        if rc != 0 {
            let err = errno
            let msg = String(cString: strerror(err))
            throw ProcessSignalError.syscallFailed(err, "Failed to send signal \(signal) to PID \(pid): \(msg)")
        }
    }

    public static func fetchArguments(pid: Int32) -> String {
        guard pid > 0 else { return "" }
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size: Int = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0, size < 262_144 else {
            return ""
        }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size >= MemoryLayout<Int32>.size else {
            return ""
        }
        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var idx = MemoryLayout<Int32>.size
        // Skip executable path
        while idx < size && buffer[idx] != 0 { idx += 1 }
        while idx < size && buffer[idx] == 0 { idx += 1 }

        var args: [String] = []
        args.reserveCapacity(min(Int(max(0, argc)), 32))
        while idx < size && args.count < Int(max(0, argc)) && args.count < 32 {
            let start = idx
            while idx < size && buffer[idx] != 0 { idx += 1 }
            if idx > start {
                args.append(String(decoding: buffer[start..<idx], as: UTF8.self))
            }
            while idx < size && buffer[idx] == 0 { idx += 1 }
        }
        return args.joined(separator: " ")
    }

    public static func fetchOpenFilesAndSockets(pid: Int32, limit: Int = 24) -> [String] {
        guard pid > 0 else { return [] }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = ["-nP", "-a", "-p", String(pid), "-Fn"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard let text = String(data: data, encoding: .utf8) else { return [] }
            var results: [String] = []
            var seen: Set<String> = []
            for rawLine in text.split(separator: "\n") where rawLine.hasPrefix("n") {
                let value = String(rawLine.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
                if value.isEmpty || value == "/" || seen.contains(value) { continue }
                seen.insert(value)
                results.append(value)
                if results.count >= limit { break }
            }
            return results
        } catch {
            return []
        }
    }

    private func resolveUsername(uid: uid_t) -> String {
        if let cached = lock.withLock({ userCache[uid] }) {
            return cached
        }
        let name: String
        if let pw = getpwuid(uid), let cName = pw.pointee.pw_name {
            name = String(cString: cName)
        } else {
            name = String(uid)
        }
        lock.withLock {
            userCache[uid] = name
        }
        return name
    }

    private func classify(name: String, binaryPath: String, user: String, isGUIApp: Bool) -> ProcessCategory {
        let lowerName = name.lowercased()
        if Self.devKeywords.contains(lowerName)
            || lowerName.hasPrefix("node")
            || lowerName.hasPrefix("python")
            || lowerName.hasPrefix("swift")
            || binaryPath.contains("/opt/homebrew/")
            || binaryPath.contains("/CommandLineTools/") {
            return .dev
        }
        if isGUIApp || binaryPath.hasPrefix("/Applications/") || binaryPath.hasPrefix("/System/Applications/") {
            return .app
        }
        if user == "root" || user.hasPrefix("_") || binaryPath.hasPrefix("/System/") || binaryPath.hasPrefix("/usr/libexec/") {
            return .system
        }
        return .system
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let days = total / 86_400
        let hours = (total % 86_400) / 3_600
        let mins = (total % 3_600) / 60
        let secs = total % 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(mins)m" }
        if mins > 0 { return "\(mins)m \(secs)s" }
        return "\(secs)s"
    }
}

private extension MainActor {
    static func assumeIsolatedIfMain<T: Sendable>(_ operation: @MainActor () -> T) -> T {
        if Thread.isMainThread {
            return MainActor.assumeIsolated(operation)
        }
        return DispatchQueue.main.sync {
            MainActor.assumeIsolated(operation)
        }
    }
}
