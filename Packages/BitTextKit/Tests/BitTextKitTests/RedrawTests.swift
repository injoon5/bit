#if os(macOS)
import AppKit
import Testing
@_spi(Checks) @testable import BitTextKit
import BitKit

/// How a fragment is drawn again without a restyle (A1-02..A1-05, A2-03, A2-15, B-18).
/// A fragment's view draws when its layer displays; the off-screen window never displays, so
/// each test displays the views AppKit made and counts the fragments that drew.
@MainActor
@Suite(.serialized) struct RedrawTests {
    /// The views AppKit shows the text in (instrumentation only: the editor itself finds a
    /// fragment's view through `fragmentViews(showing:)`).
    private func display(_ e: HeadlessEditor) -> Int {
        let before = BitLayoutFragment.drawCount
        for holder in e.text.subviews { for v in holder.subviews { v.layer?.displayIfNeeded() } }
        return BitLayoutFragment.drawCount - before
    }

    private func range(_ e: HeadlessEditor, _ at: Int, _ length: Int) -> NSTextRange {
        let cm = e.text.textLayoutManager!.textContentManager!
        let a = cm.location(cm.documentRange.location, offsetBy: at)!
        return NSTextRange(location: a, end: cm.location(a, offsetBy: length))!
    }

    /// The proof that keeps `fragmentViews(showing:)`: on macOS 27 no documented call draws a
    /// fragment again; marking its own view does. If a documented call starts to work, this
    /// fails, and the lookup should give way to that call.
    @Test func onlyTheFragmentViewRedraws() {
        let e = HeadlessEditor("# T\n\nfirst paragraph here\n\nsecond paragraph here\n\nthird")
        let tlm = e.text.textLayoutManager!
        let r = range(e, 5, 20)
        _ = display(e)
        #expect(display(e) == 0)
        tlm.invalidateRenderingAttributes(for: r); e.layout()
        #expect(display(e) == 0, "invalidateRenderingAttributes(for:) draws now: use it")
        tlm.addRenderingAttribute(.foregroundColor, value: NSColor.red, for: r); e.layout()
        #expect(display(e) == 0, "a rendering attribute draws now: use it")
        tlm.removeRenderingAttribute(.foregroundColor, for: r); e.layout()
        tlm.invalidateLayout(for: r); tlm.textViewportLayoutController.layoutViewport()
        #expect(display(e) == 0, "invalidateLayout(for:) draws now: use it")
        tlm.textLayoutFragment(for: r.location)?.invalidateLayout(); tlm.textViewportLayoutController.layoutViewport()
        #expect(display(e) == 0, "the fragment's invalidateLayout() draws now: use it")
        e.text.setNeedsDisplay(e.text.bounds)
        #expect(display(e) == 0, "the text view's setNeedsDisplay draws its fragments now")
        #expect(e.text.redrawFragments(in: 5..<25))
        #expect(display(e) == 1)
    }

    /// A fragment asked to draw while outside the viewport draws when it comes into it, not
    /// only when its block's first line is in it (A1-03).
    @Test func offScreenRedrawDrawsWhenScrolledIn() {
        let lines = (0..<200).map { "Paragraph \($0) with some words in it." }.joined(separator: "\n\n")
        let e = HeadlessEditor("# T\n\n" + lines, size: CGSize(width: 800, height: 400))
        let target = (e.string as NSString).range(of: "Paragraph 150 ")
        e.text.textLayoutManager!.ensureLayout(for: e.text.textLayoutManager!.documentRange)
        // Scroll it in once, so AppKit has drawn it, then away again.
        let y = e.text.fragmentFrame(at: target.location)!.minY
        e.scroll.contentView.scroll(to: CGPoint(x: 0, y: y - 100)); e.layout(); _ = display(e)
        e.scroll.contentView.scroll(to: .zero); e.layout(); _ = display(e)
        #expect(e.text.redrawFragments(in: target.location..<NSMaxRange(target)))
        #expect(display(e) == 0)
        e.scroll.contentView.scroll(to: CGPoint(x: 0, y: y - 100)); e.layout()
        #expect(display(e) >= 1)
        #expect(e.text.pendingRedraws.count == 0)
    }

    /// Every fragment of a block draws again, not only the one its range starts in.
    @Test func everyFragmentOfARangeRedraws() {
        let e = HeadlessEditor("# T\n\none\n\ntwo\n\nthree")
        _ = display(e)
        let s = e.string as NSString
        let from = s.range(of: "one").location, to = NSMaxRange(s.range(of: "three"))
        #expect(e.text.redrawFragments(in: from..<to))
        #expect(display(e) == 5)   // one, blank, two, blank, three
    }
}
#endif
