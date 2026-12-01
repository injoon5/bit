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
    /// On a callout header's hidden `[!kind] `: the kind's symbol (a `SymbolDrawing`), drawn in
    /// the room its kern reserves.
    static let bitCalloutIcon = NSAttributedString.Key("bit.calloutIcon")
}

/// A callout's kind, from the word in `[!kind]`: its color and its symbol.
nonisolated enum CalloutKind: String, Hashable, Sendable {
    case note, tip, important, warning, caution, question, quote

    init(_ word: String) {
        switch word {
        case "tip", "hint", "success", "check", "done": self = .tip
        case "important", "example": self = .important
        case "warning", "attention": self = .warning
        case "caution", "danger", "error", "failure", "fail", "missing", "bug": self = .caution
        case "question", "help", "faq": self = .question
        case "quote", "cite": self = .quote
        default: self = .note      // note, info, abstract, summary, todo and anything else
        }
    }

    var symbol: String {
        switch self {
        case .note: "info.circle.fill"
        case .tip: "lightbulb.fill"
        case .important: "exclamationmark.bubble.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .caution: "exclamationmark.octagon.fill"
        case .question: "questionmark.circle.fill"
        case .quote: "quote.opening"
        }
    }

    var color: PlatformColor {
        switch self {
        case .note: .bitAccent
        case .tip: .systemGreen
        case .important: .systemPurple
        case .warning: .systemOrange
        case .caution: .systemRed
        case .question: .systemTeal
        case .quote: .bitSecondary
        }
    }
}

/// An SF Symbol the fragment draws in room a kern reserves (a web link's arrow, a callout's sign).
nonisolated struct SymbolDrawing: Hashable, Sendable {
    var name: String
    /// The symbol's point size, and whether it is set heavy (beside heading text).
    var pointSize: CGFloat
    var bold: Bool
    /// The symbol's width; the text size it sits beside (for its place on the line).
    var width: CGFloat
    var textSize: CGFloat
    /// A callout's kind (its color); nil: the accent (a link).
    var callout: CalloutKind?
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
    /// The callout this line belongs to (its quote's first line is `[!kind] Title`): the bar takes
    /// the kind's color and a tint lies behind the run.
    var callout: CalloutKind? = nil
    /// The space after the line that is outside the callout (its last line): the tint stops before it.
    var outerGap: CGFloat = 0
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
