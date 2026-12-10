#if os(macOS)
import AppKit
import Testing
@_spi(Checks) @testable import BitTextKit
import BitKit

/// `==text==` is the system's text highlight (idea 6.12): TextKit 2 draws it with the text, in
/// the accent color, in light and in dark.
@MainActor
@Suite struct HighlightTests {
    /// The share of pixels in `rect` (view coordinates) that are colored (not grey), drawn as the view draws.
    private func tinted(_ e: HeadlessEditor, _ rect: CGRect, dark: Bool) -> Double {
        e.text.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        e.layout()
        guard let rep = e.text.bitmapImageRepForCachingDisplay(in: rect) else { return 0 }
        e.text.cacheDisplay(in: rect, to: rep)
        var colored = 0, total = 0
        for x in 0..<rep.pixelsWide {
            for y in 0..<rep.pixelsHigh {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                total += 1
                if max(c.redComponent, c.greenComponent, c.blueComponent) - min(c.redComponent, c.greenComponent, c.blueComponent) > 0.08 { colored += 1 }
            }
        }
        return total == 0 ? 0 : Double(colored) / Double(total)
    }

    @Test func highlightIsTheSystemStyle() throws {
        let e = HeadlessEditor("# T\nplain words ==marked words== plain\nnext")
        e.select(e.at("next"))
        let storage = try #require(e.text.textStorage)
        #expect(storage.attribute(.textHighlightStyle, at: e.at("marked"), effectiveRange: nil) as? NSAttributedString.TextHighlightStyle == .default)
        #expect(storage.attribute(.textHighlightStyle, at: e.at("plain"), effectiveRange: nil) == nil)
        for dark in [false, true] {
            let a = try #require(e.text.rect(for: NSRange(location: e.at("marked"), length: 12)))
            let p = try #require(e.text.rect(for: NSRange(location: e.at("plain"), length: 11)))
            let on = tinted(e, a.insetBy(dx: 1, dy: 1), dark: dark), off = tinted(e, p.insetBy(dx: 1, dy: 1), dark: dark)
            #expect(on > 0.3, "dark \(dark): \(on) of the highlight is colored")
            #expect(off < 0.02, "dark \(dark): \(off) of plain text is colored")
        }
    }
}
#endif
