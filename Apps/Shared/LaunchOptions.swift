import Foundation
import BitTextKit

/// Launch arguments for benchmarks, screenshots and tests
/// (`-BitPage "On writing" -BitFont ny -BitAppearance dark -BitBench scroll,caret,ime`).
/// `-BitDatabase /tmp/x.sqlite -BitSeed YES` runs on a separate, seeded store,
/// so none of this touches your real notes.
struct LaunchOptions {
    /// A page title (prefix) to open at launch; `today` opens today's note.
    var page: String?
    var database: String?
    var seed: Bool
    var font: PageFont?
    var appearance: String?
    var bench: Set<String>
    var quitAfterBench: Bool
    var exportPDF: String?

    static let current: LaunchOptions = {
        let d = UserDefaults.standard
        return LaunchOptions(
            page: d.string(forKey: "BitPage"),
            database: d.string(forKey: "BitDatabase"),
            seed: d.bool(forKey: "BitSeed"),
            font: d.string(forKey: "BitFont").map { $0 == "ny" ? .newYork : .sfPro },
            appearance: d.string(forKey: "BitAppearance"),
            bench: Set((d.string(forKey: "BitBench") ?? "").split(separator: ",").map(String.init)),
            quitAfterBench: d.bool(forKey: "BitQuitAfterBench"),
            exportPDF: d.string(forKey: "BitExportPDF")
        )
    }()
}

/// Progress line on stderr (unbuffered), so a hung benchmark shows where it stopped.
func benchLog(_ message: String) {
    FileHandle.standardError.write(Data("bench: \(message)\n".utf8))
}

/// Collects benchmark results and prints them as one JSON line (`BITBENCH {...}`),
/// so a script can grep it out of the console.
final class BenchReport {
    private(set) var values: [String: Any] = [:]

    func set(_ key: String, _ value: Any) { values[key] = value }

    func emit() {
        let data = (try? JSONSerialization.data(withJSONObject: values, options: [.sortedKeys, .prettyPrinted])) ?? Data()
        let json = String(decoding: data, as: UTF8.self)
        FileHandle.standardError.write(Data("BITBENCH-BEGIN\n\(json)\nBITBENCH-END\n".utf8))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bit-bench.json")
        try? data.write(to: url)
        print("BITBENCH-FILE \(url.path)")
    }
}

/// Frame-time statistics from display-link timestamps.
struct FrameStats {
    var intervals: [Double] = []   // seconds
    var expected: Double = 1.0 / 120

    var summary: [String: Any] {
        guard !intervals.isEmpty else { return [:] }
        let sorted = intervals.sorted()
        let p = { (q: Double) in sorted[min(sorted.count - 1, Int(Double(sorted.count) * q))] * 1000 }
        let dropped = intervals.reduce(0) { $0 + max(0, Int(($1 / expected).rounded()) - 1) }
        return [
            "frames": intervals.count,
            "expectedMs": (expected * 1000 * 100).rounded() / 100,
            "p50Ms": (p(0.5) * 100).rounded() / 100,
            "p95Ms": (p(0.95) * 100).rounded() / 100,
            "p99Ms": (p(0.99) * 100).rounded() / 100,
            "maxMs": ((sorted.last ?? 0) * 1000 * 100).rounded() / 100,
            "droppedFrames": dropped,
            "droppedPct": (Double(dropped) / Double(intervals.count + dropped) * 1000).rounded() / 10,
        ]
    }
}
