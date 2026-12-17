import Foundation

/// Parses tab-separated output of `wg show <utun> dump`.
public enum WireGuardDumpParser {
    /// Parses `wg show <utun> dump` output and optionally computes transfer rates relative to `previous`.
    ///
    /// Format documented by `wg(8)`:
    /// - Line 0 (interface): `private-key\tpublic-key\tlisten-port\tfwmark`
    /// - Line 1..N (peers):  `public-key\tpreshared-key\tendpoint\tallowed-ips\tlatest-handshake\ttransfer-rx\ttransfer-tx\tpersistent-keepalive`
    public static func parse(
        dumpOutput: String,
        utunInterface: String,
        previous: TunnelTelemetry? = nil,
        now: Date = Date()
    ) -> TunnelTelemetry? {
        let lines = dumpOutput
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }

        guard !lines.isEmpty else { return nil }

        let ifaceCols = lines[0].split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard ifaceCols.count >= 4 else { return nil }

        let ifacePubKey = ifaceCols[1] == "(none)" ? nil : ifaceCols[1]

        var totalRX: UInt64 = 0
        var totalTX: UInt64 = 0
        var latestHandshake: Date?
        var endpoint: String?

        for line in lines.dropFirst() {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard cols.count >= 8 else { continue }

            let peerEndpoint = cols[2]
            if endpoint == nil && peerEndpoint != "(none)" && !peerEndpoint.isEmpty {
                endpoint = peerEndpoint
            }

            if let handshakeEpoch = UInt64(cols[4]), handshakeEpoch > 0 {
                let date = Date(timeIntervalSince1970: TimeInterval(handshakeEpoch))
                if let existing = latestHandshake {
                    if date > existing { latestHandshake = date }
                } else {
                    latestHandshake = date
                }
            }

            if let rx = UInt64(cols[5]) {
                totalRX &+= rx
            }
            if let tx = UInt64(cols[6]) {
                totalTX &+= tx
            }
        }

        var rxRate: Double = 0
        var txRate: Double = 0
        if let prev = previous, prev.hasDetailedStats, prev.utunInterface == utunInterface {
            let dt = now.timeIntervalSince(prev.sampledAt)
            if dt > 0.05 {
                if totalRX >= prev.rxBytes {
                    rxRate = Double(totalRX - prev.rxBytes) / dt
                }
                if totalTX >= prev.txBytes {
                    txRate = Double(totalTX - prev.txBytes) / dt
                }
            }
        }

        return TunnelTelemetry(
            utunInterface: utunInterface,
            interfacePublicKey: ifacePubKey,
            endpoint: endpoint,
            latestHandshake: latestHandshake,
            rxBytes: totalRX,
            txBytes: totalTX,
            rxBytesPerSecond: rxRate,
            txBytesPerSecond: txRate,
            hasDetailedStats: true,
            sampledAt: now
        )
    }
}
