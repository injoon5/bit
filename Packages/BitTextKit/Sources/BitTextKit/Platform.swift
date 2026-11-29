#if os(macOS)
import AppKit
public typealias PlatformFont = NSFont
public typealias PlatformColor = NSColor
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
    public static let bitDecoration = NSAttributedString.Key("bit.decoration")
    /// On a run that gets a rounded background (`ChipKind.rawValue`).
    public static let bitChip = NSAttributedString.Key("bit.chip")
    /// A Korean spelling mark bit draws itself (iPhone): round red dots like the system's.
    public static let bitSpelling = NSAttributedString.Key("bit.spelling")
    /// On a table's lines while its native view is showing: "t" (first line) or "c" (collapsed).
    public static let bitTable = NSAttributedString.Key("bit.table")
    /// Inline math shown as a formula: the LaTeX (the fragment draws it over the reserved width).
    public static let bitMath = NSAttributedString.Key("bit.math")
    /// The first line of a display-math block shown as a formula: the LaTeX.
    public static let bitMathBlock = NSAttributedString.Key("bit.mathBlock")
    /// The first line of an attachment block shown as images/chips: its sources ([String]).
    public static let bitAttachments = NSAttributedString.Key("bit.attachments")
    /// On a whole line that belongs to a block with a drawn background or bar (`BlockDecoration.rawValue`).
    public static let bitBlock = NSAttributedString.Key("bit.block")
    /// On a page link's title: the link target (`p:id`).
    public static let bitLink = NSAttributedString.Key("bit.link")
    /// On a revealed heading marker that hangs in the margin (Mac): the
    /// marker to draw there, as an `NSAttributedString` (font and color set).
    /// The marker's characters themselves are collapsed to zero width.
    public static let bitHangingMarker = NSAttributedString.Key("bit.hangingMarker")
    /// On a date chip's text: the ISO date it links to (the day's note).
    public static let bitDate = NSAttributedString.Key("bit.date")
}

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

nonisolated public enum DecorationKind: String { case bullet, task, taskDone }
nonisolated public enum ChipKind: String { case date, code }
nonisolated public enum BlockDecoration: String { case code, quote, rule }
