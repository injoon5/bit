import Foundation

/// How long bit's Korean check takes per run (M3-1: it must never touch
/// typing latency). Read by the benchmarks.
@_spi(Checks) public final class KoreanCheckStats {
    public static let shared = KoreanCheckStats()
    public private(set) var runs = 0
    public private(set) var lines = 0
    public private(set) var totalMs: Double = 0
    public private(set) var maxMs: Double = 0

    func record(ms: Double, lines n: Int) {
        runs += 1
        lines += n
        totalMs += ms
        maxMs = max(maxMs, ms)
    }

    public var summary: [String: Double] {
        ["runs": Double(runs), "lines": Double(lines), "totalMs": (totalMs * 1000).rounded() / 1000,
         "maxMs": (maxMs * 1000).rounded() / 1000, "perLineMs": lines > 0 ? (totalMs / Double(lines) * 1000).rounded() / 1000 : 0]
    }
}
