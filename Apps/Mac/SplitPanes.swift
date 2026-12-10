import AppKit
import BitKit

/// One side of a window's content: what it shows (a page, the journal,
/// Tasks, a saved search) and its own back and forward history.
final class ContentPane {
    let content: ContentController
    var editor: EditorViewController { content.editor }
    var back: [Place] = []
    var forward: [Place] = []
    /// A day step on its way (see `MainWindowController.openDay`).
    var pendingDay: String?
    var navigations = 0

    init() {
        content = ContentController(editor: EditorViewController())
    }
}

/// The window's content side: one pane, or two side by side in a stock
/// `NSSplitView` with a vertical divider.
final class PaneSplitController: NSViewController, NSSplitViewDelegate {
    let splitView = NSSplitView()
    private var shown: [NSViewController] = []

    /// The least width of a pane: the editor's column with its margins at Narrow.
    static let minimumPaneWidth: CGFloat = 360

    override func loadView() {
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.delegate = self
        view = splitView
    }

    /// Shows these controllers' views, left to right; a pane that joins
    /// splits the width in half.
    func setPanes(_ controllers: [NSViewController]) {
        _ = view
        for vc in shown where !controllers.contains(where: { $0 === vc }) {
            vc.view.removeFromSuperview()
            vc.removeFromParent()
        }
        for vc in controllers where !shown.contains(where: { $0 === vc }) {
            addChild(vc)
            vc.view.translatesAutoresizingMaskIntoConstraints = true
            vc.view.autoresizingMask = [.width, .height]
            splitView.addArrangedSubview(vc.view)
        }
        shown = controllers
        splitView.adjustSubviews()
        if controllers.count == 2 {
            splitView.layoutSubtreeIfNeeded()
            splitView.setPosition(((splitView.bounds.width - splitView.dividerThickness) / 2).rounded(), ofDividerAt: 0)
        }
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat {
        max(proposed, Self.minimumPaneWidth)
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat {
        min(proposed, splitView.bounds.width - Self.minimumPaneWidth)
    }

    /// The panes share a window resize in proportion (the stock behavior keeps the left one fixed).
    func splitView(_ splitView: NSSplitView, shouldAdjustSizeOfSubview view: NSView) -> Bool { true }
}
