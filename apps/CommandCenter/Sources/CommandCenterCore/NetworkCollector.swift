import Foundation

public struct NettopRow: Equatable, Sendable {
    public let pid: Int32
    public let processName: String
    public let bytesIn: UInt64
    public let bytesOut: UInt64

    public init(pid: Int32, processName: String, bytesIn: UInt64, bytesOut: UInt64) {
        self.pid = pid
        self.processName = processName
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
    }
}

public enum NettopParser {
    /// Parses CSV output of `/usr/bin/nettop -P -L 1 -J bytes_in,bytes_out -x`.
    /// Sample line: `mDNSResponder.485,20978740,5723856,`
    public static func parse(csvOutput: String) -> [NettopRow] {
        var rows: [NettopRow] = []
        for rawLine in csvOutput.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix(",") { continue }
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count >= 3 else { continue }
            let procField = String(fields[0])
            guard let dotIdx = procField.lastIndex(of: ".") else { continue }
            let pidStr = String(procField[procField.index(after: dotIdx)...])
            guard let pid = Int32(pidStr), pid >= 0 else { continue }
            let name = String(procField[..<dotIdx])
            let bytesIn = UInt64(fields[1].trimmingCharacters(in: .whitespaces)) ?? 0
            let bytesOut = UInt64(fields[2].trimmingCharacters(in: .whitespaces)) ?? 0
            rows.append(NettopRow(pid: pid, processName: name, bytesIn: bytesIn, bytesOut: bytesOut))
        }
        return rows
    }
}

public enum LsofParser {
    /// Parses output of `/usr/sbin/lsof -nP -iTCP -iUDP` into deduplicated sockets sorted LISTEN -> ESTABLISHED -> UDP.
    public static func parse(output: String) -> [SocketEntry] {
        var entries: [SocketEntry] = []
        var seen: Set<String> = []

        for rawLine in output.split(whereSeparator: \.isNewline).dropFirst() {
            let line = String(rawLine)
            let cols = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard cols.count >= 9 else { continue }

            let procName = cols[0]
            guard let pid = Int32(cols[1]) else { continue }
            let proto = cols[7].uppercased()
            guard proto == "TCP" || proto == "UDP" else { continue }

            var endpoint = cols[8]
            var state = proto == "UDP" ? "ACTIVE" : "OPEN"
            if cols.count >= 10 {
                let last = cols[cols.count - 1]
                if last.hasPrefix("(") && last.hasSuffix(")") {
                    state = String(last.dropFirst().dropLast())
                } else {
                    endpoint = cols[cols.count - 1]
                }
            }

            let key = "\(pid)|\(proto)|\(endpoint)|\(state)"
            guard !seen.contains(key) else { continue }
            seen.insert(key)

            entries.append(SocketEntry(
                id: key,
                endpoint: endpoint,
                proto: proto,
                state: state,
                processName: procName,
                pid: pid
            ))
        }

        return entries.sorted { a, b in
            let rankA = socketRank(a)
            let rankB = socketRank(b)
            if rankA != rankB { return rankA < rankB }
            return a.endpoint < b.endpoint
        }
    }

    private static func socketRank(_ entry: SocketEntry) -> Int {
        if entry.state == "LISTEN" { return 0 }
        if entry.state == "ESTABLISHED" { return 1 }
        if entry.proto == "UDP" { return 2 }
        return 3
    }
}

public final class NetworkCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var prevRows: [Int32: (bytesIn: UInt64, bytesOut: UInt64)] = [:]
    private var prevTime: TimeInterval = 0

    public init() {}

    public func sampleBandwidthDeltas(defaultInterface: String) -> [Int32: (downMbps: Double, upMbps: Double, iface: String)] {
        let output = runCommand("/usr/bin/nettop", args: ["-P", "-L", "1", "-J", "bytes_in,bytes_out", "-x"])
        let rows = NettopParser.parse(csvOutput: output)
        let now = ProcessInfo.processInfo.systemUptime

        return lock.withLock {
            var currentMap: [Int32: (bytesIn: UInt64, bytesOut: UInt64)] = [:]
            currentMap.reserveCapacity(rows.count)
            for row in rows {
                currentMap[row.pid] = (row.bytesIn, row.bytesOut)
            }

            defer {
                prevRows = currentMap
                prevTime = now
            }

            guard prevTime > 0, now > prevTime else {
                return [:]
            }
            let dt = now - prevTime
            var deltas: [Int32: (downMbps: Double, upMbps: Double, iface: String)] = [:]
            for row in rows {
                guard let prev = prevRows[row.pid] else { continue }
                let di = row.bytesIn >= prev.bytesIn ? Double(row.bytesIn - prev.bytesIn) : 0
                let doBytes = row.bytesOut >= prev.bytesOut ? Double(row.bytesOut - prev.bytesOut) : 0
                let down = (di * 8.0) / dt / 1_000_000.0
                let up = (doBytes * 8.0) / dt / 1_000_000.0
                if down > 0.001 || up > 0.001 {
                    deltas[row.pid] = (downMbps: down, upMbps: up, iface: defaultInterface)
                }
            }
            return deltas
        }
    }

    public func sampleSockets() -> [SocketEntry] {
        let output = runCommand("/usr/sbin/lsof", args: ["-nP", "-iTCP", "-iUDP"])
        return LsofParser.parse(output: output)
    }

    private func runCommand(_ path: String, args: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }
}
