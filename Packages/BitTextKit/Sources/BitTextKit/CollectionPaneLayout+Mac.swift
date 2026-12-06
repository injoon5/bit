#if os(macOS)
import AppKit
import BitKit

// The collection pane's layout: its fitting height, and placing the gallery's cards on screen.
extension MacCollectionPane {
    public func fittingHeight(width: CGFloat) -> CGFloat {
        var h = Self.barHeight + 6
        let n = shownRows
        switch current.kind {
        case .calendar:
            if !addDate.isHidden { return h + 64 }
            return h + Self.calendarHeaderHeight + CalendarGridView.height(compact: calendarGrid.compact) + 6
        case _ where rows.isEmpty: return h + 44
        // The table's top rule sits just under the bar (your note: the gap was far too tall).
        case .table: h += Self.tableGap - 6 + theme.tableRowHeight * CGFloat(n + 1) + theme.tableMargin + 1
        case .list: h += listHeight + 12
        case .gallery: h += galleryHeight(width) + 4
        }
        if shownRowCount < rows.count { h += 26 }
        return h.rounded(.up)
    }

    /// A group's header is a row's height: no per-row heights (that costs the 500-row open).
    static let listHeaderHeight: CGFloat = listRowHeight
    static let galleryHeaderHeight: CGFloat = 32

    private var listHeight: CGFloat {
        items.reduce(0) { h, item in h + (item.row == nil ? Self.listHeaderHeight : Self.listRowHeight) }
    }

    private func galleryHeight(_ width: CGFloat) -> CGFloat {
        let perRow = max(1, Int((width + 12) / (Self.card.width + 12)))
        let card = galleryCardHeight
        return sections.reduce(0) { h, s in
            h + (s.group == nil ? 0 : Self.galleryHeaderHeight) + CGFloat((s.rows.count + perRow - 1) / perRow) * (card + 12)
        }
    }

    /// Whether any card of the gallery has a line of properties under its title. When none
    /// has, the cards are that line shorter: a blank line kept for it put a title nearer to the
    /// next row's card than to its own.
    private var galleryShowsMeta: Bool {
        sections.contains { $0.rows.contains { !CollectionSupport.metaLine($0, columns: columns, max: 2, checkedAsName: false).isEmpty } }
    }
    private var galleryCardHeight: CGFloat { Self.card.height - (galleryShowsMeta ? 0 : GalleryCard.metaHeight) }

    public override func layout() {
        super.layout()
        let w = bounds.width
        if let snap, switcherFit.map({ abs($0.width - w) >= 1 }) ?? true { configureSwitcher(snap, width: w) }
        bar.frame = CGRect(x: 0, y: 0, width: w, height: Self.barHeight)
        let top = Self.barHeight + 6
        let n = shownRows
        tableScroll.isHidden = current.kind != .table || rows.isEmpty
        rules.isHidden = tableScroll.isHidden
        addProperty.isHidden = current.kind != .table || fixedViewId != nil
        listScroll.isHidden = current.kind != .list || rows.isEmpty
        galleryScroll.isHidden = current.kind != .gallery || rows.isEmpty
        calendarGrid.isHidden = !isCalendar || !addDate.isHidden
        if !isCalendar { addDate.isHidden = true }
        empty.frame = CGRect(x: 0, y: top + 8, width: w, height: 20)
        addDate.sizeToFit()
        addDate.frame.origin = CGPoint(x: 0, y: top + 32)
        var contentBottom = top
        switch current.kind {
        case .table:
            let h = theme.tableRowHeight
            let tableHeight = h * CGFloat(n + 1)
            table.headerView?.frame.size.height = h
            // The sideways scroller sits in the margin under the bottom rule (small, never over a row).
            let ruleTop = Self.barHeight + Self.tableGap
            tableScroll.frame = CGRect(x: 0, y: ruleTop, width: w, height: tableHeight + 1 + theme.tableMargin)
            let contentWidth = table.tableColumns.reduce(0) { $0 + $1.width }
            rules.frame = CGRect(x: 0, y: ruleTop, width: w, height: tableHeight + 1)
            // Sort and Filter end on the table's right edge, not the page's.
            bar.frame.size.width = min(w, max(bar.fittingSize.width, contentWidth))
            rules.rowHeight = h
            rules.rows = n
            rules.contentWidth = min(w, contentWidth)
            rules.needsDisplay = true
            EdgeFade.update(tableScroll)
            let s = addProperty.fittingSize
            addProperty.frame = CGRect(x: min(w - s.width, contentWidth + 4), y: ruleTop + (h - s.height) / 2, width: s.width, height: s.height)
            contentBottom = rules.frame.maxY + theme.tableMargin
        case .list:
            listScroll.frame = CGRect(x: -8, y: top, width: w + 16, height: listHeight + 8)
            contentBottom = listScroll.frame.maxY
        case .calendar:
            let hh = Self.calendarHeaderHeight
            monthLabel.sizeToFit()
            // A label draws 2 pt in from its frame: -2 puts the glyphs on the grid's edge.
            monthLabel.frame.origin = CGPoint(x: -2, y: top + ((hh - monthLabel.frame.height) / 2).rounded() - 2)
            monthNav.sizeToFit()
            monthNav.frame.origin = CGPoint(x: w - monthNav.frame.width, y: top + ((hh - monthNav.frame.height) / 2).rounded() - 2)
            calendarGrid.frame = CGRect(x: 0, y: top + hh, width: w, height: CalendarGridView.height(compact: calendarGrid.compact))
            contentBottom = calendarGrid.frame.maxY
        case .gallery:
            let perRow = max(1, Int((w + 12) / (Self.card.width + 12)))
            // Cards fill the row edge to edge, 12 pt apart.
            if let flow = gallery.collectionViewLayout as? NSCollectionViewFlowLayout {
                let itemWidth = ((w - 12 * CGFloat(perRow - 1)) / CGFloat(perRow)).rounded(.down)
                let itemSize = CGSize(width: itemWidth, height: galleryCardHeight)
                if abs(flow.itemSize.width - itemWidth) > 0.5 || flow.itemSize.height != itemSize.height { flow.itemSize = itemSize }
                let header = sections.first?.group == nil ? NSSize.zero : NSSize(width: w, height: Self.galleryHeaderHeight)
                if flow.headerReferenceSize != header { flow.headerReferenceSize = header }
            }
            let height = galleryHeight(w)
            galleryArea = CGRect(x: 0, y: top, width: w, height: height)
            if gallery.frame.size != galleryArea.size { gallery.frame = CGRect(x: 0, y: 0, width: w, height: height) }
            placeGallerySlice()
            contentBottom = galleryArea.maxY
        }
        more.sizeToFit()
        more.frame.origin = CGPoint(x: 0, y: contentBottom + 2)
    }

    // MARK: - The gallery makes only the cards on screen

    /// The gallery's scroll view covers only the part of the gallery that is on screen (and
    /// as much again above and below), scrolled to that part; the page's own scroll view still
    /// does the scrolling. A collection view makes an item for everything its scroll view
    /// shows. Sized to the whole gallery, as it was, that was every card of the collection:
    /// 5,000 cards built and laid out to open the page (13 s), and walked on every scroll step.
    private func placeGallerySlice(scrolled: Bool = false) {
        guard current.kind == .gallery, !galleryScroll.isHidden, galleryArea.height > 0 else { return }
        let visible = visibleRect
        let reach = max(240, visible.height)
        if scrolled {
            // Still half a screen of cards past each edge of the screen: leave it, so most scroll steps do nothing here.
            let needed = galleryArea.intersection(visible.insetBy(dx: 0, dy: -reach / 2))
            let covered = galleryScroll.frame.insetBy(dx: GalleryScrollView.bleed, dy: GalleryScrollView.bleed)
            if needed.isNull || needed.height < 1 || covered.insetBy(dx: -1, dy: -1).contains(needed) { return }
        }
        var slice = galleryArea.intersection(visible.insetBy(dx: 0, dy: -reach))
        if slice.isNull || slice.height < 1 {
            // Nothing of it near the screen: a sliver at the nearer end, so the collection view keeps a place.
            let y = visible.maxY <= galleryArea.minY ? galleryArea.minY : max(galleryArea.minY, galleryArea.maxY - 1)
            slice = CGRect(x: galleryArea.minX, y: y, width: galleryArea.width, height: min(1, galleryArea.height))
        }
        slice.origin.x = galleryArea.minX
        slice.size.width = galleryArea.width
        // The scroll view is the slice and the shadows' room around it; its content insets put
        // the cards back where the slice is (the clip view's origin is that much before the cards').
        let bleed = GalleryScrollView.bleed
        let frame = slice.insetBy(dx: -bleed, dy: -bleed)
        if galleryScroll.frame != frame { galleryScroll.frame = frame }
        let origin = CGPoint(x: -bleed, y: slice.minY - galleryArea.minY - bleed)
        if galleryScroll.contentView.bounds.origin != origin {
            galleryScroll.contentView.scroll(to: origin)
            galleryScroll.reflectScrolledClipView(galleryScroll.contentView)
        }
    }

    /// The page scrolled or its window changed size: another part of the gallery is on screen.
    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        pageScrollObservers.forEach { NotificationCenter.default.removeObserver($0) }
        pageScrollObservers = []
        guard window != nil, let clip = enclosingScrollView?.contentView else { return }
        clip.postsBoundsChangedNotifications = true
        clip.postsFrameChangedNotifications = true
        for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
            pageScrollObservers.append(NotificationCenter.default.addObserver(forName: name, object: clip, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.placeGallerySlice(scrolled: true) }
            })
        }
        placeGallerySlice()
    }
}
#endif
