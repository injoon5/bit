import Foundation
import QuartzCore
import BitKit
import BitTextKit
import TypstKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Scaffolding both apps' benchmarks share (`MacBench`, `IOSBench`, `JournalBench`).

/// Progress line on stderr (unbuffered), so a hung benchmark shows where it stopped.
func benchLog(_ message: String) {
    FileHandle.standardError.write(Data("bench: \(message)\n".utf8))
}

/// Collects benchmark results and prints them as a pretty JSON block between
/// `BITBENCH-BEGIN` and `BITBENCH-END` on stderr, and writes it to
/// `tmp/bit-bench.json` (printed as `BITBENCH-FILE <path>`), so a script can grep it.
final class BenchReport {
    private(set) var values: [String: Any] = [:]

    init() {
        #if os(macOS)
        set("platform", "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        #else
        set("platform", "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion) \(UIDevice.current.model)")
        #endif
    }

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

func oneDecimal(_ v: Double) -> Double { (v * 10).rounded() / 10 }
func oneDecimal(_ v: CGFloat) -> Double { (Double(v) * 10).rounded() / 10 }

/// The 20k-word benchmark document, built once.
enum LongText {
    static let value = Fixture.Documents.longDocument()
}

/// What a scroll sweep watches besides time: the content height before each
/// step (estimates settling as text lays out) and the scroll knob moving
/// backward while scrolling down.
struct SweepTrack {
    private(set) var heights: [CGFloat] = []
    private(set) var knobBackwards = 0
    private var lastKnob: CGFloat = 0

    mutating func record(height: CGFloat, y: CGFloat, maxY: CGFloat) {
        heights.append(height)
        let knob = maxY > 0 ? y / maxY : 0
        if knob + 0.0005 < lastKnob { knobBackwards += 1 }
        lastKnob = knob
    }

    var summary: [String: Any] {
        var changes = 0
        var maxJump: CGFloat = 0
        for i in 1..<max(1, heights.count) where heights[i] != heights[i - 1] {
            changes += 1
            maxJump = max(maxJump, abs(heights[i] - heights[i - 1]))
        }
        return ["heightChanges": changes, "maxHeightJumpPt": oneDecimal(maxJump),
                "heightMin": oneDecimal(heights.min() ?? 0), "heightMax": oneDecimal(heights.max() ?? 0),
                "knobMovedBackwardFrames": knobBackwards]
    }
}

/// True when every character between `a` and `b` is a collapsed (zero-width)
/// marker: a caret or tap that lands there is visually right.
func onlyHiddenMarkers(between a: Int, _ b: Int, in storage: NSAttributedString) -> Bool {
    let lo = min(a, b), hi = max(a, b)
    guard hi <= storage.length else { return false }
    for i in lo..<hi {
        let f = storage.attribute(.font, at: i, effectiveRange: nil) as? PlatformFont
        if (f?.pointSize ?? 10) >= 1 { return false }
    }
    return true
}

/// Where both IME benchmarks compose 한글 in the editor sample: next to hidden markers.
func imeSpots(in sample: String) -> [(name: String, location: Int)] {
    let s = sample as NSString
    return [
        ("after closing ** (bold)", NSMaxRange(s.range(of: "**quiet**"))),
        ("before [[ link", s.range(of: "[[Craft").location),
        ("after @date", NSMaxRange(s.range(of: "@2026-11-29"))),
        ("task start", NSMaxRange(s.range(of: "- [ ] "))),
    ]
}

/// Scrolls in fixed steps from `start` toward `end()` (read again before every
/// step: the content can grow while it lays out), timing each step's
/// main-thread work. `scroll(y)` scrolls there and forces layout and drawing.
/// Returns the step times in seconds.
func sweepSteps(from start: CGFloat, to end: () -> CGFloat, by delta: CGFloat, yieldEvery: Int = 1,
                _ scroll: (CGFloat) -> Void) async -> [Double] {
    var y = start
    var intervals: [Double] = []
    while true {
        let limit = end()
        guard delta > 0 ? y < limit : y > limit else { break }
        y = delta > 0 ? min(limit, y + delta) : max(limit, y + delta)
        let t0 = CACurrentMediaTime()
        scroll(y)
        intervals.append(CACurrentMediaTime() - t0)
        if intervals.count % yieldEvery == 0 { await Task.yield() }
    }
    return intervals
}

/// Calls a closure on every display refresh until it returns false.
final class FrameDriver: NSObject {
    private var link: CADisplayLink?
    private var body: ((CFTimeInterval) -> Bool)?
    private var done: CheckedContinuation<Void, Never>?

    #if os(macOS)
    private weak var view: NSView?
    /// The link follows the display `view` is on.
    init(view: NSView) { self.view = view }
    #endif

    func run(_ body: @escaping (CFTimeInterval) -> Bool) async {
        #if os(macOS)
        guard let view else { return }
        #endif
        self.body = body
        await withCheckedContinuation { c in
            done = c
            #if os(macOS)
            let link = view.displayLink(target: self, selector: #selector(tick(_:)))
            #else
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            #endif
            link.add(to: .main, forMode: .common)
            self.link = link
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        if body?(link.timestamp) != true {
            link.invalidate()
            self.link = nil
            body = nil
            done?.resume()
            done = nil
        }
    }
}

/// `-BitExportPDF <path> [-BitTemplate simple|…|all]`: renders the sample
/// pages, writes PDFs and the generated .typ next to them, prints timing.
enum SamplePDFs {
    static func export(to path: String, template which: String, font: PageFont) async {
        let templates = which == "all" ? PrintTemplate.allCases : [PrintTemplate(rawValue: which) ?? .simple]
        let pages: [(String, String)] = which == "all"
            ? [("en", Fixture.Documents.printEnglish), ("ko", Fixture.Documents.printKorean), ("speech", Fixture.Documents.printSpeech)]
            : [("", Fixture.Documents.editorSample)]
        // A relative path goes to the temporary folder (an iOS app can't write elsewhere).
        let base = path.hasPrefix("/") ? URL(fileURLWithPath: path) : FileManager.default.temporaryDirectory.appendingPathComponent(path)
        var timings: [String: Double] = [:]
        for t in templates {
            for (name, md) in pages where name != "speech" || t == .speech {
              for face in (t.hasFontChoice ? [PrintFont.sans, .serif] : [.serif]) where which == "all" || face == PDFRendering.font(PrintChoice(template: t), pageFont: font) {
                do {
                    let o = TypstRenderer.Options(template: t, bodyFont: face, date: "2026-11-29")
                    let r = try await PDFRendering.render(markdown: md, options: o)
                    let suffix = t.hasFontChoice ? (face == .sans ? "-sans" : "-serif") : ""
                    let url = which == "all"
                        ? base.deletingLastPathComponent().appendingPathComponent("\(t.rawValue)\(suffix)-\(name).pdf") : base
                    try r.pdf.write(to: url)
                    try r.typstSource.write(to: url.deletingPathExtension().appendingPathExtension("typ"), atomically: true, encoding: .utf8)
                    timings["\(t.rawValue)-\(name)"] = (r.compileMs * 10).rounded() / 10
                    benchLog("PDF \(url.lastPathComponent) \(r.pdf.count) bytes, compile \(Int(r.compileMs)) ms")
                } catch {
                    benchLog("PDF export failed (\(t.rawValue) \(name)): \(error)")
                }
              }
            }
        }
        let info: [String: Any] = ["compileMs": timings, "typst": Typst.version, "fonts": PDFRendering.fontURLs.map(\.lastPathComponent)]
        try? JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys])
            .write(to: base.deletingPathExtension().appendingPathExtension("json"))
    }
}

/// `-BitSharePage "<title>[:snapshot|live|off]"` (both apps' launch hooks, once
/// sync has started): shares a page on a scratch vault without clicks and
/// prints `BITSHARE <title> <link|off>`.
enum LaunchShare {
    static func run(_ arg: String) {
        let parts = arg.split(separator: ":").map(String.init)
        guard let title = parts.first, let page = App.page(matching: title) else { return }
        let mode = parts.count > 1 ? (parts[1] == "off" ? nil : ShareSetting.Mode(rawValue: parts[1])) : .live
        Task { @MainActor in
            let s = try? await ShareService.shared.setMode(mode, for: page.id)
            print("BITSHARE \(page.title) \(s.flatMap { ShareService.url($0.slug)?.absoluteString } ?? "off")")
        }
    }
}
