import Foundation
import QuartzCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Lays out the whole document after open, in idle chunks (M0-4).
///
/// TextKit 2 estimates the height of everything outside the viewport, so the
/// scroller jumps and runs backwards on long notes (M0: 586 height changes on
/// 20k words). Laying out the whole document makes the height exact. One
/// `ensureLayout(documentRange)` costs ~120 ms on 20k words, which would
/// block the first frames; here it runs in ~6 ms slices on the main run loop
/// in the default mode, so typing, scrolling and IME events go first.
public final class FullLayoutScheduler {

    @_spi(Checks) public struct Report: Sendable {
        public var totalMs: Double
        public var chunks: Int
        public var wallMs: Double
    }

    private weak var layoutManager: NSTextLayoutManager?
    private var generation = 0
    private var laidOut = 0           // UTF-16 offset laid out so far
    /// Everything before this UTF-16 offset has exact layout.
    public var laidOutOffset: Int { isComplete ? .max : laidOut }
    private var started: CFTimeInterval = 0
    private var workMs: Double = 0
    private var chunks = 0
    public private(set) var isComplete = true
    private let budgetMs: Double = 6
    /// Called once the whole document is laid out (the height is now exact).
    @_spi(Checks) public var onComplete: ((Report) -> Void)?
    /// The owning view's own hook (refreshes its size); observers can't replace it.
    var viewDidComplete: (() -> Void)?

    public init() {}

    // MARK: - Keeping it exact

    /// Off for a check's baseline run (`-BitShow layoutrepair:off`).
    @_spi(Checks) public static var repairs = true
    /// How many repairs have finished (checks).
    @_spi(Checks) public private(set) var repairsDone = 0
    private var repairRange: Range<Int>?
    private var repairTimer: Timer?

    /// The layout of these UTF-16 offsets was thrown away after the whole document had been
    /// laid out: a restyle or an edit that reached outside the viewport (a remote change
    /// merged in, a long paste, every embed restyled when one measured itself). TextKit lays
    /// out only what is on screen, so those paragraphs are estimates again, and the height,
    /// the scroller and jumps with them. This lays them out again, in idle slices like the
    /// first pass, once typing and scrolling have been quiet for a moment.
    public func repair(_ range: Range<Int>, _ layoutManager: NSTextLayoutManager?) {
        guard Self.repairs, let layoutManager, !range.isEmpty else { return }
        // The first pass is still running: it gets there (again, if it had passed it).
        guard isComplete else { laidOut = min(laidOut, range.lowerBound); return }
        self.layoutManager = layoutManager
        repairRange = repairRange.map { min($0.lowerBound, range.lowerBound)..<max($0.upperBound, range.upperBound) } ?? range
        repairTimer?.invalidate()
        repairTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleRepair() }
        }
    }

    private func scheduleRepair() {
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated { self?.repairStep() }
        }
    }

    private func repairStep() {
        guard isComplete, let range = repairRange, let tlm = layoutManager, let cm = tlm.textContentManager else { repairRange = nil; return }
        let total = cm.offset(from: cm.documentRange.location, to: cm.documentRange.endLocation)
        let upper = min(range.upperBound, total)
        var at = min(range.lowerBound, upper)
        let t0 = CACurrentMediaTime()
        while at < upper {
            let end = min(upper, at + stride)
            guard let endLocation = cm.location(cm.documentRange.location, offsetBy: end),
                  let r = NSTextRange(location: cm.documentRange.location, end: endLocation) else { at = upper; break }
            // From the start, as in the first pass: what is laid out is a no-op, and positions need what is above them.
            tlm.ensureLayout(for: r)
            at = end
            if (CACurrentMediaTime() - t0) * 1000 > budgetMs { break }
        }
        if at >= upper {
            repairRange = nil
            repairsDone += 1
            viewDidComplete?()
        } else {
            repairRange = at..<upper
            scheduleRepair()
        }
    }

    /// Starts over for `layoutManager` (call after loading a page or a full restyle).
    public func start(_ layoutManager: NSTextLayoutManager?) {
        self.layoutManager = layoutManager
        generation += 1
        laidOut = 0
        workMs = 0
        chunks = 0
        started = CACurrentMediaTime()
        isComplete = false
        stride = 2_000
        repairRange = nil
        repairTimer?.invalidate()
        // Let the first frame go out before any background layout runs.
        let gen = generation
        Timer.scheduledTimer(withTimeInterval: 0.05, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.schedule(gen) }
        }
    }

    /// UTF-16 units per `ensureLayout` call; grows gently while calls stay cheap.
    private var stride = 2_000

    /// Finishes the remaining layout right now (a jump to a place that isn't
    /// laid out yet, e.g. ⌘↓ right after opening). Costs what is left, once.
    public func finishNow() {
        guard !isComplete, let tlm = layoutManager else { return }
        let t0 = CACurrentMediaTime()
        tlm.ensureLayout(for: tlm.documentRange)
        workMs += (CACurrentMediaTime() - t0) * 1000
        chunks += 1
        generation += 1
        isComplete = true
        viewDidComplete?()
        onComplete?(Report(totalMs: workMs, chunks: chunks, wallMs: (CACurrentMediaTime() - started) * 1000))
    }

    public func cancel() {
        generation += 1
        isComplete = true
        repairRange = nil
        repairTimer?.invalidate()
    }

    private func schedule(_ gen: Int) {
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated { self?.step(gen) }
        }
    }

    private func step(_ gen: Int) {
        guard gen == generation, let tlm = layoutManager, let cm = tlm.textContentManager else { return }
        let total = cm.offset(from: cm.documentRange.location, to: cm.documentRange.endLocation)
        let t0 = CACurrentMediaTime()
        while laidOut < total {
            let end = min(total, laidOut + stride)
            guard let endLocation = cm.location(cm.documentRange.location, offsetBy: end),
                  let range = NSTextRange(location: cm.documentRange.location, end: endLocation) else { break }
            // From the start each time: the already laid-out part is a no-op,
            // and later fragments need exact positions above them.
            tlm.ensureLayout(for: range)
            laidOut = end
            let before = (CACurrentMediaTime() - t0) * 1000
            if before > budgetMs { break }
            if before < budgetMs / 4 { stride = min(stride * 3 / 2, 12_000) }
        }
        workMs += (CACurrentMediaTime() - t0) * 1000
        chunks += 1
        if laidOut >= total {
            isComplete = true
            viewDidComplete?()
            onComplete?(Report(totalMs: workMs, chunks: chunks, wallMs: (CACurrentMediaTime() - started) * 1000))
        } else {
            schedule(gen)
        }
    }
}
