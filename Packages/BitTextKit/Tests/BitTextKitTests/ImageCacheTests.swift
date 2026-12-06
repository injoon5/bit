#if os(macOS)
import AppKit
import Testing
import Synchronization
@_spi(Checks) @testable import BitTextKit
import BitKit

/// Images and formulas stay drawn after the page is shown again (A2-01, A2-02, B-24):
/// the caches drop one old entry at a time, and a draw that finds no image asks for it.
@MainActor
@Suite(.serialized) struct ImageCacheTests {
    @Test func boundedCacheDropsOldestOnly() {
        var c = BoundedCache<Int, Int>(limit: 3)
        for i in 0..<3 { c.set(i, i) }
        _ = c.get(0)          // 0 is now the most recent
        c.set(3, 3)           // drops 1, the least recently used
        #expect(c.count == 3)
        #expect(c.get(1) == nil)
        #expect(c.get(0) == 0)
        #expect(c.get(2) == 2)
        #expect(c.get(3) == 3)
    }

    @Test func drawingAMissingImageRequestsIt() async throws {
        let loads = Mutex(0)
        let image = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!.makeImage()!
        let oldInfo = Attachments.info, oldLoad = Attachments.load
        defer { Attachments.info = oldInfo; Attachments.load = oldLoad }
        Attachments.info = { src in Attachments.Info(kind: .image, pixels: CGSize(width: 400, height: 300), name: src) }
        Attachments.load = { _, _ in loads.withLock { $0 += 1 }; return image }
        let src = "blob:cachetest\(UInt32.random(in: 0...UInt32.max))"
        // Nothing decoded yet and the page isn't styled by a decode request: drawing alone must ask.
        let e = HeadlessEditor("# T\n\n![a.png](\(src))\n\nafter")
        let view = e.scroll
        func draw() {
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
        }
        func settle(until n: Int) async throws {
            for _ in 0..<100 where loads.withLock({ $0 }) < n { try await Task.sleep(for: .milliseconds(20)) }
            try await Task.sleep(for: .milliseconds(50))
        }
        // Styling asks for the first decode.
        draw(); try await settle(until: 1)
        #expect(loads.withLock { $0 } == 1)
        // Past the 0.2 s fade-in, whose steps restyle the line (and so would ask again themselves).
        try await Task.sleep(for: .milliseconds(500))
        // Evicted, then drawn again with no restyle (the page shown again): drawing asks again.
        Attachments.evictAllForTesting()
        draw(); try await settle(until: 2)
        #expect(loads.withLock { $0 } == 2)
    }
}
#endif
