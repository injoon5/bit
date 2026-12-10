#if os(iOS)
import UIKit
import UniformTypeIdentifiers
import BitKit

// The text view's overlays: the title accessory, tables, and collection views in the text.
extension BitTextView {
    // MARK: - Overlays (title accessory, embeds, tables)

    /// UIKit marks a fragment's view for display every time it configures it, on every scroll
    /// step; `FragmentSurfaces` drops the mark when the view already holds that fragment's drawing.
    override public func textViewportLayoutController(_ controller: NSTextViewportLayoutController,
                                                      configureRenderingSurfaceFor textLayoutFragment: NSTextLayoutFragment) {
        super.textViewportLayoutController(controller, configureRenderingSurfaceFor: textLayoutFragment)
        FragmentSurfaces.didConfigure(textLayoutFragment, in: self)
    }

    override public func tintColorDidChange() {
        super.tintColorDidChange()
        FragmentSurfaces.invalidate()
    }

    /// Asking the text view itself to draw again still draws every fragment.
    override public func setNeedsDisplay() {
        FragmentSurfaces.invalidate()
        super.setNeedsDisplay()
    }

    override public func textViewportLayoutControllerWillLayout(_ controller: NSTextViewportLayoutController) {
        isInViewportLayout = true
        super.textViewportLayoutControllerWillLayout(controller)
    }

    override public func textViewportLayoutControllerDidLayout(_ controller: NSTextViewportLayoutController) {
        super.textViewportLayoutControllerDidLayout(controller)
        isInViewportLayout = false
        viewportLayouts += 1
        onViewportLayout?(isInLayoutPass)
        setNeedsOverlayLayout()
    }

    func layoutOverlays() {
        linesMayHaveMoved = false
        overlaysSettled = true
        layoutImageSelection()
        layoutTitleAccessory(titleAccessory)
        layoutEmbeds()
        layoutTables()
    }

    /// Moves the views that exist to their lines, as the lines are now. No view is made,
    /// measured or updated here (it runs inside a layout pass); a view whose block isn't the
    /// one it was paired with is left for the full pass.
    func placeOverlays() {
        layoutImageSelection()
        layoutTitleAccessory(titleAccessory)
        placeEmbeds()
        placeTables()
    }

    // MARK: - Tables


    override public func becomeFirstResponder() -> Bool {
        refusesFocus ? false : super.becomeFirstResponder()
    }

    /// A grid over each table's reserved line. A grid stays with its table (by the block's
    /// number): a table added above one being edited doesn't hand its grid another table.
    private func layoutTables() {
        let tables = engine.tables
        guard textLayoutManager != nil else { return }
        let ids = tables.map { engine.blockID(at: $0.range.lowerBound) }
        let kept = pair(ids, with: zip(tableGridIDs, tableGrids).map { (id: $0, view: $1) }) { _, _ in true }
        var grids: [BitTableGrid] = []
        for (n, block) in tables.enumerated() {
            if let grid = kept[n] {
                grid.update(table: block.table, theme: engine.theme)
                grids.append(grid)
            } else {
                let grid = BitTableGrid(table: block.table, theme: engine.theme)
                addSubview(grid)
                grids.append(grid)
            }
        }
        for old in tableGrids where !grids.contains(where: { $0 === old }) { old.removeFromSuperview() }
        tableGrids = grids
        tableGridIDs = ids
        for grid in grids {
            grid.onChange = { [weak self, weak grid] t in
                guard let self, let grid, let n = self.tableGrids.firstIndex(where: { $0 === grid }) else { return }
                self.replaceTable(at: n, with: t)
            }
            grid.onDelete = { [weak self, weak grid] in
                guard let self, let grid, let n = self.tableGrids.firstIndex(where: { $0 === grid }) else { return }
                self.deleteTable(at: n)
            }
            grid.onFieldResigning = { [weak self] on in self?.refusesFocus = on }
            grid.onReveal = { [weak self, weak grid] rect in
                guard let self, let grid else { return }
                self.scrollRectToVisible(grid.convert(rect, to: self), animated: true)
            }
            grid.onEdit = { [weak self, weak grid] in
                guard let self, let grid else { return }
                // The grid's table, not `block.table`: a cell edit may have just landed.
                self.callbacks.editTable?(grid.table) { [weak self, weak grid] t in
                    guard let self, let grid, let n = self.tableGrids.firstIndex(where: { $0 === grid }) else { return }
                    self.replaceTable(at: n, with: t)
                }
            }
            grid.margins = (textContainerInset.left, textContainerInset.right)
        }
        placeTables()
    }

    private func placeTables() {
        let tables = engine.tables
        guard !tables.isEmpty, textLayoutManager != nil, tableGrids.count == tables.count else { return }
        for (n, block) in tables.enumerated() where tableGridIDs[n] != nil && tableGridIDs[n] == engine.blockID(at: block.range.lowerBound) {
            // As tall as the line it sits on, read from the line.
            guard let f = fragmentFrame(at: block.range.lowerBound) else { continue }
            let height = engine.reservedHeight(at: block.range.lowerBound) ?? engine.theme.tableHeight(rows: block.table.rows.count)
            let frame = CGRect(x: 0, y: textContainerInset.top + f.minY, width: bounds.width, height: height)
            if tableGrids[n].frame != frame { tableGrids[n].frame = frame }
        }
    }

    private func deleteTable(at n: Int) {
        let tables = engine.tables
        guard n < tables.count else { return }
        let r = deletionRange(of: tables[n].range)
        replaceBlock(NSRange(location: r.lowerBound, length: r.count), with: "", actionName: "Delete Table")
    }

    /// Taps and presses on a table belong to the table; scrolling still passes
    /// through, except a sideways drag on a table or embed that can scroll
    /// sideways: that one is the scroller's alone (`SidewaysScrollView`).
    override public func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        if g === panGestureRecognizer, let handle = imageHandle.superview == nil ? nil : imageHandle,
           handle.frame.contains(g.location(in: self)) {
            return false
        }
        if g === panGestureRecognizer, let inner = sidewaysScroller(at: panGestureRecognizer.location(in: self)),
           inner.canScrollSideways, SidewaysScrollView.isSideways(panGestureRecognizer.velocity(in: self)) {
            return false
        }
        // A tap on the `=` result is its own (it puts the result in); the text's taps there
        // would show the caret's menu instead.
        if g.view === self, !(g is UIPanGestureRecognizer), isOnMathGhost(g.location(in: self)) {
            return false
        }
        if g.view === self, !(g is UIPanGestureRecognizer),
           tableGrids.contains(where: { !$0.isHidden && $0.frame.contains(g.location(in: self)) })
            || embedViews.contains(where: { $0.frame.contains(g.location(in: self)) }) {
            return false
        }
        return super.gestureRecognizerShouldBegin(g)
    }

    /// The sideways scroller under a point (in this view), if any.
    private func sidewaysScroller(at p: CGPoint) -> SidewaysScrollView? {
        var v = hitTest(p, with: nil)
        while let x = v, x !== self {
            if let s = x as? SidewaysScrollView { return s }
            v = x.superview
        }
        return nil
    }

    // MARK: - Collection views in the text


    /// A view for every `bit-view` block, each measured at the column's width as it is now. A
    /// view stays with its block (by the block's number) while the block shows the same view.
    /// Runs right after a restyle (a block that changed its view reserves the new view's
    /// height before the next frame) and before the views are placed. It sets no frames.
    func syncEmbeds() {
        guard !isSyncingEmbeds else { return }
        isSyncingEmbeds = true
        defer { isSyncingEmbeds = false }
        let blocks = engine.embeds
        guard let make = makeEmbed, textLayoutManager != nil else { return }
        let ids = blocks.map { engine.blockID(at: $0.range.lowerBound) }
        let existing: [(id: Int?, view: UIView & EmbedView)] = zip(embedViewIDs, embedViews).map { (id: $0, view: $1) }
        var unused = existing
        var views: [UIView & EmbedView] = []
        for (n, block) in blocks.enumerated() {
            // Its own view (same number, still the same collection and view), else one nobody's number claims.
            let k = unused.firstIndex { $0.id != nil && $0.id == ids[n] && $0.view.embedKey == block.key }
                ?? unused.firstIndex { v in v.view.embedKey == block.key && !ids.contains(where: { $0 != nil && $0 == v.id }) }
            if let k { views.append(unused.remove(at: k).view) } else {
                let v = make(block.collectionId, block.view)
                addSubview(v)
                views.append(v)
            }
        }
        for old in embedViews where !views.contains(where: { $0 === old }) { old.removeFromSuperview() }
        embedViews = views
        embedViewIDs = ids
        embedHeights = embedHeights.filter { ids.contains($0.key) }
        for v in views {
            // The block and the width are found when it measures: after a rotation or an edit above, the old ones are wrong.
            v.onHeightChange = { [weak self, weak v] in
                guard let self, let v, let n = self.embedViews.firstIndex(where: { $0 === v }), n < self.embedViewIDs.count,
                      let id = self.embedViewIDs[n] else { return }
                self.embedMeasured(id, height: v.fittingHeight(width: self.columnWidth))
            }
            v.onFieldResigning = { [weak self] on in self?.refusesFocus = on }
            v.onChangeView = { [weak self, weak v] view in
                guard let self, let v, let n = self.embedViews.firstIndex(where: { $0 === v }) else { return }
                self.rewriteEmbed(at: n, view: view)
            }
            v.onRemove = { [weak self, weak v] in
                guard let self, let v, let n = self.embedViews.firstIndex(where: { $0 === v }) else { return }
                self.removeEmbed(at: n)
            }
            v.onReveal = { [weak self, weak v] rect in
                guard let self, let v else { return }
                self.scrollRectToVisible(v.convert(rect, to: self), animated: true)
            }
            // The text's margins first: a list measures its rows inside them.
            v.sideMargins = (textContainerInset.left, textContainerInset.right)
            v.onHeightChange?()
        }
    }

    private func layoutEmbeds() {
        syncEmbeds()
        placeEmbeds()
    }

    private func placeEmbeds() {
        let blocks = engine.embeds
        guard !blocks.isEmpty, textLayoutManager != nil, embedViews.count == blocks.count else { return }
        for (n, block) in blocks.enumerated() where embedViewIDs[n] != nil && embedViewIDs[n] == engine.blockID(at: block.range.lowerBound) {
            // Edge to edge; the view lines its content up with the text itself.
            guard let frame = embedFrame(block, x: 0, width: bounds.width) else { continue }
            if embedViews[n].frame != frame { embedViews[n].frame = frame }
        }
    }

    private func rewriteEmbed(at n: Int, view: String) {
        let blocks = engine.embeds
        guard n < blocks.count else { return }
        let r = blocks[n].range
        replaceBlock(NSRange(location: r.lowerBound, length: r.count),
                     with: CollectionEmbed.markdown(collection: blocks[n].collectionId, view: view), actionName: "Change View")
    }

    private func removeEmbed(at n: Int) {
        let blocks = engine.embeds
        guard n < blocks.count else { return }
        let r = deletionRange(of: blocks[n].range)
        replaceBlock(NSRange(location: r.lowerBound, length: r.count), with: "", actionName: "Remove Collection View")
    }

    /// A block's text replaced as one undoable step (a table cell, Delete
    /// Table, Change View, Remove Collection View, an image's move or width),
    /// through UIKit's `replace(_:withText:)`: an edit of the storage behind
    /// UIKit's back made it drop every earlier step of its text undo,
    /// so typing before a table edit couldn't be undone. UIKit's `replace`
    /// turns a table's `---` into em dashes while the text isn't first
    /// responder (the table sheet has the focus), smart dashes off or not
    /// (still so on iOS 27.3), and a rule line just above the range with
    /// them: what it wrote, inside the range or beside it, is put back as
    /// given within the same undo step. The caret and scroll position stay.
    func replaceBlock(_ range: NSRange, with replacement: String, actionName: String?) {
        let before = text ?? ""
        let ns = before as NSString
        guard NSMaxRange(range) <= ns.length, ns.substring(with: range) != replacement,
              let r = textRange(range.location..<NSMaxRange(range)) else { return }
        let length = (replacement as NSString).length
        let sel = Self.shiftedSelection(selectedRange, afterReplacing: range, withLength: length)
        let offset = contentOffset
        undoManager?.beginUndoGrouping()
        isApplying = true
        replace(r, withText: replacement)
        // Q-03: the repair used to assume all of UIKit's change landed in the range, so a rule
        // turned into an em dash above a table shifted the table's repair by two characters
        // (`| | a | b |` over a two-column delimiter row).
        if let fix = (text ?? "").repair(replacing: range, of: before, with: replacement), let back = textRange(fix.range) {
            replacementFixups += 1
            lastFixup = ((text ?? "") as NSString).substring(with: NSRange(location: fix.range.lowerBound, length: fix.range.count))
            replace(back, withText: fix.replacement)
            // Still not what we meant: the storage itself (correct text over undo history).
            if let again = (text ?? "").repair(replacing: range, of: before, with: replacement) {
                engine.storage.replaceCharacters(in: NSRange(location: again.range.lowerBound, length: again.range.count), with: again.replacement)
            }
        }
        isApplying = false
        undoManager?.endUndoGrouping()
        if let actionName { undoManager?.setActionName(actionName) }
        selectedRange = NSRange(location: min(sel.location, (text as NSString).length), length: min(sel.length, max(0, (text as NSString).length - sel.location)))
        setContentOffset(offset, animated: false)
        textDidChange()
    }

    /// `-BitShow blockundo`: the first table's first body cell set to `text`, as the table sheet does.
    @_spi(Checks) public func checkEditTableCell(_ text: String) -> Bool {
        guard var t = engine.tables.first?.table, !t.rows.isEmpty, !t.rows[0].isEmpty else { return false }
        t.rows[0][0] = text
        replaceTable(at: 0, with: t)
        return true
    }
}
#endif
