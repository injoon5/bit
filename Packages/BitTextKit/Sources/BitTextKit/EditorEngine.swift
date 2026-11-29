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
/// - Markers that a caret move reveals fade in over 120 ms (§16.2). Typing
///   never fades (it would flicker), and nothing fades with Reduce Motion.
public final class EditorEngine: NSObject {

    public let storage: NSTextStorage
    public let styler: MarkdownStyler
    public private(set) var document: MarkdownDocument

    /// Asked before every restyle. The view answers whether IME composition is active.
    public var isComposing: () -> Bool = { false }
    /// Called after the whole text was restyled (load, theme change): layout
    /// must start over, so the view restarts its full layout.
    public var onFullRestyle: (() -> Void)?
    /// Called after a restyle that touched a table (the view moves its table views).
    public var onTablesChanged: (() -> Void)?

    /// Counters for the M0/M1 measurements.
    public struct Stats: Sendable {
        public var restyles = 0
        public var restyledLines = 0
        public var restylesWhileComposing = 0
        public var deferredWhileComposing = 0
        public var lastFullStyleMs: Double = 0
        public var lastParseMs: Double = 0
        public var fades = 0
    }
    public private(set) var stats = Stats()

    private var dirty: Range<Int>? = nil
    /// Text changed since the last spelling pass (new-text coordinates).
    public private(set) var spellDirty: Range<Int>? = nil
    private var styledSelection: Range<Int>? = nil
    /// Markers revealed by the last flush (absolute ranges), to fade in only new ones.
    private var revealed: [Range<Int>: MarkerKind] = [:]
    private var fade: MarkerFade?

    public init(storage: NSTextStorage, theme: EditorTheme) {
        self.storage = storage
        self.styler = MarkdownStyler(theme: theme)
        self.document = MarkdownDocument(text: storage.string as NSString)
        super.init()
        storage.delegate = self
        observeMath()
        observeAttachments()
    }

    public var theme: EditorTheme {
        get { styler.theme }
        set {
            guard newValue != styler.theme else { return }
            styler.theme = newValue
            restyleAll(selection: styledSelection)
        }
    }

    /// Replaces the whole text and styles it.
    public func load(_ text: String) {
        fade?.cancel()
        revealed = [:]
        storage.beginEditing()
        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: text)
        storage.endEditing()
        spellDirty = 0..<storage.length
        restyleAll(selection: nil)
    }

    /// Takes up to `maxLines` lines of text that changed since the last
    /// spelling pass; the rest stays for the next one.
    public func takeSpellDirtyLines(maxLines: Int) -> Range<Int>? {
        guard let d = spellDirty, !document.lines.isEmpty else { return nil }
        let r = document.lineIndices(touching: clamp(d))
        let end = min(r.upperBound + 1, r.lowerBound + maxLines)
        if end <= r.upperBound {
            spellDirty = document.lines[end].start..<min(d.upperBound, storage.length)
        } else {
            spellDirty = nil
        }
        return r.lowerBound..<end
    }

    /// Restyles lines whose look changed without a text change (spelling marks).
    public func restyleLines(_ indices: [Int]) {
        guard !indices.isEmpty, !isComposing() else { return }
        for i in indices { restyle(lines: i..<(i + 1), selection: styledSelection) }
    }

    public func restyleAll(selection: Range<Int>?) {
        let t0 = CACurrentMediaTime()
        fade?.cancel()
        dirty = nil
        styledSelection = selection
        restyle(lines: 0..<document.lines.count, selection: selection)
        stats.lastFullStyleMs = (CACurrentMediaTime() - t0) * 1000
        onFullRestyle?()
    }

    // MARK: - Called by the text view

    /// Applies pending styles and marker reveals. Call after text and selection changes.
    /// Pass `nil` when the view is not editing: then every marker stays hidden.
    public func flush(selection: NSRange?) {
        guard !isComposing() else {
            stats.deferredWhileComposing += 1
            return
        }
        // Markers reveal around a caret only. A range selection keeps the page
        // rendered; revealing every marker in it turned the page into raw markdown.
        let sel = selection.flatMap { $0.length == 0 ? $0.location..<$0.location : nil }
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
        dirty = nil
        // A table restyles as a whole: its first line's height depends on its rows,
        // and the caret entering or leaving it switches it between view and pipes.
        let oldReveal = revealedTable(styledSelection)
        let previousSelection = styledSelection
        styledSelection = sel
        if oldReveal != revealedTable(sel) {
            for n in [oldReveal, revealedTable(sel)].compactMap({ $0 }) where n < tables.count {
                lines.insert(integersIn: tables[n].lines)
            }
        }
        expandToTables(&lines)
        // Display math restyles as a whole; the caret entering or leaving shows or hides its source.
        _ = mathBlocks
        for i in lines { if let n = mathByLine[i] { lines.insert(integersIn: mathCache[n].lines) } }
        _ = attachmentBlocks
        for i in lines { if let n = attachmentByLine[i] { lines.insert(integersIn: attachmentCache[n].lines) } }
        let oldAtt = revealedAttachment(previousSelection), newAtt = revealedAttachment(sel)
        if oldAtt != newAtt {
            for n in [oldAtt, newAtt].compactMap({ $0 }) where n < attachmentCache.count { lines.insert(integersIn: attachmentCache[n].lines) }
        }
        let oldMath = revealedMath(previousSelection), newMath = revealedMath(sel)
        if oldMath != newMath {
            for n in [oldMath, newMath].compactMap({ $0 }) where n < mathCache.count { lines.insert(integersIn: mathCache[n].lines) }
        }
        if textChanged, tables.count != lastTableCount || lines.contains(where: { nearTable($0) }) {
            lines.formUnion(staleTableLines())
        }
        lastTableCount = tables.count
        guard !lines.isEmpty else { return }
        fade?.cancel()
        for range in lines.rangeView {
            restyle(lines: range, selection: sel)
        }
        let now = revealedMarkers(for: sel)
        if !textChanged && !MarkerFade.reduceMotion {
            let fresh = now.filter { revealed[$0.key] == nil }
            if !fresh.isEmpty { startFade(fresh) }
        }
        revealed = now
    }

    /// Attributes for text typed at `caret` (also used for marked text).
    public func typingAttributes(at caret: Int) -> [NSAttributedString.Key: Any] {
        styler.typingAttributes(in: document, caret: min(caret, storage.length), storage: storage)
    }

    /// A caret on an empty line sits in a deliberately short blank line (60%
    /// of a line, so blank lines don't open big gaps). The caret there should
    /// still be a full body line tall: this is that height, or nil when the
    /// caret's line has text (M2-30).
    public func emptyLineCaretHeight(at caret: Int) -> CGFloat? {
        guard !document.lines.isEmpty, caret <= storage.length else { return nil }
        let line = document.lines[document.lineIndex(containing: caret)]
        guard case .blank = line.style.block else { return nil }
        return theme.lineHeight(for: .paragraph, isTitle: false)
    }

    /// `[[query` or `@query` right before `caret`, for completion.
    public func completionTrigger(caret: Int) -> CompletionTrigger? {
        EditCommands.completionTrigger(text: storage.string as NSString, document: document, caret: caret)
    }

    // MARK: - Properties grid (Q-E, M4)

    /// The height of the properties grid under the title (0 = none). The
    /// title's paragraph spacing makes the room; the view lays the grid over it.
    public var titleAccessoryHeight: CGFloat {
        get { styler.titleGap }
        set {
            guard abs(newValue - styler.titleGap) > 0.5 else { return }
            styler.titleGap = newValue
            guard !document.lines.isEmpty else { return }
            restyle(lines: 0..<1, selection: styledSelection)
            onTablesChanged?()
        }
    }

    // MARK: - Tables (D8)

    private var tableVersion = -1
    private var editVersion = 0
    private var tableCache: [TableBlock] = []
    private var tableByLine: [Int: Int] = [:]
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
        storage.enumerateAttribute(.bitTable, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard value != nil, range.length > 0 else { return }
            let r = document.lineIndices(touching: range.location..<NSMaxRange(range))
            for i in r where tableByLine[i] == nil && embedByLine[i] == nil { stale.insert(i) }
        }
        return stale
    }

    /// Every table in the document (cached until the text changes).
    public var tables: [TableBlock] {
        if tableVersion != editVersion {
            tableCache = document.tableBlocks(in: storage.string as NSString)
            tableByLine = [:]
            for (n, b) in tableCache.enumerated() { for l in b.lines { tableByLine[l] = n } }
            tableVersion = editVersion
        }
        return tableCache
    }

    /// A table never shows its pipes (your call, M3): it is always a table,
    /// edited through the table UI. Kept as a hook in case that changes.
    private func revealedTable(_ selection: Range<Int>?) -> Int? { nil }

    public enum TableSnap: Equatable {
        /// Put the caret here instead.
        case move(Int)
        /// The table ends the page: add a line after it for the caret.
        case appendLine
    }

    /// A caret that landed inside a table's (hidden) text moves past it, in
    /// the direction it was going, so typing never goes into the pipes.
    public func tableSnap(from old: Int, to new: Int) -> TableSnap? {
        let blocks = tables.map(\.range) + embeds.map(\.range)
        guard let t = blocks.first(where: { $0.lowerBound <= new && new <= $0.upperBound }) else { return nil }
        if new < old { return .move(max(0, t.lowerBound - 1)) }      // going up / left: the line before
        return t.upperBound < storage.length ? .move(t.upperBound + 1) : .appendLine
    }

    /// Whether `caret` sits right after a table (start of the next line) or
    /// right before one (end of the previous line): deleting the newline there
    /// would merge text into the table.
    public func isTableEdge(_ caret: Int, deletingForward: Bool) -> Bool {
        (tables.map(\.range) + embeds.map(\.range)).contains { deletingForward ? $0.lowerBound == caret + 1 : $0.upperBound + 1 == caret }
    }

    /// Tables showing as views (not revealed), in document order.
    public var shownTables: [TableBlock] {
        let r = revealedTable(styledSelection)
        return tables.enumerated().filter { $0.offset != r }.map(\.element)
    }

    private func isTableLine(_ i: Int) -> Bool { _ = tables; _ = embeds; return tableByLine[i] != nil || embedByLine[i] != nil }

    private func tableMode(line i: Int, selection: Range<Int>?) -> MarkdownStyler.TableLineMode? {
        _ = tables
        _ = embeds
        if let n = embedByLine[i] {
            let block = embedCache[n]
            return i == block.lines.lowerBound ? .first(height: max(40, embedHeight?(block) ?? 120)) : .collapsed
        }
        guard let n = tableByLine[i], n != revealedTable(selection) else { return nil }
        let block = tableCache[n]
        return i == block.lines.lowerBound ? .first(height: theme.tableHeight(rows: block.table.rows.count)) : .collapsed
    }

    private func tablesShownChanged() -> Bool {
        let now = shownTables.map(\.range) + embeds.map(\.range)
        defer { lastShown = now }
        return now != lastShown
    }

    /// Lines of every table touching `lines`, so a table restyles as a whole.
    private func expandToTables(_ lines: inout IndexSet) {
        _ = tables
        _ = embeds
        for i in lines {
            if let n = tableByLine[i] { lines.insert(integersIn: tableCache[n].lines) }
            if let n = embedByLine[i] { lines.insert(integersIn: embedCache[n].lines) }
        }
    }

    // MARK: - Collection views in the text (M4)

    /// A ` ```bit-view collection=p:<id> view=<kind or id> ``` ` block: shown
    /// as the collection's view over the space its first line reserves, like
    /// a table (the caret skips it; its text never shows).
    public struct EmbedBlock: Equatable {
        public var lines: Range<Int>
        public var range: Range<Int>
        public var collectionId: String
        public var view: String?
    }

    /// The view's height for a block (set by the text view, which owns the views).
    public var embedHeight: ((EmbedBlock) -> CGFloat)?
    private var embedVersion = -1
    private var embedCache: [EmbedBlock] = []
    private var embedByLine: [Int: Int] = [:]

    public var embeds: [EmbedBlock] {
        if embedVersion != editVersion {
            embedCache = []
            embedByLine = [:]
            let text = storage.string as NSString
            let lines = document.lines
            var i = 0
            while i < lines.count {
                defer { i += 1 }
                guard case .codeFence = lines[i].style.block else { continue }
                let open = text.substring(with: NSRange(location: lines[i].start, length: lines[i].end - lines[i].start)).trimmingCharacters(in: .whitespaces)
                guard open.hasPrefix("```bit-view") else { continue }
                guard let close = (i + 1..<min(lines.count, i + 4)).first(where: { if case .codeFence = lines[$0].style.block { return true }; return false }) else { continue }
                var id: String?, view: String?
                for part in open.dropFirst(11).split(separator: " ") {
                    let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
                    guard kv.count == 2 else { continue }
                    if kv[0] == "collection" { id = kv[1].hasPrefix("p:") ? String(kv[1].dropFirst(2)) : kv[1] }
                    if kv[0] == "view" { view = kv[1] }
                }
                guard let id else { continue }
                let block = EmbedBlock(lines: i..<(close + 1), range: lines[i].start..<lines[close].end, collectionId: id, view: view)
                for l in block.lines { embedByLine[l] = embedCache.count }
                embedCache.append(block)
                i = close
            }
            embedVersion = editVersion
        }
        return embedCache
    }

    /// The views' heights changed (rows arrived): restyle the blocks.
    public func invalidateEmbeds() {
        let lines = embeds.flatMap { Array($0.lines) }
        guard !lines.isEmpty, !isComposing() else { return }
        restyle(lines: lines.min()!..<(lines.max()! + 1), selection: styledSelection)
    }

    // MARK: - Display math (M3)

    public struct MathBlock: Equatable {
        public var lines: Range<Int>
        public var range: Range<Int>
        public var latex: String
    }

    private var mathVersion = -1
    private var mathCache: [MathBlock] = []
    private var mathByLine: [Int: Int] = [:]
    private var mathObserver: NSObjectProtocol?

    /// `$$` … `$$` blocks and one-line `$$x$$`, cached until the text changes.
    public var mathBlocks: [MathBlock] {
        if mathVersion != editVersion {
            mathCache = []
            let text = storage.string as NSString
            var i = 0
            let lines = document.lines
            while i < lines.count {
                switch lines[i].style.block {
                case .mathLine:
                    mathCache.append(MathBlock(lines: i..<(i + 1), range: lines[i].start..<lines[i].end,
                                               latex: lines[i].style.runs.first?.payload ?? ""))
                    i += 1
                case .mathFence:
                    var j = i + 1
                    while j < lines.count, case .math = lines[j].style.block { j += 1 }
                    let closed = j < lines.count && { if case .mathFence = lines[j].style.block { return true }; return false }()
                    let end = closed ? j + 1 : j
                    let latex = (i + 1..<j).map { text.substring(with: NSRange(location: lines[$0].start, length: lines[$0].length)) }.joined(separator: " ")
                    if closed, !latex.trimmingCharacters(in: .whitespaces).isEmpty {
                        mathCache.append(MathBlock(lines: i..<end, range: lines[i].start..<lines[end - 1].end, latex: latex))
                    }
                    i = end
                default:
                    i += 1
                }
            }
            mathByLine = [:]
            for (n, b) in mathCache.enumerated() { for l in b.lines { mathByLine[l] = n } }
            mathVersion = editVersion
        }
        return mathCache
    }

    /// The block the caret is in shows its LaTeX (live preview).
    private func revealedMath(_ selection: Range<Int>?) -> Int? {
        guard let sel = selection, sel.isEmpty else { return nil }
        return mathBlocks.firstIndex { $0.range.lowerBound <= sel.lowerBound && sel.lowerBound <= $0.range.upperBound }
    }

    // MARK: - Attachments (M3)

    /// The text column's width (set by the view); attachment blocks size to it.
    public var containerWidth: CGFloat = 680 {
        didSet { if abs(containerWidth - oldValue) > 0.5, !attachmentBlocks.isEmpty { restyleAttachments() } }
    }

    private var attachmentVersion = -1
    private var attachmentCache: [MathBlock] = []
    private var attachmentByLine: [Int: Int] = [:]

    /// Runs of attachment lines (`latex` unused; `sources` in order).
    public var attachmentBlocks: [(lines: Range<Int>, range: Range<Int>, sources: [String])] {
        if attachmentVersion != editVersion {
            attachmentCache = []
            var i = 0
            let lines = document.lines
            while i < lines.count {
                guard case .image = lines[i].style.block else { i += 1; continue }
                var j = i
                var sources: [String] = []
                while j < lines.count, case .image = lines[j].style.block {
                    sources.append(lines[j].style.runs.first?.payload ?? "")
                    j += 1
                }
                attachmentCache.append(MathBlock(lines: i..<j, range: lines[i].start..<lines[j - 1].end, latex: sources.joined(separator: "\u{1}")))
                i = j
            }
            attachmentByLine = [:]
            for (n, b) in attachmentCache.enumerated() { for l in b.lines { attachmentByLine[l] = n } }
            attachmentVersion = editVersion
        }
        return attachmentCache.map { ($0.lines, $0.range, $0.latex.components(separatedBy: "\u{1}")) }
    }

    /// The tallest a single image may be.
    public var attachmentMaxHeight: CGFloat { (theme.bodySize * 26).rounded() }

    private func revealedAttachment(_ selection: Range<Int>?) -> Int? {
        guard let sel = selection, sel.isEmpty else { return nil }
        return attachmentBlocks.firstIndex { $0.range.lowerBound <= sel.lowerBound && sel.lowerBound <= $0.range.upperBound }
    }

    private func attachmentMode(line i: Int, selection: Range<Int>?) -> MarkdownStyler.MathLineMode? {
        _ = attachmentBlocks
        guard let n = attachmentByLine[i], n != revealedAttachment(selection) else { return nil }
        let b = attachmentCache[n]
        guard i == b.lines.lowerBound else { return .collapsed }
        let sources = b.latex.components(separatedBy: "\u{1}")
        let infos = sources.map { Attachments.describe($0) }
        let layout = AttachmentLayout.layout(infos, width: containerWidth, maxHeight: attachmentMaxHeight)
        // Each image decoded for the size it's drawn at (a gallery cell is small).
        for (k, (src, info)) in zip(sources, infos).enumerated() where info.kind == .image {
            let r = layout.rects[k]
            Attachments.request(src, maxPixel: Attachments.pixels(forPoints: max(r.width, r.height)))
        }
        let height = layout.height
        return .attachments(sources: sources, height: height)
    }

    /// Thumbnails are decoded at this long side (pixels): sharp on a 3× screen at column width.
    nonisolated public static let thumbnailPixels: CGFloat = 2400

    private func restyleAttachments() {
        var lines = IndexSet()
        for b in attachmentBlocks { lines.insert(integersIn: b.lines) }
        for r in lines.rangeView { restyle(lines: r, selection: styledSelection) }
    }

    /// The attachment under a point in the first line's fragment coordinates, if any.
    public func attachment(atBlockStartingAt location: Int, point: CGPoint) -> String? {
        guard let b = attachmentBlocks.first(where: { $0.range.lowerBound == location }) else { return nil }
        let infos = b.sources.map { Attachments.describe($0) }
        let rects = AttachmentLayout.layout(infos, width: containerWidth, maxHeight: attachmentMaxHeight).rects
        return rects.firstIndex { $0.contains(point) }.map { b.sources[$0] }
    }

    private func mathMode(line i: Int, selection: Range<Int>?) -> MarkdownStyler.MathLineMode? {
        if let a = attachmentMode(line: i, selection: selection) { return a }
        _ = mathBlocks
        guard let n = mathByLine[i], n != revealedMath(selection) else { return nil }
        let b = mathCache[n]
        guard i == b.lines.lowerBound else { return .collapsed }
        return .first(latex: b.latex, height: MathImages.blockHeight(b.latex, size: (theme.bodySize * 1.1).rounded()))
    }

    /// A formula image arrived: restyle the lines that show it.
    private func observeAttachments() {
        attachmentObserver = NotificationCenter.default.addObserver(forName: Attachments.didLoad, object: nil, queue: .main) { [weak self] note in
            let src = note.userInfo?["src"] as? String
            MainActor.assumeIsolated {
                guard let self, let src, !self.isComposing() else { return }
                for b in self.attachmentBlocks where b.sources.contains(src) { self.restyle(lines: b.lines, selection: self.styledSelection) }
                // It replaced a skeleton on screen: fade it in over the skeleton (the line keeps its height).
                guard Attachments.beginFade(src), !MarkerFade.reduceMotion else { Attachments.setFade(src, 1); return }
                let fade = MarkerFade(duration: Attachments.fadeDuration) { [weak self] fraction in
                    guard let self else { Attachments.setFade(src, 1); return false }
                    Attachments.setFade(src, fraction)
                    if self.isComposing() { return true }
                    for b in self.attachmentBlocks where b.sources.contains(src) { self.restyle(lines: b.lines, selection: self.styledSelection) }
                    return true
                }
                self.imageFades[src] = fade
                fade.start()
            }
        }
    }
    private var attachmentObserver: NSObjectProtocol?
    private var imageFades: [String: MarkerFade] = [:]

    private func observeMath() {
        mathObserver = NotificationCenter.default.addObserver(forName: MathImages.didRender, object: nil, queue: .main) { [weak self] note in
            let latex = note.userInfo?["latex"] as? String
            MainActor.assumeIsolated {
                guard let self, let latex, !self.isComposing() else { return }
                var lines = IndexSet()
                for b in self.mathBlocks where b.latex == latex { lines.insert(integersIn: b.lines) }
                for (n, line) in self.document.lines.enumerated() where line.style.runs.contains(where: { $0.style.contains(.math) && $0.payload == latex }) {
                    lines.insert(n)
                }
                for r in lines.rangeView { self.restyle(lines: r, selection: self.styledSelection) }
            }
        }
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
            for m in document.absoluteMarkers(ofLine: i) where m.kind != .linkTarget && m.isRevealed(by: sel) {
                result[m.range] = m.kind
            }
        }
        return result
    }

    private func restyle(lines: Range<Int>, selection: Range<Int>?) {
        guard !lines.isEmpty else { return }
        if isComposing() { stats.restylesWhileComposing += 1 }   // must stay 0
        var touchedTable = false
        storage.beginEditing()
        for i in lines where i < document.lines.count {
            let mode = tableMode(line: i, selection: selection)
            if mode != nil || isTableLine(i) { touchedTable = true }
            styler.apply(line: document.lines[i], to: storage, selection: selection, table: mode,
                         math: mode == nil ? mathMode(line: i, selection: selection) : nil)
        }
        storage.endEditing()
        if touchedTable || tablesShownChanged() { onTablesChanged?() }
        stats.restyles += 1
        stats.restyledLines += lines.count
    }

    // MARK: - Marker fade

    private func startFade(_ markers: [Range<Int>: MarkerKind]) {
        stats.fades += 1
        let fade = MarkerFade(duration: 0.12) { [weak self] fraction in
            guard let self else { return false }
            if self.isComposing() { return false }   // never touch attributes while composing
            self.applyFade(markers, fraction: fraction)
            return true
        }
        self.fade = fade
        fade.start()
    }

    private func applyFade(_ markers: [Range<Int>: MarkerKind], fraction: CGFloat) {
        let color = fraction >= 1 ? PlatformColor.bitTertiary : PlatformColor.bitTertiary(fraction: fraction)
        storage.beginEditing()
        for (range, _) in markers where range.upperBound <= storage.length && !range.isEmpty {
            let ns = NSRange(location: range.lowerBound, length: range.count)
            if let hanging = storage.attribute(.bitHangingMarker, at: ns.location, effectiveRange: nil) as? NSAttributedString {
                let m = NSMutableAttributedString(attributedString: hanging)
                m.addAttribute(.foregroundColor, value: color, range: NSRange(location: 0, length: m.length))
                storage.addAttribute(.bitHangingMarker, value: m, range: ns)
            } else {
                storage.addAttribute(.foregroundColor, value: color, range: ns)
            }
        }
        storage.endEditing()
    }

    fileprivate func storageDidEdit(editedRange: NSRange, delta: Int) {
        let t0 = CACurrentMediaTime()
        editVersion += 1
        fade?.cancel()
        let newRange = editedRange.location..<(editedRange.location + editedRange.length)
        let oldRange = newRange.lowerBound..<(newRange.upperBound - delta)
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
        if let old = spellDirty {
            let shift: (Int) -> Int = { $0 >= oldRange.upperBound ? $0 + delta : min($0, newRange.upperBound) }
            spellDirty = min(shift(old.lowerBound), d.lowerBound)..<max(shift(old.upperBound), d.upperBound)
        } else {
            spellDirty = d
        }
        if let s = styledSelection {
            // The styled selection is in old coordinates; shift it so flush() compares like with like.
            let shift: (Int) -> Int = { $0 >= oldRange.upperBound ? $0 + delta : min($0, newRange.lowerBound) }
            styledSelection = shift(s.lowerBound)..<max(shift(s.lowerBound), shift(s.upperBound))
        }
        revealed = [:]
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

    private func tick() {
        let t = min(1, (CACurrentMediaTime() - startTime) / duration)
        let eased = CGFloat(1 - (1 - t) * (1 - t))
        if !step(t >= 1 ? 1 : eased) || t >= 1 { cancel() }
    }
}
