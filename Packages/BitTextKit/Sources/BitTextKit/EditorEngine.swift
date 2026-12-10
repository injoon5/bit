import Foundation
import QuartzCore
import BitKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The live-preview brain shared by both text views.
///
/// - Every character edit updates the incremental `MarkdownDocument`
///   immediately (parsing is pure, so it is safe even during IME composition).
/// - Styling is applied in `flush()`, which the view calls after an edit or a
///   selection change. `flush()` does nothing while the view has marked text
///   (Korean composition); the dirty range is kept and styled after commit.
/// - Markers that a caret move reveals fade in over 120 ms. Typing
///   never fades (it would flicker), and nothing fades with Reduce Motion.
@_spi(Checks) public final class EditorEngine: NSObject {

    let storage: NSTextStorage
    let styler: MarkdownStyler
    private(set) var document: MarkdownDocument

    /// Asked before every restyle. The view answers whether IME composition is active.
    var isComposing: () -> Bool = { false }
    /// Called after the whole text was restyled (load, theme change): layout
    /// must start over, so the view restarts its full layout.
    var onFullRestyle: (() -> Void)?
    /// Called after a restyle that may have moved what the view lays over the
    /// text (tables, `bit-view` embeds, the title accessory): their frames are stale.
    var onOverlaysChanged: (() -> Void)?
    /// Called after lines were restyled, with the range of text they cover: TextKit has thrown
    /// their layout away, and lays out again only what is in the viewport.
    var onLayoutInvalidated: ((Range<Int>) -> Void)?
    /// Asks the view to draw the lines in this range again, with nothing about their
    /// attributes or layout changed (an image decoded, a step of its fade). False when the
    /// view can't: then the lines are restyled, which lays them out again too.
    var onRedraw: ((Range<Int>) -> Bool)?

    /// Counters for the editor performance checks.
    @_spi(Checks) public struct Stats: Sendable {
        public var restyles = 0
        public var restyledLines = 0
        public var restylesWhileComposing = 0
        public var deferredWhileComposing = 0
        public var lastFullStyleMs: Double = 0
        public var lastParseMs: Double = 0
        public var fades = 0
    }
    private(set) var stats = Stats()

    private var dirty: Range<Int>? = nil
    private var styledSelection: Range<Int>? = nil
    /// Markers revealed by the last flush (absolute ranges), to fade in only new ones.
    private var revealed: [Range<Int>: MarkerKind] = [:]
    private var fade: MarkerFade?
    /// Images, formulas and embed heights that arrived while composing: their
    /// lines restyle at the next flush (styling waits for the commit).
    private var arrivedSources: Set<String> = []
    private var arrivedFormulas: Set<String> = []
    private var embedsChanged = false

    // MARK: - Folds and structure commands

    /// The folded headings; the content storage's delegate, which leaves their sections out of layout.
    let folds = FoldState()
    /// Called after an edit moved, added or dropped folds: the offsets whose layout changed.
    var onFoldsChanged: ((Range<Int>) -> Void)?
    /// Where folds are kept on this device (`BitTextView.foldKey`).
    var foldKey: String?
    /// The heading line (its start) under the pointer, whose chevron shows (Mac).
    var foldHover: Int?
    /// Where Expand Selection began, and the selection it made last (Shrink walks back to it).
    var expansion: (origin: Range<Int>, last: Range<Int>)?

    private static func foldsDefaultsKey(_ key: String) -> String { "bit.folds." + key }

    /// Keeps the folds' names for this page on this device (never synced).
    func saveFolds() {
        guard let foldKey else { return }
        let keys = folds.keys(document, storage.string as NSString)
        let k = Self.foldsDefaultsKey(foldKey)
        if keys.isEmpty { UserDefaults.standard.removeObject(forKey: k) } else { UserDefaults.standard.set(keys, forKey: k) }
    }

    init(storage: NSTextStorage, theme: EditorTheme) {
        self.storage = storage
        self.styler = MarkdownStyler(theme: theme)
        layoutDelegate = BitTextLayoutDelegate()
        self.document = MarkdownDocument(text: storage.string as NSString)
        super.init()
        storage.delegate = self
        observeMath()
        observeAttachments()
        observeDay()
    }

    var theme: EditorTheme {
        get { styler.theme }
        set {
            guard newValue != styler.theme else { return }
            styler.theme = newValue
            // Never restyle during marked text: the whole page waits for the composition to end.
            guard !isComposing() else { deferredLines.insert(integersIn: 0..<document.lines.count); return }
            restyleAll(selection: styledSelection)
        }
    }

    /// Counts `load`s: work that awaits (an attachment being stored) checks it is still on
    /// the text it started on before it edits.
    private(set) var loadGeneration = 0

    func load(_ text: String) {
        loadGeneration += 1
        stopFade()
        revealed = [:]
        sourceOpen = false
        openSpan = nil
        styledOpenSpan = nil
        revealFrozen = false
        expansion = nil
        foldHover = nil
        folds.set([], document)
        folds.pendingKeys = foldKey.flatMap { UserDefaults.standard.stringArray(forKey: Self.foldsDefaultsKey($0)) }
        storage.beginEditing()
        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: text)
        storage.endEditing()
        pendingEdit = nil
        styler.spelling?.markAllDirty(length: storage.length)
        restyleAll(selection: nil)
    }

    /// Restyles lines whose look changed without a text change (spelling marks).
    func restyleLines(_ indices: [Int]) {
        guard !indices.isEmpty else { return }
        restyleOrDefer(IndexSet(indices))
    }

    /// Restyles `lines` now, or once the composition ends (never during marked text).
    private func restyleOrDefer(_ lines: IndexSet) {
        guard !isComposing() else { deferredLines.formUnion(lines); return }
        restyle(lines, selection: styledSelection)
    }
    /// Lines whose restyle waited for a composition to end (`takeArrivals`).
    private var deferredLines = IndexSet()

    private func restyleAll(selection: Range<Int>?) {
        let t0 = CACurrentMediaTime()
        stopFade()
        dirty = nil
        styledSelection = selection
        restyle(lines: 0..<document.lines.count, selection: selection)
        stats.lastFullStyleMs = (CACurrentMediaTime() - t0) * 1000
        onFullRestyle?()
    }

    // MARK: - Edits, for list numbering

    /// The text changed since the view last asked (`takePendingEdit`): where (in the text as it
    /// is now), how many lines it added (or removed, negative), and the first number of the
    /// ordered list the change began in, as it was before.
    struct PendingEdit {
        var range: Range<Int>
        var lineDelta: Int
        var previousStart: (indent: Int, number: Int)?
    }

    private var pendingEdit: PendingEdit?

    func takePendingEdit() -> PendingEdit? {
        defer { pendingEdit = nil }
        return pendingEdit
    }

    // MARK: - Called by the text view

    /// Applies pending styles and marker reveals. Call after text and selection changes.
    /// Pass `nil` when the view is not editing: then every marker stays hidden.
    func flush(selection: NSRange?) {
        guard !isComposing() else {
            stats.deferredWhileComposing += 1
            return
        }
        updateBlockSelection(selection)
        // Markers reveal around a caret only. A range selection keeps the page
        // rendered; revealing every marker in it turned the page into raw markdown.
        let sel = revealFrozen ? styledSelection : selection.flatMap { $0.length == 0 ? $0.location..<$0.location : nil }
        let textChanged = dirty != nil
        var lines = IndexSet()
        if let dirty {
            let r = document.lineIndices(touching: clamp(dirty))
            lines.insert(integersIn: r.lowerBound...r.upperBound)
        }
        if sel != styledSelection {
            // Markers can only change state on lines the old or new selection touches.
            for s in [styledSelection, sel].compactMap({ $0 }) {
                let r = document.lineIndices(touching: clamp(s))
                lines.insert(integersIn: r.lowerBound...r.upperBound)
            }
        }
        // A link's source opened or closed on purpose: its line shows or hides it.
        let spanChanged = openSpan != styledOpenSpan
        if spanChanged {
            for s in [styledOpenSpan, openSpan].compactMap({ $0 }) {
                let r = document.lineIndices(touching: clamp(s))
                lines.insert(integersIn: r.lowerBound...r.upperBound)
            }
            styledOpenSpan = openSpan
        }
        dirty = nil
        let arrivals = takeArrivals()
        lines.formUnion(arrivals)
        let previousSelection = styledSelection
        styledSelection = sel
        // A table, an embed, display math and an attachment run restyle as a
        // whole: a table's first line holds the height of all its rows, and the
        // caret entering or leaving math or attachments shows or hides their source.
        let index = blocks
        for i in lines { if let block = index.block(ofLine: i) { lines.insert(integersIn: index.lines(of: block)) } }
        for (old, new) in [(revealedAttachments(previousSelection), revealedAttachments(sel)), (revealedMath(previousSelection), revealedMath(sel))] where old != new {
            for block in [old, new].compactMap({ $0 }) { lines.insert(integersIn: index.lines(of: block)) }
        }
        if textChanged, index.tables.count != lastTableCount || lines.contains(where: { nearTable($0) }) {
            lines.formUnion(staleTableLines())
        }
        lastTableCount = index.tables.count
        // A quote line next to changed ones: where its bar starts and ends follows them.
        if textChanged {
            for r in lines.rangeView {
                for j in [r.lowerBound - 1, r.upperBound] where j >= 0 && j < document.lines.count && document.lines[j].style.quoteDepth > 0 {
                    lines.insert(j)
                }
            }
        }
        guard !lines.isEmpty else { return }
        // A caret that only moved: if it reveals and hides nothing, the lines look the same.
        if !textChanged, arrivals.isEmpty, !spanChanged, selectionChangesNothing(from: previousSelection, to: sel, lines: lines) { return }
        stopFade()
        restyle(lines, selection: sel)
        let now = revealedMarkers(for: sel)
        if !textChanged && !MarkerFade.reduceMotion {
            let fresh = now.filter { revealed[$0.key] == nil }
            if !fresh.isEmpty { startFade(fresh) }
        }
        revealed = now
    }

    /// Whether a selection change (no text change) leaves every line it touches looking the
    /// same: no marker shows or hides, no block shows or hides its source, and no line among
    /// them is one whose look follows the caret without a marker (a `---` rule, a footnote
    /// mark). Then the restyle, and the layout it would cause, is skipped: most caret moves
    /// through prose.
    private func selectionChangesNothing(from old: Range<Int>?, to new: Range<Int>?, lines: IndexSet) -> Bool {
        guard revealedAttachments(old) == revealedAttachments(new), revealedMath(old) == revealedMath(new),
              revealedMarkers(for: old) == revealedMarkers(for: new) else { return false }
        let text = storage.string as NSString
        for i in lines where i < document.lines.count {
            let line = document.lines[i]
            switch line.style.block {
            // (A fence shows its marks only while the caret is on its line: not here.)
            case .paragraph, .heading, .bullet, .ordered, .task, .quote, .blank, .code: break
            default: return false
            }
            guard line.length > 0 else { continue }
            let s = text.substring(with: NSRange(location: line.start, length: line.length))
            if s.contains("[^") || Dialect.isRule(s) { return false }
        }
        return true
    }

    /// Attributes for text typed at `caret` (also used for marked text).
    func typingAttributes(at caret: Int) -> [NSAttributedString.Key: Any] {
        styler.typingAttributes(in: document, caret: min(caret, storage.length), storage: storage)
    }

    /// A caret on an empty line sits in a deliberately short blank line (60%
    /// of a line, so blank lines don't open big gaps). The caret there should
    /// still be a full body line tall: this is that height, or nil when the
    /// caret's line has text.
    func emptyLineCaretHeight(at caret: Int) -> CGFloat? {
        guard !document.lines.isEmpty, caret <= storage.length else { return nil }
        let line = document.lines[document.lineIndex(containing: caret)]
        guard case .blank = line.style.block else { return nil }
        return theme.lineHeight(for: .paragraph, isTitle: false)
    }

    /// `[[query` or `@query` right before `caret`, for completion.
    func completionTrigger(caret: Int) -> CompletionTrigger? {
        // `:emoji` shortcodes on the Mac only (the iPhone has the emoji keyboard).
        #if os(macOS)
        let emoji = true
        #else
        let emoji = false
        #endif
        return EditCommands.completionTrigger(text: storage.string as NSString, document: document, caret: caret, emoji: emoji)
    }

    // MARK: - Properties grid

    /// The height of the properties grid under the title (0 = none). The
    /// title's paragraph spacing makes the room; the view lays the grid over it.
    var titleAccessoryHeight: CGFloat {
        get { styler.titleGap }
        set {
            guard abs(newValue - styler.titleGap) > 0.5 else { return }
            styler.titleGap = newValue
            guard !document.lines.isEmpty else { return }
            restyleOrDefer(IndexSet(integer: 0))
            onOverlaysChanged?()
        }
    }

    // MARK: - Blocks that show as something other than their text

    /// A ` ```bit-view collection=p:<id> view=<kind or id> ``` ` block:
    /// shown as the collection's view over the space its first line reserves,
    /// like a table (the caret skips it; its text never shows).
    struct EmbedBlock: Equatable {
        var lines: Range<Int>
        var range: Range<Int>
        var collectionId: String
        var view: String?
        /// The view's identity: a block keeps its view (and measured height) while this stays.
        var key: String { "\(collectionId)|\(view ?? "")" }
    }

    /// `$$` … `$$` (or a one-line `$$x$$`), drawn as a formula.
    struct MathBlock: Equatable {
        var lines: Range<Int>
        var range: Range<Int>
        var latex: String
    }

    /// Consecutive image and file lines, drawn as one image, a gallery or file chips.
    struct AttachmentRun: Equatable {
        var lines: Range<Int>
        var range: Range<Int>
        var sources: [String]
        /// The width set on each line (`![name|320](…)`).
        var widths: [CGFloat?]
        /// The caption line under the run, styled with it.
        var caption: Int?
    }

    /// Every table, embed, display formula and attachment run, found once
    /// after each edit (tables by `tableBlocks`, the rest in one pass over the
    /// lines), with the block each line belongs to.
    struct BlockIndex {
        enum Block: Equatable { case table(Int), embed(Int), math(Int), attachments(Int) }

        var tables: [TableBlock] = []
        var embeds: [EmbedBlock] = []
        var math: [MathBlock] = []
        var attachments: [AttachmentRun] = []
        private var byLine: [Int: Block] = [:]

        init() {}

        init(document: MarkdownDocument, text: NSString) {
            tables = document.tableBlocks(in: text)
            for (n, b) in tables.enumerated() { for l in b.lines { byLine[l] = .table(n) } }
            let lines = document.lines
            var i = 0
            while i < lines.count {
                switch lines[i].style.block {
                case .codeFence:
                    guard let embed = CollectionEmbed.parse(document, fenceAt: i, in: text) else { i += 1; continue }
                    add(.embed(embeds.count), lines: i..<(embed.close + 1))
                    embeds.append(EmbedBlock(lines: i..<(embed.close + 1), range: lines[i].start..<lines[embed.close].end,
                                             collectionId: embed.collection, view: embed.view))
                    i = embed.close + 1
                case .mathLine:
                    add(.math(math.count), lines: i..<(i + 1))
                    math.append(MathBlock(lines: i..<(i + 1), range: lines[i].range, latex: lines[i].style.runs.first?.payload ?? ""))
                    i += 1
                case .mathFence:
                    var j = i + 1
                    while j < lines.count, case .math = lines[j].style.block { j += 1 }
                    let closed = j < lines.count && { if case .mathFence = lines[j].style.block { return true }; return false }()
                    let end = closed ? j + 1 : j
                    let latex = (i + 1..<j).map { text.substring(with: NSRange(location: lines[$0].start, length: lines[$0].length)) }.joined(separator: " ")
                    if closed, !latex.trimmingCharacters(in: .whitespaces).isEmpty {
                        add(.math(math.count), lines: i..<end)
                        math.append(MathBlock(lines: i..<end, range: lines[i].start..<lines[end - 1].end, latex: latex))
                    }
                    i = end
                case .image:
                    var j = i
                    var sources: [String] = []
                    var widths: [CGFloat?] = []
                    while j < lines.count, case .image = lines[j].style.block {
                        sources.append(lines[j].style.runs.first?.payload ?? "")
                        widths.append(lines[j].style.imageWidth.map { CGFloat($0) })
                        j += 1
                    }
                    add(.attachments(attachments.count), lines: i..<j)
                    let caption = j < lines.count && lines[j].style.isCaption ? j : nil
                    attachments.append(AttachmentRun(lines: i..<j, range: lines[i].start..<lines[j - 1].end, sources: sources,
                                                     widths: widths, caption: caption))
                    i = j
                default:
                    i += 1
                }
            }
        }

        private mutating func add(_ block: Block, lines: Range<Int>) {
            for l in lines { byLine[l] = block }
        }

        func block(ofLine i: Int) -> Block? { byLine[i] }

        func lines(of block: Block) -> Range<Int> {
            switch block {
            case .table(let n): tables[n].lines
            case .embed(let n): embeds[n].lines
            case .math(let n): math[n].lines
            // The caption restyles with its images (it centers under them); it shows as text.
            case .attachments(let n): attachments[n].lines.lowerBound..<((attachments[n].caption ?? (attachments[n].lines.upperBound - 1)) + 1)
            }
        }

        /// Whether a line belongs to a table or an embed (a view lies over it).
        func isOverlay(line i: Int) -> Bool {
            switch byLine[i] {
            case .table?, .embed?: true
            default: false
            }
        }
    }

    private var editVersion = 0
    private var indexVersion = -1
    private var index = BlockIndex()

    /// The block index, rebuilt once after the text changed.
    private var blocks: BlockIndex {
        if indexVersion != editVersion {
            index = BlockIndex(document: document, text: storage.string as NSString)
            indexVersion = editVersion
        }
        return index
    }

    // MARK: - A selection over blocks

    /// A selection that covers an image, a formula, a table or an embed shows on the block: its
    /// fragment tints what it draws (`BitLayoutFragment.drawBlockSelection`). Only the blocks the
    /// selection gained or lost are drawn again; nothing is restyled.
    private func updateBlockSelection(_ selection: NSRange?) {
        let new = selection.flatMap { $0.length > 0 ? $0 : nil }
        let old = layoutDelegate.selection
        guard old != new else { return }
        layoutDelegate.selection = new
        let index = blocks
        guard !index.tables.isEmpty || !index.embeds.isEmpty || !index.math.isEmpty || !index.attachments.isEmpty else { return }
        var starts = Set<Int>()
        for r in [old, new].compactMap({ $0 }) {
            let touched = r.location..<NSMaxRange(r)
            for b in index.tables where b.range.overlaps(touched) { starts.insert(b.lines.lowerBound) }
            for b in index.embeds where b.range.overlaps(touched) { starts.insert(b.lines.lowerBound) }
            for b in index.math where b.range.overlaps(touched) { starts.insert(b.lines.lowerBound) }
            for b in index.attachments where b.range.overlaps(touched) { starts.insert(b.lines.lowerBound) }
        }
        for i in starts where i < document.lines.count {
            let line = document.lines[i]
            _ = onRedraw?(line.start..<max(line.start + 1, line.end))
        }
    }

    // MARK: - Tables and embeds

    /// Every table in the document. A table never shows its pipes: it
    /// is always a table view, edited through the table UI.
    var tables: [TableBlock] { blocks.tables }
    var embeds: [EmbedBlock] { blocks.embeds }

    /// The height of the view over an embed, by the block's number (set by the text view,
    /// which owns the views).
    var embedHeight: ((Int) -> CGFloat)?

    // MARK: - A block's own geometry, read back from its styled line

    private var nextBlockID = 1

    /// The number of the table or embed whose first line starts at `location`, once it is
    /// styled. It is an attribute on that line, so it moves with the text: edits above the
    /// block don't change it, and a rewrite of the block's own text keeps it (new text takes
    /// the attributes of the first character it replaces).
    func blockID(at location: Int) -> Int? {
        guard location < storage.length else { return nil }
        return storage.attribute(.bitBlockID, at: location, effectiveRange: nil) as? Int
    }

    /// The block's number for styling: the one its line has, or a new one. A number another
    /// block styled earlier in the page already has is not taken twice (text put back by an
    /// undo can come with a neighbor's attributes).
    private func blockIDForStyling(at location: Int, taken: (Int) -> Bool) -> Int {
        if let id = blockID(at: location), !taken(id) { return id }
        nextBlockID += 1
        return nextBlockID
    }

    /// The height the line that starts at `location` reserves, as it is styled now (a table's,
    /// an embed's, an attachment run's, a formula's). The view over a block is as tall as its
    /// line by reading this: one number, not two that should agree.
    func reservedHeight(at location: Int) -> CGFloat? {
        guard location < storage.length,
              let style = storage.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle,
              style.minimumLineHeight > 0, style.minimumLineHeight == style.maximumLineHeight else { return nil }
        return style.minimumLineHeight
    }

    /// Whether an attachment run stays drawn while the caret is in it and its source shows:
    /// under its last source line, in room that line's fragment reserves. Then putting the
    /// caret on an image moves the page by one line, not by the image's height. (The Mac;
    /// the iPhone until it has been seen there.)
    var keepsRevealedBlocks = false

    /// An attachment run as it is drawn now: its record, the start of the line whose
    /// fragment draws it, and whether it is drawn under that line's text (its source shows)
    /// or over the line (its source is hidden). Nil when it isn't drawn.
    struct DrawnRun {
        var drawing: AttachmentDrawing
        var location: Int
        var below: Bool
    }

    func drawn(_ run: AttachmentRun) -> DrawnRun? {
        guard run.range.lowerBound < storage.length else { return nil }
        if let d = storage.attribute(.bitAttachments, at: run.range.lowerBound, effectiveRange: nil) as? AttachmentDrawing {
            return DrawnRun(drawing: d, location: run.range.lowerBound, below: false)
        }
        guard run.lines.upperBound - 1 < document.lines.count else { return nil }
        let last = document.lines[run.lines.upperBound - 1].start
        guard last < storage.length, let d = storage.attribute(.bitAttachmentsBelow, at: last, effectiveRange: nil) as? AttachmentDrawing else { return nil }
        return DrawnRun(drawing: d, location: last, below: true)
    }

    /// The run a revealed line keeps drawn under itself: the last source line of the run the caret is in.
    private func revealedBelow(line i: Int, selection: Range<Int>?) -> AttachmentDrawing? {
        guard keepsRevealedBlocks, case .attachments(let n)? = blocks.block(ofLine: i), revealedAttachments(selection) == .attachments(n) else { return nil }
        let run = blocks.attachments[n]
        guard i == run.lines.upperBound - 1 else { return nil }
        let layout = layout(of: run)
        requestDecodes(for: run, rects: layout.rects)
        return AttachmentDrawing(sources: run.sources, widths: run.widths, rects: layout.rects, height: layout.height)
    }

    private var lastShown: [Range<Int>] = []
    private var lastTableCount = 0

    private func nearTable(_ i: Int) -> Bool {
        for j in max(0, i - 1)...min(document.lines.count - 1, i + 1) {
            switch document.lines[j].style.block {
            case .tableRow, .tableDelimiter, .tableAttributes, .codeFence: return true
            default: continue
            }
        }
        return false
    }

    /// Lines still styled as part of a table view that no longer belong to one
    /// (an edit elsewhere split or broke the table): they must show again.
    private func staleTableLines() -> IndexSet {
        var stale = IndexSet()
        let index = blocks
        storage.enumerateAttribute(.bitTable, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard value != nil, range.length > 0 else { return }
            let r = document.lineIndices(touching: range.location..<NSMaxRange(range))
            for i in r where !index.isOverlay(line: i) { stale.insert(i) }
        }
        return stale
    }

    // MARK: - Where a caret may rest

    private var rulesVersion = -1
    private var rules: SelectionRules?

    /// Where a caret may rest and what a selection may cover, rebuilt once after the text changed.
    var selectionRules: SelectionRules {
        if rules == nil || rulesVersion != editVersion {
            rules = SelectionRules(document: document, text: storage.string as NSString)
            rulesVersion = editVersion
        }
        var made = rules!
        made.openedSpan = openSpan
        return made
    }

    /// The page link, date or web link whose source is open on purpose (Edit Link, or one being
    /// typed), as its whole range: it shows as text and the caret moves in it freely until it leaves.
    var openSpan: Range<Int>?
    /// `openSpan` as the lines were last styled with it.
    private var styledOpenSpan: Range<Int>?

    /// The caret is editing a block's source (a formula's LaTeX, a rule being typed): that
    /// block is text until the caret leaves it.
    var sourceOpen = false

    /// A finger or the mouse is dragging the caret or a handle: marks and sources keep the
    /// state they had until it lifts, so nothing under the finger changes size. Blocks a
    /// range covers still tint.
    var revealFrozen = false

    private func overlaysMoved() -> Bool {
        let index = blocks
        let now = index.tables.map(\.range) + index.embeds.map(\.range)
        defer { lastShown = now }
        return now != lastShown
    }

    /// The views' heights changed (rows arrived): restyle the blocks.
    func invalidateEmbeds() {
        guard !isComposing() else { embedsChanged = true; return }
        var lines = IndexSet()
        for b in embeds { lines.insert(integersIn: b.lines) }
        restyle(lines, selection: styledSelection)
    }

    // MARK: - Display math

    /// The block the caret is in shows its LaTeX (live preview).
    private func revealedMath(_ selection: Range<Int>?) -> BlockIndex.Block? {
        guard let sel = selection, sel.isEmpty else { return nil }
        return blocks.math.firstIndex { $0.range.lowerBound <= sel.lowerBound && sel.lowerBound <= $0.range.upperBound }.map { .math($0) }
    }

    private var displayMathSize: CGFloat { (theme.bodySize * 1.1).rounded() }

    // MARK: - Attachments

    /// The text column's width (set by the view); attachment blocks size to it.
    var containerWidth: CGFloat = PageWidth.standard.columnWidth {
        didSet {
            if abs(containerWidth - oldValue) > 0.5, !blocks.attachments.isEmpty { restyleAttachments() }
        }
    }

    /// The fragments' delegate, kept in step with `containerWidth` and the theme.
    let layoutDelegate: BitTextLayoutDelegate

    var attachmentRuns: [AttachmentRun] { blocks.attachments }

    var attachmentMaxHeight: CGFloat { EditorMetrics.attachmentMaxHeight(bodySize: theme.bodySize) }

    private func revealedAttachments(_ selection: Range<Int>?) -> BlockIndex.Block? {
        guard let sel = selection, sel.isEmpty else { return nil }
        return blocks.attachments.firstIndex { $0.range.lowerBound <= sel.lowerBound && sel.lowerBound <= $0.range.upperBound }.map { .attachments($0) }
    }

    private func restyleAttachments() {
        var lines = IndexSet()
        // Captions too: they center under their image, which sizes to the column.
        for (n, _) in blocks.attachments.enumerated() { lines.insert(integersIn: blocks.lines(of: .attachments(n))) }
        restyleOrDefer(lines)
    }

    /// Lays a run out for the column as it is now: where each attachment goes (its first
    /// line fragment's coordinates), and the run's height. Only styling calls this; what is
    /// on screen is read back with `drawn(_:)`.
    private func layout(of run: AttachmentRun) -> (rects: [CGRect], height: CGFloat) {
        AttachmentLayout.layout(run.sources.map { Attachments.describe($0) }, widths: run.widths, width: containerWidth, maxHeight: attachmentMaxHeight)
    }

    /// Each image decoded for the size it's drawn at (a gallery cell is small).
    private func requestDecodes(for run: AttachmentRun, rects: [CGRect]) {
        for (k, src) in run.sources.enumerated() where k < rects.count && Attachments.describe(src).kind == .image {
            Attachments.request(src, maxPixel: Attachments.pixels(forPoints: max(rects[k].width, rects[k].height)))
        }
    }

    /// The attachment under a point in the run's own coordinates (where its rects are), if any.
    func attachment(in drawing: AttachmentDrawing, at point: CGPoint) -> String? {
        drawing.rects.firstIndex { $0.contains(point) }.flatMap { $0 < drawing.sources.count ? drawing.sources[$0] : nil }
    }

    /// How far a caption line's image ends short of the column's right edge
    /// (a caption centers under its image; a gallery fills the column).
    private func captionTail(line i: Int) -> CGFloat {
        guard let run = blocks.attachments.first(where: { $0.caption == i }), run.sources.count == 1,
              keepsRevealedBlocks || revealedAttachments(styledSelection).map({ blocks.lines(of: $0).contains(i) }) != true,
              let r = layout(of: run).rects.first else { return 0 }
        return max(0, containerWidth - r.maxX)
    }

    // MARK: - How a line shows

    /// How line `i` shows when it belongs to a block that isn't shown as text.
    private func blockMode(line i: Int, selection: Range<Int>?) -> MarkdownStyler.BlockLineMode? {
        let index = blocks
        switch index.block(ofLine: i) {
        case .table(let n)?:
            let block = index.tables[n]
            guard i == block.lines.lowerBound else { return .overlayRest }
            return .overlay(height: theme.tableHeight(rows: block.table.rows.count), id: idForStyling(block.range.lowerBound, index))
        case .embed(let n)?:
            let block = index.embeds[n]
            guard i == block.lines.lowerBound else { return .overlayRest }
            let id = idForStyling(block.range.lowerBound, index)
            return .overlay(height: max(EditorMetrics.embedMinHeight, embedHeight?(id) ?? EditorMetrics.embedDefaultHeight), id: id)
        case .math(let n)?:
            guard revealedMath(selection) != .math(n) else { return nil }
            let b = index.math[n]
            guard i == b.lines.lowerBound else { return .collapsed }
            let size = displayMathSize
            return .math(MathDrawing(latex: b.latex, size: size), height: MathImages.blockHeight(b.latex, size: size))
        case .attachments(let n)?:
            guard revealedAttachments(selection) != .attachments(n) else { return nil }
            let run = index.attachments[n]
            guard i == run.lines.lowerBound else { return .collapsed }
            let layout = layout(of: run)
            requestDecodes(for: run, rects: layout.rects)
            return .attachments(AttachmentDrawing(sources: run.sources, widths: run.widths, rects: layout.rects, height: layout.height),
                                height: layout.height)
        case nil:
            return nil
        }
    }

    /// The number for the block at `location` while styling it: its own, unless a block
    /// before it in the page carries the same one.
    private func idForStyling(_ location: Int, _ index: BlockIndex) -> Int {
        blockIDForStyling(at: location) { id in
            (index.tables.map(\.range.lowerBound) + index.embeds.map(\.range.lowerBound)).contains { $0 < location && blockID(at: $0) == id }
        }
    }

    // MARK: - Clicks and taps

    /// What a click or tap on the text opens.
    enum Target: Equatable {
        case page(String)
        /// A heading link: the page and the heading's text as the link names it.
        case heading(page: String, heading: String)
        case date(String)
        /// A task's checkbox: toggle the task on this line.
        case task(line: Int)
        case attachment(String)
        /// An inline `#tag`: the tag, without `#`.
        case tag(String)
        /// A web link (`[text](https://…)`): its URL.
        case web(String)
        /// A heading's fold chevron: fold or unfold the heading on this line.
        case fold(line: Int)
    }

    /// The target on the character at `index`: a page link, a date chip, or
    /// a task's marker (its checkbox). Attachments are found by point
    /// (`attachment(in:at:)`).
    func target(at index: Int) -> Target? {
        guard index < storage.length, !document.lines.isEmpty else { return nil }
        if let link = storage.attribute(.bitLink, at: index, effectiveRange: nil) as? String, let target = PageLink.target(link) {
            return target.heading.map { .heading(page: target.id, heading: $0) } ?? .page(target.id)
        }
        if let date = storage.attribute(.bitDate, at: index, effectiveRange: nil) as? String { return .date(date) }
        if let url = storage.attribute(.bitURL, at: index, effectiveRange: nil) as? String { return .web(url) }
        let i = document.lineIndex(containing: index)
        let line = document.lines[i]
        if let tag = line.style.runs.first(where: { $0.style.contains(.tag) && $0.range.contains(index - line.start) })?.payload {
            return .tag(tag)
        }
        if let marker = line.style.markers.first(where: { if case .task = $0.kind { return true }; return false }),
           marker.range.contains(index - line.start) {
            return .task(line: i)
        }
        return nil
    }

    // MARK: - Prose (spelling)

    /// Whether line `i` can hold prose at all: a prose line that no table or
    /// embed covers (their text never shows).
    func isProseLine(_ i: Int) -> Bool {
        document.lines[i].style.block.isProse && !blocks.isOverlay(line: i)
    }

    /// Whether `range` (line-relative, on line `i`) is prose the user reads:
    /// not a hidden marker (the `|p:id` of a link, a link's or an image's destination), code,
    /// a date, a page link, a tag or math; and not something written for a machine in the
    /// middle of a sentence (`isMachineText`).
    func isProse(line i: Int, _ range: Range<Int>) -> Bool {
        let line = document.lines[i]
        let style = line.style
        if style.markers.contains(where: { $0.range.overlaps(range) }) { return false }
        if style.runs.contains(where: { !$0.style.isDisjoint(with: Self.notProse) && $0.range.overlaps(range) }) { return false }
        return !isMachineText(line: line, range)
    }

    private static let notProse = InlineStyle.notProse.union(.tag)

    /// Whether `range` of `line` is in text no dictionary has: a URL or an address (`https://…`,
    /// `www.…`, `blob:<hash>`, `mailto:…`, `name@host.com`), a word with a digit in it (`p0`,
    /// a hash), an HTML tag (`<div class="…">`) or an entity (`&nbsp;`).
    private func isMachineText(line: MarkdownDocument.Line, _ range: Range<Int>) -> Bool {
        let string = storage.string as NSString
        let lo = line.start, hi = min(line.end, string.length)
        guard !range.isEmpty, range.lowerBound >= 0, lo + range.upperBound <= hi else { return false }
        let from = lo + range.lowerBound, to = lo + range.upperBound
        func isSpace(_ c: unichar) -> Bool { c == 0x20 || c == 0x09 || c == 0xA0 || c == 0x3000 }
        // A digit in the word itself.
        for i in from..<to where (0x30...0x39).contains(string.character(at: i)) { return true }
        // The run of characters it stands in, between spaces.
        var a = from, b = to
        while a > lo, !isSpace(string.character(at: a - 1)) { a -= 1 }
        while b < hi, !isSpace(string.character(at: b)) { b += 1 }
        let token = string.substring(with: NSRange(location: a, length: b - a)).lowercased()
        if ["://", "www.", "blob:", "mailto:", "file:", "data:"].contains(where: token.contains) { return true }
        if let at = token.firstIndex(of: "@"), token[at...].contains("."), at != token.startIndex { return true }
        // Inside `<…>`: a tag, its name and its attributes.
        var open = from - 1
        while open >= lo, string.character(at: open) != 0x3C, string.character(at: open) != 0x3E { open -= 1 }
        if open >= lo, string.character(at: open) == 0x3C, open + 1 < hi {
            let next = string.character(at: open + 1)
            let startsTag = next == 0x2F || next == 0x21 || (0x41...0x5A).contains(next) || (0x61...0x7A).contains(next)
            var close = to
            while close < hi, string.character(at: close) != 0x3E, string.character(at: close) != 0x3C { close += 1 }
            if startsTag, close < hi, string.character(at: close) == 0x3E { return true }
        }
        // `&name;`
        if from > lo, string.character(at: from - 1) == 0x26, to < hi, string.character(at: to) == 0x3B { return true }
        return false
    }

    /// The same for a range in the text (a system spelling result).
    func isProse(_ r: NSRange) -> Bool {
        guard r.location != NSNotFound, NSMaxRange(r) <= document.utf16Count, !document.lines.isEmpty else { return true }
        let i = document.lineIndex(containing: r.location)
        let start = document.lines[i].start
        return isProseLine(i) && isProse(line: i, (r.location - start)..<(NSMaxRange(r) - start))
    }

    /// bit's Korean issues on line `i` (its `text`; line-relative ranges)
    /// that fall on prose, minus learned and ignored words.
    func koreanIssues(line i: Int, text: String, accepted: (String) -> Bool) -> [KoreanCheck.Issue] {
        guard isProseLine(i) else { return [] }
        return KoreanCheck.check(text, accepted: accepted).filter { isProse(line: i, $0.range) }
    }

    // MARK: - Images and formulas arriving

    /// An image arrived (decoded, or its file landed): the lines that show it draw again. If
    /// its skeleton was on screen, it fades in over it (0.2 s), in place. The fade's progress
    /// is read off the clock (`Attachments.fadeFraction`), and this only asks for the frames.
    private func observeAttachments() {
        attachmentObserver = NotificationCenter.default.addObserver(forName: Attachments.didLoad, object: nil, queue: .main) { [weak self] note in
            let src = note.userInfo?["src"] as? String
            MainActor.assumeIsolated {
                guard let self, let src else { return }
                _ = Attachments.beginFade(src)
                if MarkerFade.reduceMotion { Attachments.endFade(src) }
                self.refresh(source: src)
                // Fading (begun here, or by another editor that shows the same image): draw until it's done.
                guard Attachments.isFading(src), self.shows(src) else { return }
                let fade = MarkerFade(duration: Attachments.fadeDuration + 0.02) { [weak self] fraction in
                    guard let self else { return false }
                    self.refresh(source: src)
                    if fraction >= 1 { self.imageFades[src] = nil }
                    return true
                }
                self.imageFades[src]?.cancel()
                self.imageFades[src] = fade
                fade.start()
            }
        }
    }
    private var attachmentObserver: NSObjectProtocol?
    private var imageFades: [String: MarkerFade] = [:]

    private func shows(_ src: String) -> Bool { blocks.attachments.contains { $0.sources.contains(src) } }

    /// A formula was rendered: restyle the lines that show it.
    private func observeMath() {
        mathObserver = NotificationCenter.default.addObserver(forName: MathImages.didRender, object: nil, queue: .main) { [weak self] note in
            let latex = note.userInfo?["latex"] as? String
            MainActor.assumeIsolated {
                guard let self, let latex else { return }
                guard !self.isComposing() else { self.arrivedFormulas.insert(latex); return }
                for r in self.lines(showing: latex).rangeView { self.restyle(lines: r, selection: self.styledSelection) }
            }
        }
    }
    private var mathObserver: NSObjectProtocol?

    /// Midnight: a date chip reads in words that follow today ("Tomorrow"), so the lines with a date restyle.
    private func observeDay() {
        dayObserver = NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isComposing() else { return }
                var lines = IndexSet()
                for (i, line) in self.document.lines.enumerated() where line.style.runs.contains(where: { $0.style.contains(.date) }) { lines.insert(i) }
                self.restyle(lines, selection: self.styledSelection)
            }
        }
    }
    private var dayObserver: NSObjectProtocol?

    /// The runs that show `src` draw again. A run whose size didn't change (a decode, a fade
    /// step) is only drawn again; one whose size did (a file that landed has its real shape
    /// now), or a view that can't redraw a fragment, is restyled, which lays it out again.
    private func refresh(source src: String) {
        for b in blocks.attachments where b.sources.contains(src) {
            // Not drawn (it shows as its source, and this editor doesn't keep it under that): nothing to do.
            guard let drawn = drawn(b) else { continue }
            let layout = layout(of: b)
            requestDecodes(for: b, rects: layout.rects)
            // The same shape as it is drawn with: only the pixels changed.
            let same = drawn.drawing.rects == layout.rects && abs(drawn.drawing.height - layout.height) < 0.5
            if same, onRedraw?(drawn.location..<max(drawn.location + 1, b.range.upperBound)) == true { continue }
            // A restyle waits for the commit while composing (a redraw doesn't need to).
            guard !isComposing() else { arrivedSources.insert(src); continue }
            // The caption under it stays as styled unless the shape changed (it centers under the image).
            let lines = same ? b.lines : blocks.lines(of: .attachments(blocks.attachments.firstIndex(of: b) ?? 0))
            restyle(lines: lines, selection: styledSelection)
        }
    }

    private func lines(showing latex: String) -> IndexSet {
        var lines = IndexSet()
        for b in blocks.math where b.latex == latex { lines.insert(integersIn: b.lines) }
        for (n, line) in document.lines.enumerated() where line.style.runs.contains(where: { $0.style.contains(.math) && $0.payload == latex }) {
            lines.insert(n)
        }
        return lines
    }

    /// The lines of what arrived while composing (their restyle waited).
    private func takeArrivals() -> IndexSet {
        guard !arrivedSources.isEmpty || !arrivedFormulas.isEmpty || embedsChanged || !deferredLines.isEmpty else { return [] }
        var lines = deferredLines.filteredIndexSet { $0 < document.lines.count }
        deferredLines = []
        for b in blocks.attachments where !arrivedSources.isDisjoint(with: b.sources) { lines.insert(integersIn: b.lines) }
        for latex in arrivedFormulas { lines.formUnion(self.lines(showing: latex)) }
        if embedsChanged { for b in blocks.embeds { lines.insert(integersIn: b.lines) } }
        arrivedSources = []
        arrivedFormulas = []
        embedsChanged = false
        return lines
    }

    // MARK: - Internals

    private func clamp(_ r: Range<Int>) -> Range<Int> {
        let n = storage.length
        return min(r.lowerBound, n)..<min(r.upperBound, n)
    }

    private func revealedMarkers(for sel: Range<Int>?) -> [Range<Int>: MarkerKind] {
        guard let sel, !document.lines.isEmpty else { return [:] }
        var result: [Range<Int>: MarkerKind] = [:]
        for i in document.lineIndices(touching: clamp(sel)) {
            for m in document.absoluteMarkers(ofLine: i) where m.kind != .linkTarget && (m.kind != .heading || theme.hangsHeadingMarkers)
                && m.isRevealed(by: sel, opened: openSpan) {
                result[m.range] = m.kind
            }
        }
        return result
    }

    private func restyle(lines: Range<Int>, selection: Range<Int>?) {
        restyle(IndexSet(integersIn: lines), selection: selection)
    }

    /// Restyles these lines in one editing transaction: TextKit lays out once for all of
    /// them, not once per run of lines.
    private func restyle(_ lines: IndexSet, selection: Range<Int>?) {
        guard !lines.isEmpty else { return }
        if isComposing() { stats.restylesWhileComposing += 1 }   // must stay 0
        var touchedOverlay = false
        let index = blocks
        layoutDelegate.hasRunBelow = keepsRevealedBlocks && revealedAttachments(selection) != nil
        storage.beginEditing()
        for i in lines where i < document.lines.count {
            if index.isOverlay(line: i) { touchedOverlay = true }
            let line = document.lines[i]
            // A quote's bars join those of the lines around it.
            let quoted = line.style.quoteDepth > 0
            styler.apply(line: line, to: storage, selection: selection, opened: openSpan, mode: blockMode(line: i, selection: selection),
                         captionTail: line.style.isCaption ? captionTail(line: i) : 0, below: revealedBelow(line: i, selection: selection),
                         quoteBefore: quoted && i > 0 ? document.lines[i - 1].style.quoteDepth : 0,
                         quoteAfter: quoted && i + 1 < document.lines.count ? document.lines[i + 1].style.quoteDepth : 0)
        }
        storage.endEditing()
        if touchedOverlay || overlaysMoved() { onOverlaysChanged?() }
        stats.restyles += 1
        stats.restyledLines += lines.count
        if let first = lines.first, let last = lines.last, first < document.lines.count {
            // And the line after them: TextKit drops the layout of the paragraph that follows an edited one too.
            let through = min(last + 1, document.lines.count - 1)
            onLayoutInvalidated?(document.lines[first].start..<document.lines[through].fullEnd)
        }
    }

    // MARK: - Marker fade

    /// The text layout manager the fade's rendering attributes go on (set by the view).
    weak var textLayoutManager: NSTextLayoutManager?
    /// The markers fading in now (absolute ranges); empty when none is.
    private var fadingMarkers: [NSRange] = []

    /// Revealed markers fade in at draw time: each step sets a rendering attribute (a display-only
    /// color that never touches storage, so nothing is laid out again) and has their fragments drawn
    /// again. It doesn't touch the text, so it runs on while composing.
    private func startFade(_ markers: [Range<Int>: MarkerKind]) {
        stats.fades += 1
        fadingMarkers = markers.keys.filter { !$0.isEmpty && $0.upperBound <= storage.length }
            .map { NSRange(location: $0.lowerBound, length: $0.count) }
        guard !fadingMarkers.isEmpty else { return }
        let fade = MarkerFade(duration: 0.12) { [weak self] fraction in
            guard let self else { return false }
            self.applyFade(fraction: fraction)
            return true
        }
        self.fade = fade
        fade.start()
    }

    private func applyFade(fraction: CGFloat) {
        guard let tlm = textLayoutManager, let cm = tlm.textContentManager else { return }
        let done = fraction >= 1
        layoutDelegate.markerFade = done ? nil : BitTextLayoutDelegate.MarkerFadeState(ranges: fadingMarkers, fraction: fraction)
        let color = PlatformColor.bitTertiary(fraction: fraction)
        for r in fadingMarkers where NSMaxRange(r) <= storage.length {
            guard let a = cm.location(cm.documentRange.location, offsetBy: r.location),
                  let range = NSTextRange(location: a, end: cm.location(a, offsetBy: r.length)) else { continue }
            if done {
                tlm.removeRenderingAttribute(.foregroundColor, for: range)
            } else {
                tlm.addRenderingAttribute(.foregroundColor, value: color, for: range)
            }
            _ = onRedraw?(r.location..<NSMaxRange(r))
        }
        if done { fadingMarkers = [] }
    }

    /// Ends a fade where it is: the markers draw at their own color.
    private func stopFade() {
        fade?.cancel()
        fade = nil
        guard !fadingMarkers.isEmpty else { return }
        fadingMarkers = []
        layoutDelegate.markerFade = nil
        if let tlm = textLayoutManager { tlm.removeRenderingAttribute(.foregroundColor, for: tlm.documentRange) }
    }

    fileprivate func storageDidEdit(editedRange: NSRange, delta: Int) {
        let t0 = CACurrentMediaTime()
        layoutDelegate.activeLink = nil   // its range is of the text as it was
        layoutDelegate.selection = nil
        editVersion += 1
        if fade != nil || !fadingMarkers.isEmpty {
            // Not inside the storage's own processing: right after it.
            fade?.cancel()
            DispatchQueue.main.async { [weak self] in self?.stopFade() }
        }
        let newRange = editedRange.location..<(editedRange.location + editedRange.length)
        let oldRange = newRange.lowerBound..<(newRange.upperBound - delta)
        let linesBefore = document.lines.count
        let listStart = pendingEdit == nil ? TypingRules.listStart(document: document, at: oldRange.lowerBound) : pendingEdit?.previousStart
        let changed = document.applyEdit(replacing: oldRange, newLength: editedRange.length,
                                         in: storage.string as NSString)
        stats.lastParseMs = (CACurrentMediaTime() - t0) * 1000

        // Keep the dirty range in new-text coordinates.
        var d = newRange
        if let old = dirty {
            let shift: (Int) -> Int = { $0 >= oldRange.upperBound ? $0 + delta : min($0, newRange.upperBound) }
            d = min(shift(old.lowerBound), d.lowerBound)..<max(shift(old.upperBound), d.upperBound)
        }
        if !changed.isEmpty {
            let lastLine = document.lines[min(changed.upperBound, document.lines.count) - 1]
            d = min(d.lowerBound, document.lines[changed.lowerBound].start)..<max(d.upperBound, lastLine.end)
        }
        dirty = d
        var edit = PendingEdit(range: newRange, lineDelta: document.lines.count - linesBefore, previousStart: listStart)
        if let old = pendingEdit {
            let shift: (Int) -> Int = { $0 >= oldRange.upperBound ? $0 + delta : min($0, newRange.upperBound) }
            edit.range = min(shift(old.range.lowerBound), newRange.lowerBound)..<max(shift(old.range.upperBound), newRange.upperBound)
            edit.lineDelta += old.lineDelta
        }
        pendingEdit = edit
        styler.spelling?.textChanged(old: oldRange, new: newRange, delta: delta, lines: d)
        if let s = styledSelection {
            // The styled selection is in old coordinates; shift it so flush() compares like with like.
            let shift: (Int) -> Int = { $0 >= oldRange.upperBound ? $0 + delta : min($0, newRange.lowerBound) }
            styledSelection = shift(s.lowerBound)..<max(shift(s.lowerBound), shift(s.upperBound))
        }
        revealed = [:]
        // Folds move with their headings, before the layout this edit causes.
        if !folds.isEmpty, let changed = folds.textChanged(oldRange: oldRange, delta: delta, document, storage.string as NSString) {
            DispatchQueue.main.async { [weak self] in self?.onFoldsChanged?(changed) }
        }
    }
}

extension EditorEngine: NSTextStorageDelegate {
    nonisolated public func textStorage(_ textStorage: NSTextStorage,
                                        didProcessEditing editedMask: TextStorageEditActions,
                                        range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        MainActor.assumeIsolated {
            storageDidEdit(editedRange: editedRange, delta: delta)
        }
    }
}

/// A tiny frame-paced animation driver for the marker fade (ease-out).
final class MarkerFade {
    private let duration: CFTimeInterval
    private let step: (CGFloat) -> Bool
    private var timer: Timer?
    private var startTime: CFTimeInterval = 0

    static var reduceMotion: Bool {
        #if os(macOS)
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #else
        UIAccessibility.isReduceMotionEnabled
        #endif
    }

    init(duration: CFTimeInterval, step: @escaping (CGFloat) -> Bool) {
        self.duration = duration
        self.step = step
    }

    func start() {
        startTime = CACurrentMediaTime()
        guard step(0) else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
    }

    isolated deinit { timer?.invalidate() }

    private func tick() {
        let t = min(1, (CACurrentMediaTime() - startTime) / duration)
        let eased = CGFloat(1 - (1 - t) * (1 - t))
        if !step(t >= 1 ? 1 : eased) || t >= 1 { cancel() }
    }
}
