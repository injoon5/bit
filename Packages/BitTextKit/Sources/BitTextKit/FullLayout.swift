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

    public struct Report: Sendable {
        public var totalMs: Double
        public var chunks: Int
        public var wallMs: Double
    }

    private weak var layoutManager: NSTextLayoutManager?
    private var generation = 0
    private var laidOut = 0           // UTF-16 offset laid out so far
    private var started: CFTimeInterval = 0
    private var workMs: Double = 0
    private var chunks = 0
    public private(set) var isComplete = true
    public var budgetMs: Double = 6
    /// Called once the whole document is laid out (the height is now exact).
    public var onComplete: ((Report) -> Void)?

    public init() {}

    /// Starts over for `layoutManager` (call after loading a page or a full restyle).
    public func start(_ layoutManager: NSTextLayoutManager?) {
        self.layoutManager = layoutManager
        generation += 1
        laidOut = 0
        workMs = 0
        chunks = 0
        started = CACurrentMediaTime()
        isComplete = false
        schedule(generation)
    }

    public func cancel() {
        generation += 1
        isComplete = true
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
        var stride = 4_000
        while laidOut < total {
            let end = min(total, laidOut + stride)
            guard let endLocation = cm.location(cm.documentRange.location, offsetBy: end),
                  let range = NSTextRange(location: cm.documentRange.location, end: endLocation) else { break }
            // From the start each time: the already laid-out part is a no-op,
            // and later fragments need exact positions above them.
            tlm.ensureLayout(for: range)
            laidOut = end
            let elapsed = (CACurrentMediaTime() - t0) * 1000
            if elapsed > budgetMs { break }
            // Adapt the slice to what fits in the budget.
            if elapsed < budgetMs / 3 { stride *= 2 }
        }
        workMs += (CACurrentMediaTime() - t0) * 1000
        chunks += 1
        if laidOut >= total {
            isComplete = true
            onComplete?(Report(totalMs: workMs, chunks: chunks, wallMs: (CACurrentMediaTime() - started) * 1000))
        } else {
            schedule(gen)
        }
    }
}
