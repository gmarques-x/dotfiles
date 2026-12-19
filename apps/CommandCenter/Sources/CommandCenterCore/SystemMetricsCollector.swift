import Darwin
import Foundation
import IOKit

public final class SystemMetricsCollector: @unchecked Sendable {
    private let lock = NSLock()

    private struct CoreTicks {
        var user: UInt32
        var system: UInt32
        var idle: UInt32
        var nice: UInt32
    }

    private var prevCoreTicks: [CoreTicks] = []
    private var prevDiskReadBytes: UInt64 = 0
    private var prevDiskWriteBytes: UInt64 = 0
    private var prevDiskTime: TimeInterval = 0

    private var prevNetInBytes: UInt64 = 0
    private var prevNetOutBytes: UInt64 = 0
    private var prevNetTime: TimeInterval = 0
    private var hasPrevNetSample = false

    public init() {}

    public static func readHardwareInfo() -> HardwareInfo {
        let model = sysctlString("hw.model") ?? "Mac"
        let chip = sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
        let memBytes = sysctlUInt64("hw.memsize") ?? (16 * 1_073_741_824)
        let totalCores = Int(sysctlInt32("hw.ncpu") ?? Int32(ProcessInfo.processInfo.processorCount))
        let perfCores = Int(sysctlInt32("hw.perflevel0.physicalcpu") ?? Int32(totalCores))
        let effCores = Int(sysctlInt32("hw.perflevel1.physicalcpu") ?? 0)

        let os = ProcessInfo.processInfo.operatingSystemVersion
        let osStr = "macOS \(os.majorVersion).\(os.minorVersion)\(os.patchVersion > 0 ? ".\(os.patchVersion)" : "")"

        var boottime = timeval()
        var size = MemoryLayout<timeval>.stride
        let bootDate: Date
        if sysctlbyname("kern.boottime", &boottime, &size, nil, 0) == 0 {
            bootDate = Date(timeIntervalSince1970: TimeInterval(boottime.tv_sec) + TimeInterval(boottime.tv_usec) / 1_000_000.0)
        } else {
            bootDate = Date().addingTimeInterval(-ProcessInfo.processInfo.systemUptime)
        }

        return HardwareInfo(
            modelName: model,
            chipName: chip,
            totalMemoryBytes: memBytes,
            totalCores: max(1, totalCores),
            perfCores: perfCores,
            effCores: effCores,
            osVersionString: osStr,
            bootTime: bootDate
        )
    }

    public func sampleAll() -> SystemTelemetrySnapshot {
        SystemTelemetrySnapshot(
            timestamp: Date(),
            cpu: sampleCPU(),
            memory: sampleMemory(),
            thermal: sampleThermalPower(),
            disk: sampleDisk(),
            network: sampleNetwork()
        )
    }

    // MARK: - CPU (host_processor_info with vm_deallocate)

    public func sampleCPU() -> CPUSample {
        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0

        let kr = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfo,
            &numCPUInfo
        )
        guard kr == KERN_SUCCESS, let info = cpuInfo else {
            return CPUSample()
        }

        defer {
            let byteSize = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), byteSize)
        }

        let coreCount = Int(numCPUs)
        let stride = Int(CPU_STATE_MAX)
        var currentTicks: [CoreTicks] = []
        currentTicks.reserveCapacity(coreCount)

        for i in 0..<coreCount {
            let base = i * stride
            currentTicks.append(CoreTicks(
                user: UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]),
                system: UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]),
                idle: UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]),
                nice: UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])
            ))
        }

        return lock.withLock {
            defer { prevCoreTicks = currentTicks }
            guard prevCoreTicks.count == currentTicks.count, !prevCoreTicks.isEmpty else {
                return CPUSample(perCorePercent: Array(repeating: 0, count: coreCount))
            }

            var perCore: [Double] = []
            perCore.reserveCapacity(coreCount)
            var sumUser: Double = 0
            var sumSys: Double = 0
            var sumIdle: Double = 0

            for i in 0..<coreCount {
                let prev = prevCoreTicks[i]
                let curr = currentTicks[i]
                let dUser = Double(curr.user &- prev.user) + Double(curr.nice &- prev.nice)
                let dSys = Double(curr.system &- prev.system)
                let dIdle = Double(curr.idle &- prev.idle)
                let total = dUser + dSys + dIdle
                if total > 0 {
                    perCore.append(min(100, max(0, ((dUser + dSys) / total) * 100.0)))
                } else {
                    perCore.append(0)
                }
                sumUser += dUser
                sumSys += dSys
                sumIdle += dIdle
            }

            let grand = sumUser + sumSys + sumIdle
            guard grand > 0 else {
                return CPUSample(perCorePercent: perCore)
            }
            let uPct = (sumUser / grand) * 100.0
            let sPct = (sumSys / grand) * 100.0
            let iPct = (sumIdle / grand) * 100.0
            return CPUSample(
                totalPercent: min(100, max(0, uPct + sPct)),
                userPercent: uPct,
                systemPercent: sPct,
                idlePercent: iPct,
                perCorePercent: perCore
            )
        }
    }

    // MARK: - Memory (host_statistics64 + sysctl)

    public func sampleMemory() -> MemorySample {
        let totalBytes = Self.sysctlUInt64("hw.memsize") ?? (16 * 1_073_741_824)
        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let ps = UInt64(pageSize > 0 ? pageSize : 4096)

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else {
            return MemorySample(totalBytes: totalBytes)
        }

        let internalPages = UInt64(stats.internal_page_count)
        let purgeablePages = UInt64(stats.purgeable_count)
        let appPages = internalPages > purgeablePages ? (internalPages - purgeablePages) : internalPages
        let wiredPages = UInt64(stats.wire_count)
        let compressedPages = UInt64(stats.compressor_page_count)
        let cachedPages = UInt64(stats.external_page_count) + purgeablePages

        let appBytes = appPages * ps
        let wiredBytes = wiredPages * ps
        let compressedBytes = compressedPages * ps
        let cachedBytes = cachedPages * ps
        let usedBytes = min(totalBytes, appBytes + wiredBytes + compressedBytes)

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.stride
        let swapUsedBytes: UInt64
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 {
            swapUsedBytes = swap.xsu_used
        } else {
            swapUsedBytes = 0
        }

        let rawPressure = Self.sysctlInt32("kern.memorystatus_vm_pressure_level") ?? 1
        let pressure: MemoryPressureLevel
        switch rawPressure {
        case 4: pressure = .critical
        case 2: pressure = .warn
        default: pressure = .nominal
        }

        return MemorySample(
            usedBytes: usedBytes,
            totalBytes: totalBytes,
            appBytes: appBytes,
            wiredBytes: wiredBytes,
            compressedBytes: compressedBytes,
            cachedBytes: cachedBytes,
            swapUsedBytes: swapUsedBytes,
            pressureLevel: pressure
        )
    }

    // MARK: - GPU, Thermal & Battery (IOKit)

    public func sampleThermalPower() -> ThermalPowerSample {
        let gpuPercent = readIOAcceleratorUtilization()
        let battery = readBatteryInfo()

        let thermalState: String
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: thermalState = "Nominal"
        case .fair: thermalState = "Fair"
        case .serious: thermalState = "Serious"
        case .critical: thermalState = "Critical"
        @unknown default: thermalState = "Nominal"
        }

        return ThermalPowerSample(
            gpuPercent: gpuPercent,
            batteryPercent: battery.percent,
            isPluggedIn: battery.pluggedIn,
            isCharging: battery.charging,
            watts: battery.watts,
            temperatureC: battery.tempC,
            thermalState: thermalState
        )
    }

    private func readIOAcceleratorUtilization() -> Double? {
        guard let matching = IOServiceMatching("IOAccelerator") else { return nil }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let prop = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] else {
                continue
            }
            if let util = prop["Device Utilization %"] as? NSNumber {
                return min(100, max(0, util.doubleValue))
            }
            if let util = prop["Renderer Utilization %"] as? NSNumber {
                return min(100, max(0, util.doubleValue))
            }
        }
        return nil
    }

    private struct BatteryInfo {
        var percent: Int?
        var pluggedIn: Bool = true
        var charging: Bool = false
        var watts: Double?
        var tempC: Double?
    }

    private func readBatteryInfo() -> BatteryInfo {
        guard let matching = IOServiceMatching("AppleSmartBattery") else {
            return BatteryInfo()
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else {
            return BatteryInfo()
        }
        defer { IOObjectRelease(service) }

        var info = BatteryInfo()
        if let cur = ioProperty(service, "CurrentCapacity") as? NSNumber,
           let maxCap = ioProperty(service, "MaxCapacity") as? NSNumber,
           maxCap.doubleValue > 0 {
            info.percent = min(100, max(0, Int((cur.doubleValue / maxCap.doubleValue) * 100.0)))
        }
        if let ext = ioProperty(service, "ExternalConnected") as? NSNumber {
            info.pluggedIn = ext.boolValue
        }
        if let chg = ioProperty(service, "IsCharging") as? NSNumber {
            info.charging = chg.boolValue
        }
        if let ptd = ioProperty(service, "PowerTelemetryData") as? [String: Any],
           let sysLoad = ptd["SystemLoad"] as? NSNumber, sysLoad.doubleValue > 0 {
            info.watts = sysLoad.doubleValue / 1000.0
        } else if let voltage = ioProperty(service, "Voltage") as? NSNumber,
                  let amp = ioProperty(service, "InstantAmperage") as? NSNumber {
            let signedAmp = Double(Int64(bitPattern: amp.uint64Value))
            info.watts = abs(voltage.doubleValue * signedAmp) / 1_000_000.0
        }
        if let tempRaw = ioProperty(service, "Temperature") as? NSNumber {
            let rawVal = tempRaw.doubleValue
            if rawVal > 1000 {
                // Tenths of Kelvin or hundredths of Celsius (AppleSmartBattery reports cK / 100)
                let c = (rawVal / 100.0) - 273.15
                if c > 0 && c < 110 {
                    info.tempC = c
                } else {
                    info.tempC = rawVal / 100.0
                }
            }
        }
        return info
    }

    private func ioProperty(_ service: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    // MARK: - Disk I/O (IOBlockStorageDriver + volume capacity)

    public func sampleDisk() -> DiskSample {
        var totalRead: UInt64 = 0
        var totalWrite: UInt64 = 0

        if let matching = IOServiceMatching("IOBlockStorageDriver") {
            var iterator: io_iterator_t = 0
            if IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS {
                defer { IOObjectRelease(iterator) }
                while case let service = IOIteratorNext(iterator), service != 0 {
                    defer { IOObjectRelease(service) }
                    if let stats = ioProperty(service, "Statistics") as? [String: Any] {
                        if let r = stats["Bytes (Read)"] as? NSNumber {
                            totalRead &+= r.uint64Value
                        }
                        if let w = stats["Bytes (Write)"] as? NSNumber {
                            totalWrite &+= w.uint64Value
                        }
                    }
                }
            }
        }

        let now = ProcessInfo.processInfo.systemUptime
        let (rMBps, wMBps) = lock.withLock { () -> (Double, Double) in
            defer {
                prevDiskReadBytes = totalRead
                prevDiskWriteBytes = totalWrite
                prevDiskTime = now
            }
            guard prevDiskTime > 0, now > prevDiskTime else { return (0, 0) }
            let dt = now - prevDiskTime
            let dr = totalRead >= prevDiskReadBytes ? Double(totalRead - prevDiskReadBytes) : 0
            let dw = totalWrite >= prevDiskWriteBytes ? Double(totalWrite - prevDiskWriteBytes) : 0
            return (dr / dt / 1_048_576.0, dw / dt / 1_048_576.0)
        }

        let rootURL = URL(fileURLWithPath: "/")
        let values = try? rootURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        let freeBytes = UInt64(max(0, values?.volumeAvailableCapacityForImportantUsage ?? 0))
        let totalBytes = UInt64(max(0, values?.volumeTotalCapacity ?? 0))

        return DiskSample(readMBps: rMBps, writeMBps: wMBps, freeBytes: freeBytes, totalBytes: totalBytes)
    }

    // MARK: - Network Throughput (getifaddrs, no VPN double-counting)

    public func sampleNetwork() -> NetworkSample {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else {
            return NetworkSample()
        }
        defer { freeifaddrs(ifaddrPtr) }

        var physIn: UInt64 = 0
        var physOut: UInt64 = 0
        var physName = "en0"
        var maxPhysBytes: UInt64 = 0

        var utunIn: UInt64 = 0
        var utunOut: UInt64 = 0
        var activeVPN: String?
        var maxUtunBytes: UInt64 = 0

        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            guard let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
                  let dataPtr = current.pointee.ifa_data else {
                continue
            }
            let name = String(cString: current.pointee.ifa_name)
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }

            let data = dataPtr.assumingMemoryBound(to: if_data.self).pointee
            let ib = UInt64(data.ifi_ibytes)
            let ob = UInt64(data.ifi_obytes)
            let total = ib &+ ob

            if name.hasPrefix("en") || name.hasPrefix("pdp_ip") || name.hasPrefix("bridge") {
                physIn &+= ib
                physOut &+= ob
                if total > maxPhysBytes {
                    maxPhysBytes = total
                    physName = name
                }
            } else if name.hasPrefix("utun") && total > 0 {
                utunIn &+= ib
                utunOut &+= ob
                if total > maxUtunBytes {
                    maxUtunBytes = total
                    activeVPN = name
                }
            }
        }

        // Sum physical interfaces only to avoid double-counting WireGuard/VPN tunnels on top of en0
        let chosenIn = maxPhysBytes > 0 ? physIn : utunIn
        let chosenOut = maxPhysBytes > 0 ? physOut : utunOut

        let now = ProcessInfo.processInfo.systemUptime
        let (downMbps, upMbps) = lock.withLock { () -> (Double, Double) in
            defer {
                prevNetInBytes = chosenIn
                prevNetOutBytes = chosenOut
                prevNetTime = now
                hasPrevNetSample = true
            }
            guard hasPrevNetSample, now > prevNetTime else { return (0, 0) }
            let dt = now - prevNetTime
            let di = chosenIn >= prevNetInBytes ? Double(chosenIn - prevNetInBytes) : 0
            let doBytes = chosenOut >= prevNetOutBytes ? Double(chosenOut - prevNetOutBytes) : 0
            return ((di * 8.0) / dt / 1_000_000.0, (doBytes * 8.0) / dt / 1_000_000.0)
        }

        return NetworkSample(
            downMbps: min(25_000, max(0, downMbps)),
            upMbps: min(25_000, max(0, upMbps)),
            primaryInterface: physName,
            vpnInterface: activeVPN
        )
    }

    // MARK: - sysctl Helpers

    static func sysctlString(_ name: String) -> String? {
        var size: Int = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let bytes = buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func sysctlUInt64(_ name: String) -> UInt64? {
        var val: UInt64 = 0
        var size = MemoryLayout<UInt64>.stride
        guard sysctlbyname(name, &val, &size, nil, 0) == 0 else { return nil }
        return val
    }

    static func sysctlInt32(_ name: String) -> Int32? {
        var val: Int32 = 0
        var size = MemoryLayout<Int32>.stride
        guard sysctlbyname(name, &val, &size, nil, 0) == 0 else { return nil }
        return val
    }
}
