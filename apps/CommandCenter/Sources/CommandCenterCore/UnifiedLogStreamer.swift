import Foundation

public enum LogStreamParser {
    /// Parses a single NDJSON line from `/usr/bin/log stream --style ndjson` or `log show --style ndjson`.
    public static func parseNDJSONLine(_ line: String, id: UInt64) -> LogEntry? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        // Ignore non-event headers/banners
        if let eventType = obj["eventType"] as? String, eventType != "logEvent" && eventType != "traceEvent" {
            return nil
        }

        let rawType = (obj["messageType"] as? String ?? "Default").lowercased()
        let level: LogLevel
        switch rawType {
        case "fault": level = .fault
        case "error": level = .error
        case "info": level = .info
        case "debug": level = .debug
        default: level = .default
        }

        let rawTimestamp = obj["timestamp"] as? String ?? ""
        let shortTime = formatShortTimestamp(rawTimestamp)

        let imagePath = obj["processImagePath"] as? String ?? ""
        let processName = imagePath.isEmpty ? "kernel" : URL(fileURLWithPath: imagePath).lastPathComponent
        let pid = (obj["processID"] as? NSNumber)?.int32Value ?? 0
        let subsystem = obj["subsystem"] as? String ?? "system"
        let category = obj["category"] as? String ?? "default"
        let tidNum = (obj["threadID"] as? NSNumber)?.uint64Value ?? 0
        let aidNum = (obj["activityIdentifier"] as? NSNumber)?.uint64Value ?? 0
        let message = obj["eventMessage"] as? String ?? ""

        let prettyJSON: String
        if let prettyData = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
           let str = String(data: prettyData, encoding: .utf8) {
            prettyJSON = str
        } else {
            prettyJSON = trimmed
        }

        return LogEntry(
            id: id,
            timestamp: shortTime,
            level: level,
            processName: processName,
            pid: pid,
            subsystem: subsystem,
            category: category,
            threadID: String(format: "0x%llx", tidNum),
            activityID: String(format: "0x%llx", aidNum),
            message: message,
            rawJSON: prettyJSON
        )
    }

    private static func formatShortTimestamp(_ raw: String) -> String {
        // Sample: "2026-12-19 12:27:58.687642+0000" -> "12:27:58.687"
        if let spaceIdx = raw.firstIndex(of: " ") {
            let afterSpace = raw[raw.index(after: spaceIdx)...]
            if afterSpace.count >= 12 {
                return String(afterSpace.prefix(12))
            }
            return String(afterSpace.prefix(8))
        }
        return raw
    }
}

public final class UnifiedLogStreamer: @unchecked Sendable {
    private let lock = NSLock()
    private var streamProcess: Process?
    private var batchTimer: DispatchSourceTimer?
    private var pendingEntries: [LogEntry] = []
    private var streamLeftover = Data()
    private var nextID: UInt64 = 1
    private var isStopped = false
    private var isPaused = false
    private var lastOnBatch: (@Sendable ([LogEntry]) -> Void)?
    private let queue = DispatchQueue(label: "com.dotfiles.command-center.logs", qos: .utility)

    public init() {}

    public func start(
        includeDebug: Bool,
        seedRecent: Bool = true,
        onBatch: @escaping @Sendable ([LogEntry]) -> Void
    ) {
        stop()

        lock.withLock {
            isStopped = false
            isPaused = false
            lastOnBatch = onBatch
            pendingEntries.removeAll()
            streamLeftover.removeAll()
        }

        // Seed recent faults & errors immediately for Overview & Console
        queue.async { [weak self] in
            guard let self else { return }
            if seedRecent {
                self.seedRecentFaults(onBatch: onBatch)
            }
            self.launchStreamProcess(includeDebug: includeDebug, onBatch: onBatch)
        }

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(250), repeating: .milliseconds(250))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let (paused, batch) = self.lock.withLock { () -> (Bool, [LogEntry]) in
                if self.isPaused || self.isStopped {
                    self.pendingEntries.removeAll(keepingCapacity: true)
                    return (true, [])
                }
                guard !self.pendingEntries.isEmpty else { return (false, []) }
                let copy = self.pendingEntries
                self.pendingEntries.removeAll(keepingCapacity: true)
                return (false, copy)
            }
            if !paused && !batch.isEmpty {
                onBatch(batch)
            }
        }
        lock.withLock {
            batchTimer = timer
        }
        timer.resume()
    }

    public func pause() {
        let (proc, timer) = lock.withLock { () -> (Process?, DispatchSourceTimer?) in
            isPaused = true
            isStopped = true
            let p = streamProcess
            streamProcess = nil
            let t = batchTimer
            batchTimer = nil
            pendingEntries.removeAll()
            return (p, t)
        }
        timer?.cancel()
        if let proc, proc.isRunning {
            proc.terminate()
        }
    }

    public func resume(includeDebug: Bool) {
        guard let handler = lock.withLock({ lastOnBatch }) else { return }
        start(includeDebug: includeDebug, seedRecent: false, onBatch: handler)
    }

    public func stop() {
        let (proc, timer) = lock.withLock { () -> (Process?, DispatchSourceTimer?) in
            isStopped = true
            isPaused = false
            let p = streamProcess
            streamProcess = nil
            let t = batchTimer
            batchTimer = nil
            pendingEntries.removeAll()
            return (p, t)
        }
        timer?.cancel()
        if let proc, proc.isRunning {
            proc.terminate()
        }
    }

    private func seedRecentFaults(onBatch: @escaping @Sendable ([LogEntry]) -> Void) {
        guard !lock.withLock({ isStopped }) else { return }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        proc.arguments = ["show", "--last", "30s", "--predicate", "messageType >= 16", "--style", "ndjson"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard let text = String(data: data, encoding: .utf8) else { return }
            var entries: [LogEntry] = []
            for rawLine in text.split(whereSeparator: \.isNewline).suffix(80) {
                let id = allocateID()
                if let entry = LogStreamParser.parseNDJSONLine(String(rawLine), id: id) {
                    entries.append(entry)
                }
            }
            if !entries.isEmpty && !lock.withLock({ isStopped }) {
                onBatch(entries)
            }
        } catch {
            // Non-fatal
        }
    }

    private func launchStreamProcess(
        includeDebug: Bool,
        onBatch: @escaping @Sendable ([LogEntry]) -> Void
    ) {
        guard !lock.withLock({ isStopped }) else { return }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        proc.arguments = ["stream", "--style", "ndjson", "--level", includeDebug ? "debug" : "info"]

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            guard let self else { return }
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            self.queue.async {
                guard !self.lock.withLock({ self.isStopped }) else { return }
                let completeLines = self.lock.withLock { () -> [String] in
                    self.streamLeftover.append(chunk)
                    var lines: [String] = []
                    while let nlRange = self.streamLeftover.firstIndex(of: 0x0A) {
                        let lineData = self.streamLeftover[self.streamLeftover.startIndex..<nlRange]
                        self.streamLeftover.removeSubrange(self.streamLeftover.startIndex...nlRange)
                        if let line = String(data: lineData, encoding: .utf8) {
                            lines.append(line)
                        }
                    }
                    return lines
                }
                for line in completeLines {
                    let id = self.allocateID()
                    if let entry = LogStreamParser.parseNDJSONLine(line, id: id) {
                        self.lock.withLock {
                            self.pendingEntries.append(entry)
                            if self.pendingEntries.count > 400 {
                                self.pendingEntries.removeFirst(self.pendingEntries.count - 400)
                            }
                        }
                    }
                }
            }
        }

        lock.withLock {
            streamProcess = proc
        }
        try? proc.run()
    }

    private func allocateID() -> UInt64 {
        lock.withLock {
            defer { nextID &+= 1 }
            return nextID
        }
    }
}
