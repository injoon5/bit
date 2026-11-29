import Foundation
import BitKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Page width setting (PLAN §1). The column width of the text.
public enum PageWidth: String, Sendable, CaseIterable {
    case narrow, standard, wide
    public var columnWidth: CGFloat {
        switch self {
        case .narrow: 560
        case .standard: 680
        case .wide: 900
        }
    }
}

/// Typography and metrics for the live-preview editor.
public struct EditorTheme: Sendable, Equatable {
    public var font: PageFont
    public var width: PageWidth
    /// Body text size (Mac 16, iPhone 17).
    public var bodySize: CGFloat
    /// Space left of the text column where heading markers hang.
    /// 0 means heading markers sit inline and collapse when hidden.
    public var hangMargin: CGFloat
    public var bodyLineHeight: CGFloat = 1.5
    public var headingLineHeight: CGFloat = 1.22
    public var codeLineHeight: CGFloat = 1.45
    /// The title line's size over the body size (a page: 2; the iPhone
    /// journal stream's day headers: smaller).
    public var titleScale: CGFloat = 2.0

    public init(font: PageFont = .sfPro, width: PageWidth = .standard, bodySize: CGFloat, hangMargin: CGFloat) {
        self.font = font
        self.width = width
        self.bodySize = bodySize
        self.hangMargin = hangMargin
    }

    public static let mac = EditorTheme(bodySize: 16, hangMargin: 44)
    public static let iPhone = EditorTheme(bodySize: 17, hangMargin: 0)

    public var hangsHeadingMarkers: Bool { hangMargin > 0 }

    // MARK: Tables (D8)

    /// One table row (header included). Fixed, so the text can reserve the
    /// table's height before any view exists.
    public var tableRowHeight: CGFloat { (bodySize * 1.9).rounded() }
    /// Space above and below a table.
    public var tableMargin: CGFloat { (bodySize * 0.6).rounded() }
    public var tableFontSize: CGFloat { (bodySize * 0.94).rounded() }

    /// The height a table with `rows` body rows takes in the text.
    public func tableHeight(rows: Int) -> CGFloat {
        tableRowHeight * CGFloat(rows + 1) + 2 * tableMargin + 1
    }

    public func size(for block: BlockKind, isTitle: Bool) -> CGFloat {
        if isTitle { return (bodySize * titleScale).rounded() }
        switch block {
        case .heading(let level):
            switch level {
            case 1: return (bodySize * 1.6).rounded()
            case 2: return (bodySize * 1.32).rounded()
            case 3: return (bodySize * 1.13).rounded()
            default: return bodySize
            }
        case .code, .codeFence, .math, .mathFence, .mathLine: return (bodySize * 0.88).rounded()
        default: return bodySize
        }
    }

    public func weight(for block: BlockKind, isTitle: Bool) -> PlatformFontWeight {
        if isTitle { return .bold }
        if case .heading(let level) = block { return level <= 1 ? .bold : .semibold }
        return .regular
    }

    /// Fixed line height, so a Hangul fallback font with taller metrics never
    /// makes one line taller than its neighbours.
    public func lineHeight(for block: BlockKind, isTitle: Bool) -> CGFloat {
        let size = size(for: block, isTitle: isTitle)
        switch block {
        case .heading: return (size * headingLineHeight).rounded()
        case .code, .codeFence, .math, .mathFence, .mathLine: return (size * codeLineHeight).rounded()
        case .tableRow, .tableDelimiter, .tableAttributes: return (size * 1.4).rounded()
        case .blank: return (bodySize * bodyLineHeight * 0.6).rounded()
        default: return (size * bodyLineHeight).rounded()
        }
    }
}
