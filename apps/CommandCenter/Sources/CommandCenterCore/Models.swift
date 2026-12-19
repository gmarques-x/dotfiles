import Foundation

public struct HardwareInfo: Equatable, Sendable {
    public let modelName: String
    public let chipName: String
    public let totalMemoryBytes: UInt64
    public let totalCores: Int
    public let perfCores: Int
    public let effCores: Int
    public let osVersionString: String
    public let bootTime: Date

    public init(
        modelName: String,
        chipName: String,
        totalMemoryBytes: UInt64,
        totalCores: Int,
        perfCores: Int,
        effCores: Int,
        osVersionString: String,
        bootTime: Date
    ) {
        self.modelName = modelName
        self.chipName = chipName
        self.totalMemoryBytes = totalMemoryBytes
        self.totalCores = totalCores
        self.perfCores = perfCores
        self.effCores = effCores
        self.osVersionString = osVersionString
        self.bootTime = bootTime
    }

    public var totalMemoryGB: Double {
        Double(totalMemoryBytes) / 1_073_741_824.0
    }

    public var uptimeString: String {
        let elapsed = max(0, Int(Date().timeIntervalSince(bootTime)))
        let days = elapsed / 86_400
        let hours = (elapsed % 86_400) / 3_600
        let mins = (elapsed % 3_600) / 60
        if days > 0 {
            return "\(days)d \(hours)h"
        } else if hours > 0 {
            return "\(hours)h \(mins)m"
        } else {
            return "\(mins)m"
        }
    }

    public static let placeholder = HardwareInfo(
        modelName: "Mac",
        chipName: "Apple Silicon",
        totalMemoryBytes: 16 * 1_073_741_824,
        totalCores: 8,
        perfCores: 4,
        effCores: 4,
        osVersionString: "macOS",
        bootTime: Date()
    )
}

public struct CPUSample: Equatable, Sendable {
    public let totalPercent: Double
    public let userPercent: Double
    public let systemPercent: Double
    public let idlePercent: Double
    public let perCorePercent: [Double]

    public init(
        totalPercent: Double = 0,
        userPercent: Double = 0,
        systemPercent: Double = 0,
        idlePercent: Double = 100,
        perCorePercent: [Double] = []
    ) {
        self.totalPercent = totalPercent
        self.userPercent = userPercent
        self.systemPercent = systemPercent
        self.idlePercent = idlePercent
        self.perCorePercent = perCorePercent
    }
}

public enum MemoryPressureLevel: String, Equatable, Sendable {
    case nominal = "Nominal"
    case warn = "Elevated"
    case critical = "Critical"
}

public struct MemorySample: Equatable, Sendable {
    public let usedBytes: UInt64
    public let totalBytes: UInt64
    public let appBytes: UInt64
    public let wiredBytes: UInt64
    public let compressedBytes: UInt64
    public let cachedBytes: UInt64
    public let swapUsedBytes: UInt64
    public let pressureLevel: MemoryPressureLevel

    public init(
        usedBytes: UInt64 = 0,
        totalBytes: UInt64 = 1,
        appBytes: UInt64 = 0,
        wiredBytes: UInt64 = 0,
        compressedBytes: UInt64 = 0,
        cachedBytes: UInt64 = 0,
        swapUsedBytes: UInt64 = 0,
        pressureLevel: MemoryPressureLevel = .nominal
    ) {
        self.usedBytes = usedBytes
        self.totalBytes = max(1, totalBytes)
        self.appBytes = appBytes
        self.wiredBytes = wiredBytes
        self.compressedBytes = compressedBytes
        self.cachedBytes = cachedBytes
        self.swapUsedBytes = swapUsedBytes
        self.pressureLevel = pressureLevel
    }

    public var usedPercent: Double {
        min(100, max(0, (Double(usedBytes) / Double(totalBytes)) * 100.0))
    }

    public var usedGB: Double { Double(usedBytes) / 1_073_741_824.0 }
    public var totalGB: Double { Double(totalBytes) / 1_073_741_824.0 }
    public var appGB: Double { Double(appBytes) / 1_073_741_824.0 }
    public var wiredGB: Double { Double(wiredBytes) / 1_073_741_824.0 }
    public var compressedGB: Double { Double(compressedBytes) / 1_073_741_824.0 }
    public var cachedGB: Double { Double(cachedBytes) / 1_073_741_824.0 }
    public var swapUsedMB: Double { Double(swapUsedBytes) / 1_048_576.0 }
}

public struct ThermalPowerSample: Equatable, Sendable {
    public let gpuPercent: Double?
    public let batteryPercent: Int?
    public let isPluggedIn: Bool
    public let isCharging: Bool
    public let watts: Double?
    public let temperatureC: Double?
    public let thermalState: String

    public init(
        gpuPercent: Double? = nil,
        batteryPercent: Int? = nil,
        isPluggedIn: Bool = true,
        isCharging: Bool = false,
        watts: Double? = nil,
        temperatureC: Double? = nil,
        thermalState: String = "Nominal"
    ) {
        self.gpuPercent = gpuPercent
        self.batteryPercent = batteryPercent
        self.isPluggedIn = isPluggedIn
        self.isCharging = isCharging
        self.watts = watts
        self.temperatureC = temperatureC
        self.thermalState = thermalState
    }
}

public struct DiskSample: Equatable, Sendable {
    public let readMBps: Double
    public let writeMBps: Double
    public let freeBytes: UInt64
    public let totalBytes: UInt64

    public init(
        readMBps: Double = 0,
        writeMBps: Double = 0,
        freeBytes: UInt64 = 0,
        totalBytes: UInt64 = 0
    ) {
        self.readMBps = readMBps
        self.writeMBps = writeMBps
        self.freeBytes = freeBytes
        self.totalBytes = totalBytes
    }

    public var freeString: String {
        let tb = Double(freeBytes) / 1_000_000_000_000.0
        if tb >= 1.0 {
            return String(format: "%.2f TB free", tb)
        }
        let gb = Double(freeBytes) / 1_000_000_000.0
        return String(format: "%.0f GB free", gb)
    }
}

public struct NetworkSample: Equatable, Sendable {
    public let downMbps: Double
    public let upMbps: Double
    public let primaryInterface: String
    public let vpnInterface: String?

    public init(
        downMbps: Double = 0,
        upMbps: Double = 0,
        primaryInterface: String = "en0",
        vpnInterface: String? = nil
    ) {
        self.downMbps = downMbps
        self.upMbps = upMbps
        self.primaryInterface = primaryInterface
        self.vpnInterface = vpnInterface
    }

    public var displayInterfaceBadge: String {
        if let vpn = vpnInterface, !vpn.isEmpty {
            return vpn
        }
        return primaryInterface
    }
}

public struct SystemTelemetrySnapshot: Equatable, Sendable {
    public let timestamp: Date
    public let cpu: CPUSample
    public let memory: MemorySample
    public let thermal: ThermalPowerSample
    public let disk: DiskSample
    public let network: NetworkSample

    public init(
        timestamp: Date = Date(),
        cpu: CPUSample = CPUSample(),
        memory: MemorySample = MemorySample(),
        thermal: ThermalPowerSample = ThermalPowerSample(),
        disk: DiskSample = DiskSample(),
        network: NetworkSample = NetworkSample()
    ) {
        self.timestamp = timestamp
        self.cpu = cpu
        self.memory = memory
        self.thermal = thermal
        self.disk = disk
        self.network = network
    }
}

public struct TelemetryRingBuffer: Equatable, Sendable {
    public let capacity: Int
    public private(set) var values: [Double]
    public private(set) var timestamps: [Date]
    public private(set) var recordedCount: Int

    public init(capacity: Int = 60, initialValue: Double) {
        let clamped = max(2, capacity)
        self.capacity = clamped
        self.values = Array(repeating: initialValue, count: clamped)
        self.timestamps = Array(repeating: Date(), count: clamped)
        self.recordedCount = 0
    }

    public init(unprimedCapacity capacity: Int = 60) {
        let clamped = max(2, capacity)
        self.capacity = clamped
        self.values = []
        self.timestamps = []
        self.recordedCount = 0
    }

    public mutating func push(_ value: Double, at timestamp: Date = Date()) {
        values.append(value)
        timestamps.append(timestamp)
        recordedCount += 1
        if values.count > capacity {
            values.removeFirst(values.count - capacity)
        }
        if timestamps.count > capacity {
            timestamps.removeFirst(timestamps.count - capacity)
        }
    }

    public var sampleCount: Int {
        recordedCount
    }

    public var hasPrimedHistory: Bool {
        recordedCount >= 2 && values.count >= 2
    }

    public var timeSpanSeconds: TimeInterval {
        guard let first = timestamps.first, let last = timestamps.last, timestamps.count >= 2 else {
            return 0
        }
        return max(0, last.timeIntervalSince(first))
    }

    public var latest: Double {
        values.last ?? 0
    }

    public var peak: Double {
        values.max() ?? 0
    }

    public static func niceMbpsUpperBound(for maxValue: Double) -> Double {
        let tiers: [Double] = [10, 20, 50, 100, 200, 400, 600, 800, 1000, 1200, 1600, 2000, 2500]
        let needed = max(maxValue, 4.0)
        for tier in tiers {
            if needed <= tier * 0.92 {
                return tier
            }
        }
        return ceil(needed / 500.0) * 500.0
    }
}

public enum ProcessCategory: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case app = "User Apps"
    case dev = "Developer"
    case system = "System"
    case issues = "High CPU / Issues"

    public var id: String { rawValue }
}

public enum ProcessSortKey: String, CaseIterable, Sendable {
    case name
    case pid
    case user
    case cpu
    case memMB
    case threads
    case state
}

public enum NetworkBandwidthSort: String, CaseIterable, Identifiable, Sendable {
    case total = "Total"
    case down = "Download ↓"
    case up = "Upload ↑"

    public var id: String { rawValue }
}

public struct ProcessEntry: Identifiable, Equatable, Sendable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let ppid: Int32
    public let name: String
    public let user: String
    public let category: ProcessCategory
    public let cpuPercent: Double
    public let memMB: Double
    public let downMbps: Double
    public let upMbps: Double
    public let interfaceName: String
    public let threads: Int
    public let state: String
    public let arch: String
    public let uptime: String
    public let binaryPath: String
    public let bundleIdentifier: String?
    public let isProtected: Bool

    public init(
        pid: Int32,
        ppid: Int32,
        name: String,
        user: String,
        category: ProcessCategory,
        cpuPercent: Double,
        memMB: Double,
        downMbps: Double = 0,
        upMbps: Double = 0,
        interfaceName: String = "—",
        threads: Int,
        state: String,
        arch: String = "arm64",
        uptime: String = "—",
        binaryPath: String = "",
        bundleIdentifier: String? = nil,
        isProtected: Bool = false
    ) {
        self.pid = pid
        self.ppid = ppid
        self.name = name
        self.user = user
        self.category = category
        self.cpuPercent = cpuPercent
        self.memMB = memMB
        self.downMbps = downMbps
        self.upMbps = upMbps
        self.interfaceName = interfaceName
        self.threads = threads
        self.state = state
        self.arch = arch
        self.uptime = uptime
        self.binaryPath = binaryPath
        self.bundleIdentifier = bundleIdentifier
        self.isProtected = isProtected
    }

    public var totalMbps: Double { downMbps + upMbps }

    public var isIssue: Bool {
        cpuPercent >= 35.0 || state == "Stopped" || state == "Zombie"
    }

    public static let protectedSystemOwners: Set<String> = ["_windowserver"]
    public static let protectedSystemNames: Set<String> = [
        "kernel_task",
        "launchd",
        "WindowServer",
        "loginwindow"
    ]

    public static func isProtected(pid: Int32, name: String? = nil, user: String? = nil) -> Bool {
        if pid <= 1 || pid == getpid() {
            return true
        }
        if let user, protectedSystemOwners.contains(user) {
            return true
        }
        if let name, protectedSystemNames.contains(name) {
            return true
        }
        return false
    }
}

public struct SocketEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let endpoint: String
    public let proto: String
    public let state: String
    public let processName: String
    public let pid: Int32

    public init(
        id: String,
        endpoint: String,
        proto: String,
        state: String,
        processName: String,
        pid: Int32
    ) {
        self.id = id
        self.endpoint = endpoint
        self.proto = proto
        self.state = state
        self.processName = processName
        self.pid = pid
    }
}

public enum LogLevel: String, CaseIterable, Identifiable, Sendable {
    case fault = "FAULT"
    case error = "ERROR"
    case warn = "WARN"
    case `default` = "DEFAULT"
    case info = "INFO"
    case debug = "DEBUG"

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .fault: return "Fault"
        case .error: return "Error"
        case .warn: return "Warn"
        case .default: return "Default"
        case .info: return "Info"
        case .debug: return "Debug"
        }
    }
}

public struct LogEntry: Identifiable, Equatable, Sendable {
    public let id: UInt64
    public let timestamp: String
    public let level: LogLevel
    public let processName: String
    public let pid: Int32
    public let subsystem: String
    public let category: String
    public let threadID: String
    public let activityID: String
    public let message: String
    public let rawJSON: String

    public init(
        id: UInt64,
        timestamp: String,
        level: LogLevel,
        processName: String,
        pid: Int32,
        subsystem: String,
        category: String,
        threadID: String,
        activityID: String,
        message: String,
        rawJSON: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.processName = processName
        self.pid = pid
        self.subsystem = subsystem
        self.category = category
        self.threadID = threadID
        self.activityID = activityID
        self.message = message
        self.rawJSON = rawJSON
    }
}

public struct LaunchAgentEntry: Identifiable, Equatable, Sendable {
    public var id: String { "\(domain)/\(label)" }
    public let label: String
    public let domain: String
    public let status: String
    public let pid: Int32?
    public let lastExitCode: Int32
    public let isCrashLoop: Bool

    public init(
        label: String,
        domain: String,
        status: String,
        pid: Int32?,
        lastExitCode: Int32,
        isCrashLoop: Bool
    ) {
        self.label = label
        self.domain = domain
        self.status = status
        self.pid = pid
        self.lastExitCode = lastExitCode
        self.isCrashLoop = isCrashLoop
    }
}

public enum SpeedTestPhase: String, Equatable, Sendable {
    case idle = "Idle"
    case latency = "Latency…"
    case download = "Download…"
    case upload = "Upload…"
    case complete = "Complete"
    case stopped = "Stopped"
    case failed = "Failed"
}

public struct SpeedTestSnapshot: Equatable, Sendable {
    public var isRunning: Bool
    public var phase: SpeedTestPhase
    public var progress: Double
    public var downloadMbps: Double?
    public var downloadPeakMbps: Double
    public var uploadMbps: Double?
    public var uploadPeakMbps: Double
    public var baseRTTMs: Double?
    public var loadedRTTMs: Double?
    public var responsivenessRPM: Int?
    public var downloadRPM: Int?
    public var uploadRPM: Int?
    public var interfaceName: String?
    public var endpointName: String?
    public var lastRunTimestamp: String?
    public var errorMessage: String?

    public init(
        isRunning: Bool = false,
        phase: SpeedTestPhase = .idle,
        progress: Double = 0,
        downloadMbps: Double? = nil,
        downloadPeakMbps: Double = 0,
        uploadMbps: Double? = nil,
        uploadPeakMbps: Double = 0,
        baseRTTMs: Double? = nil,
        loadedRTTMs: Double? = nil,
        responsivenessRPM: Int? = nil,
        downloadRPM: Int? = nil,
        uploadRPM: Int? = nil,
        interfaceName: String? = nil,
        endpointName: String? = nil,
        lastRunTimestamp: String? = nil,
        errorMessage: String? = nil
    ) {
        self.isRunning = isRunning
        self.phase = phase
        self.progress = progress
        self.downloadMbps = downloadMbps
        self.downloadPeakMbps = downloadPeakMbps
        self.uploadMbps = uploadMbps
        self.uploadPeakMbps = uploadPeakMbps
        self.baseRTTMs = baseRTTMs
        self.loadedRTTMs = loadedRTTMs
        self.responsivenessRPM = responsivenessRPM
        self.downloadRPM = downloadRPM
        self.uploadRPM = uploadRPM
        self.interfaceName = interfaceName
        self.endpointName = endpointName
        self.lastRunTimestamp = lastRunTimestamp
        self.errorMessage = errorMessage
    }
}

public enum ByteFormatters {
    public static func memoryMB(_ mb: Double) -> String {
        if mb >= 1024.0 {
            return String(format: "%.2f GB", mb / 1024.0)
        }
        return String(format: "%.0f MB", max(0, mb))
    }

    public static func mbps(_ value: Double) -> String {
        if value >= 100 {
            return String(format: "%.0f Mbps", value)
        }
        return String(format: "%.1f Mbps", max(0, value))
    }
}
