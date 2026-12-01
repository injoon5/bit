#if os(macOS)
import AppKit
public typealias PlatformFont = NSFont
public typealias PlatformColor = NSColor
typealias PlatformView = NSView
public typealias PlatformFontDescriptor = NSFontDescriptor
public typealias PlatformFontWeight = NSFont.Weight
public typealias TextStorageEditActions = NSTextStorageEditActions

nonisolated extension PlatformColor {
    static var bitText: PlatformColor { .labelColor }
    static var bitSecondary: PlatformColor { .secondaryLabelColor }
    static var bitTertiary: PlatformColor { .tertiaryLabelColor }
    static var bitAccent: PlatformColor { .controlAccentColor }
    static var bitFill: PlatformColor { .quaternarySystemFill }
    static var bitSeparator: PlatformColor { .separatorColor }
}

nonisolated extension PlatformFontDescriptor {
    public func withItalic() -> PlatformFontDescriptor { withSymbolicTraits(.italic) }
}
#else
import UIKit
public typealias PlatformFont = UIFont
public typealias PlatformColor = UIColor
typealias PlatformView = UIView
public typealias PlatformFontDescriptor = UIFontDescriptor
public typealias PlatformFontWeight = UIFont.Weight
public typealias TextStorageEditActions = NSTextStorage.EditActions

nonisolated extension PlatformColor {
    static var bitText: PlatformColor { .label }
    static var bitSecondary: PlatformColor { .secondaryLabel }
    static var bitTertiary: PlatformColor { .tertiaryLabel }
    static var bitAccent: PlatformColor { .tintColor }
    static var bitFill: PlatformColor { .quaternarySystemFill }
    static var bitSeparator: PlatformColor { .separator }
}

nonisolated extension PlatformFontDescriptor {
    public func withItalic() -> PlatformFontDescriptor { withSymbolicTraits(.traitItalic) ?? self }
}
#endif

/// Custom attributes read by `BitLayoutFragment` when drawing.
nonisolated extension NSAttributedString.Key {
    /// On a hidden block marker: what to draw in its place (`DecorationKind.rawValue`).
    static let bitDecoration = NSAttributedString.Key("bit.decoration")
    /// On a run that gets a rounded background (`ChipKind.rawValue`).
    static let bitChip = NSAttributedString.Key("bit.chip")
    /// A Korean spelling mark bit draws itself (iPhone): round red dots like the system's.
    static let bitSpelling = NSAttributedString.Key("bit.spelling")
    /// On the lines of a table or a `bit-view` embed (a view lies over them): "t" (first line) or "c" (collapsed).
    static let bitTable = NSAttributedString.Key("bit.table")
    /// On the last line of an attachment run that shows as its source (the caret is in it)
    /// where the run stays drawn (the Mac): the run's record (an `AttachmentDrawing`). The
    /// fragment reserves the run's height under the line itself and draws it there.
    static let bitAttachmentsBelow = NSAttributedString.Key("bit.attachmentsBelow")
    /// On the first line of a table or an embed: the block's number (an `Int`). It stays with
    /// the block's text through edits around it and through a rewrite of its own text, so the
    /// view over it stays the same view.
    static let bitBlockID = NSAttributedString.Key("bit.blockID")
    /// Inline math shown as a formula (a `MathDrawing`): the fragment draws it over the reserved width.
    static let bitMath = NSAttributedString.Key("bit.math")
    /// The first line of a display-math block shown as a formula (a `MathDrawing`).
    static let bitMathBlock = NSAttributedString.Key("bit.mathBlock")
    /// The first line of an attachment block shown as images/chips: its sources ([String]).
    static let bitAttachments = NSAttributedString.Key("bit.attachments")
    /// On a whole line that belongs to a block with a drawn background or bar (`BlockDecoration.rawValue`).
    static let bitBlock = NSAttributedString.Key("bit.block")
    /// On a page link's title: the link target (`p:id`).
    static let bitLink = NSAttributedString.Key("bit.link")
    /// On a revealed heading marker that hangs in the margin (Mac): the
    /// marker to draw there, as an `NSAttributedString` (font and color set).
    /// The marker's characters themselves are collapsed to zero width.
    static let bitHangingMarker = NSAttributedString.Key("bit.hangingMarker")
    /// On a date chip's text: the ISO date it links to (the day's note).
    static let bitDate = NSAttributedString.Key("bit.date")
    /// On a code or math line: which ends of its block it is (`BlockEdge.rawValue`), for the rounded corners.
    static let bitBlockEdge = NSAttributedString.Key("bit.blockEdge")
    /// On a quote line: its bars (a `QuoteDrawing`).
    static let bitQuote = NSAttributedString.Key("bit.quote")
    /// On a date shown in words (a `DateChipDrawing`): its ISO text is collapsed, its first
    /// character reserves the chip's width, and the fragment draws the chip there.
    static let bitDateChip = NSAttributedString.Key("bit.dateChip")
    /// On a web link's text (`[text](https://…)`): its URL, a `String`.
    static let bitURL = NSAttributedString.Key("bit.url")
    /// On the last character of a web link's text: the arrow drawn after it (a `SymbolDrawing`),
    /// in the room that character's kern reserves.
    static let bitLinkArrow = NSAttributedString.Key("bit.linkArrow")
    /// On highlighted text (`==text==`): the marker stroke behind it (a `HighlightDrawing`).
    static let bitHighlight = NSAttributedString.Key("bit.highlight")
    /// On every character of a line of text: the line's own measures (a `LineDrawing`).
    static let bitLine = NSAttributedString.Key("bit.line")
}

/// The size of a line's own type and how far its baseline is raised in its line height,
/// whatever font a run in it has. Marks drawn behind the text (a highlight, a pill) take
/// their top and bottom from it, so every one on a line stands at the same height: a mark
/// that starts on bold, on code or on a collapsed marker is no higher or lower than one on
/// plain text.
///
/// An object, one for each size and offset in use (`MarkdownStyler.lineDrawing`), not a value
/// boxed anew for every line: it is on every character of the page, and a fresh box a line
/// cost a 20,000-word page 5 ms of its styling (the text storage compares attribute values to
/// join runs, and two boxes are compared through Swift's `Hashable`; one object is itself).
nonisolated final class LineDrawing: NSObject, Sendable {
    let size: CGFloat
    let baselineOffset: CGFloat
    init(size: CGFloat, baselineOffset: CGFloat) {
        self.size = size
        self.baselineOffset = baselineOffset
    }
}

/// An SF Symbol the fragment draws in room a kern reserves (a web link's arrow).
nonisolated struct SymbolDrawing: Hashable, Sendable {
    var name: String
    /// The symbol's point size, and whether it is set heavy (beside heading text).
    var pointSize: CGFloat
    var bold: Bool
    /// The symbol's width; the text size it sits beside (for its place on the line).
    var width: CGFloat
    var textSize: CGFloat
}

/// A highlight's stroke.
nonisolated struct HighlightDrawing: Hashable, Sendable {
    /// How far the stroke runs past its text at each end (room the styler reserved), 0 when its `==` show.
    var bleed: CGFloat
}

/// A list mark drawn in place of a hidden marker, and the text size it is drawn for (the
/// marker's own characters may be set smaller).
nonisolated struct MarkDrawing: Hashable, Sendable {
    var kind: DecorationKind
    var size: CGFloat
}

/// Which ends of a code or math block a line is.
nonisolated struct BlockEdge: OptionSet, Hashable, Sendable {
    let rawValue: Int
    static let top = BlockEdge(rawValue: 1)
    static let bottom = BlockEdge(rawValue: 2)
}

/// A quote line's bars: one for each `>` of its depth, each joined to the bar of the line
/// before and after when that line is as deep, and round where its run ends.
nonisolated struct QuoteDrawing: Hashable, Sendable {
    var depth: Int
    /// The depth of the line before and of the line after (0: not a quote).
    var before: Int
    var after: Int
    /// The indent of one level.
    var slot: CGFloat
    /// False on a line whose `>` shows (the caret is on it): the marker stands in for the bars.
    var showsBars = true
}

/// A date shown in words in its chip.
nonisolated struct DateChipDrawing: Hashable, Sendable {
    enum Tone: Sendable { case accent, overdue, done }
    var label: String
    var fontSize: CGFloat
    /// The label's width; the chip is this plus `EditorMetrics.chipPad` on each side.
    var width: CGFloat
    var tone: Tone
}

#if os(macOS)
/// `.link` values on what the Mac editor makes clickable: page links, date
/// chips and a task's checkbox. NSTextView needs a link for its own click
/// handling and pointing hand (M1-16, M3-18); what a click opens is read from
/// bit's attributes (`EditorEngine.target(at:)`), not from these URLs.
enum EditorLinkURL {
    private static let schemes: Set<String> = ["bit-page", "bit-date", "bit-task", "bit-tag"]
    static let task = URL(string: "bit-task:")!
    static func date(_ iso: String) -> URL? { URL(string: "bit-date:" + iso) }
    static func page(_ id: Substring) -> URL? { URL(string: "bit-page:" + id) }
    /// An inline `#tag` (M6-6): a click opens its search.
    static func tag(_ tag: String) -> URL? { URL(string: "bit-tag:" + (tag.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "")) }
    static func isEditorLink(_ url: URL) -> Bool { url.scheme.map(schemes.contains) ?? false }
}
#endif

nonisolated extension PlatformColor {
    /// The revealed-marker color at `fraction` of its normal opacity (the
    /// 120 ms marker fade). Stays dynamic, so light/dark keep working.
    static func bitTertiary(fraction: CGFloat) -> PlatformColor {
        #if os(macOS)
        return NSColor(name: nil) { appearance in
            var c = NSColor.tertiaryLabelColor
            appearance.performAsCurrentDrawingAppearance {
                c = NSColor.tertiaryLabelColor.usingColorSpace(.deviceRGB) ?? .tertiaryLabelColor
            }
            return c.withAlphaComponent(c.alphaComponent * fraction)
        }
        #else
        return UIColor { traits in
            let c = UIColor.tertiaryLabel.resolvedColor(with: traits)
            var a: CGFloat = 1
            c.getRed(nil, green: nil, blue: nil, alpha: &a)
            return c.withAlphaComponent(a * fraction)
        }
        #endif
    }
}

nonisolated enum DecorationKind: String { case bullet, task, taskDone }
/// A chip's fill. `code`, `date`: the chip's own text, its markers hidden, room kept by a kern on
/// them. `codeSource`, `dateSource`: the caret is on it and its markers show; they are part of the
/// chip (the range covers them), with room kept before the first and after the last.
nonisolated enum ChipKind: String {
    case date, code, dateSource, codeSource
    var isSource: Bool { self == .dateSource || self == .codeSource }
    var isDate: Bool { self == .date || self == .dateSource }
}
nonisolated enum BlockDecoration: String { case code, quote, rule }
