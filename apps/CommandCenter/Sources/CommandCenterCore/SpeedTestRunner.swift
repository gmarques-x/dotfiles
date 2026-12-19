import Foundation

public struct NetworkQualityResult: Equatable, Sendable {
    public let downloadMbps: Double
    public let uploadMbps: Double
    public let baseRTTMs: Double?
    public let responsivenessRPM: Int?
    public let downloadRPM: Int?
    public let uploadRPM: Int?
    public let interfaceName: String?
    public let endpointName: String?

    public init(
        downloadMbps: Double,
        uploadMbps: Double,
        baseRTTMs: Double? = nil,
        responsivenessRPM: Int? = nil,
        downloadRPM: Int? = nil,
        uploadRPM: Int? = nil,
        interfaceName: String? = nil,
        endpointName: String? = nil
    ) {
        self.downloadMbps = downloadMbps
        self.uploadMbps = uploadMbps
        self.baseRTTMs = baseRTTMs
        self.responsivenessRPM = responsivenessRPM
        self.downloadRPM = downloadRPM
        self.uploadRPM = uploadRPM
        self.interfaceName = interfaceName
        self.endpointName = endpointName
    }
}

public enum NetworkQualityParser {
    /// Parses JSON output from `/usr/bin/networkQuality -s -c`.
    /// Note: Apple reports throughput in bits per second (`dl_throughput` / `ul_throughput`).
    public static func parse(jsonData: Data) -> NetworkQualityResult? {
        guard let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            return nil
        }
        let dlBps = (obj["dl_throughput"] as? NSNumber)?.doubleValue ?? 0
        let ulBps = (obj["ul_throughput"] as? NSNumber)?.doubleValue ?? 0
        let baseRTT = (obj["base_rtt"] as? NSNumber)?.doubleValue
        let resp = (obj["responsiveness"] as? NSNumber).map { Int($0.doubleValue.rounded()) }
        let dlResp = (obj["dl_responsiveness"] as? NSNumber).map { Int($0.doubleValue.rounded()) }
        let ulResp = (obj["ul_responsiveness"] as? NSNumber).map { Int($0.doubleValue.rounded()) }
        let iface = obj["interface_name"] as? String
        let endpoint = obj["test_endpoint"] as? String

        return NetworkQualityResult(
            downloadMbps: dlBps / 1_000_000.0,
            uploadMbps: ulBps / 1_000_000.0,
            baseRTTMs: baseRTT,
            responsivenessRPM: resp ?? dlResp ?? ulResp,
            downloadRPM: dlResp,
            uploadRPM: ulResp,
            interfaceName: iface,
            endpointName: endpoint
        )
    }
}

public final class SpeedTestRunner: @unchecked Sendable {
    private let lock = NSLock()
    private var activeProcess: Process?
    private var cancelled = false

    public init() {}

    public func run(onComplete: @escaping @Sendable (Result<NetworkQualityResult, Error>) -> Void) {
        stop()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/networkQuality")
        process.arguments = ["-s", "-c"]

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        lock.withLock {
            activeProcess = process
            cancelled = false
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try process.run()
                let data = outPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()

                guard let self else { return }
                let wasCancelled = self.lock.withLock { () -> Bool in
                    let c = self.cancelled
                    if self.activeProcess === process {
                        self.activeProcess = nil
                    }
                    return c
                }
                if wasCancelled {
                    return
                }

                guard process.terminationStatus == 0 else {
                    let msg = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let error = NSError(
                        domain: "CommandCenter.SpeedTest",
                        code: Int(process.terminationStatus),
                        userInfo: [NSLocalizedDescriptionKey: (msg?.isEmpty == false ? msg! : "networkQuality exited with code \(process.terminationStatus)")]
                    )
                    onComplete(.failure(error))
                    return
                }

                if let parsed = NetworkQualityParser.parse(jsonData: data) {
                    onComplete(.success(parsed))
                } else {
                    let error = NSError(
                        domain: "CommandCenter.SpeedTest",
                        code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "Could not parse networkQuality output."]
                    )
                    onComplete(.failure(error))
                }
            } catch {
                self?.lock.withLock {
                    if self?.activeProcess === process {
                        self?.activeProcess = nil
                    }
                }
                onComplete(.failure(error))
            }
        }
    }

    public func stop() {
        let proc = lock.withLock { () -> Process? in
            cancelled = true
            let p = activeProcess
            activeProcess = nil
            return p
        }
        if let proc, proc.isRunning {
            proc.terminate()
        }
    }
}
