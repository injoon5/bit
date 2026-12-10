import Foundation
import BitKit
#if os(macOS)
import AppKit
#endif

/// Keys the completion UI takes while it is open (the text view keeps focus,
/// so IME keeps working).
public enum CompletionCommand: Sendable {
    case up, down, accept, cancel
}

/// The app's side of `[[` / `@` completion.
@MainActor
public protocol BitTextViewCompletionDelegate: AnyObject {
    /// The trigger before the caret changed (`nil`: close the UI).
    func textView(_ textView: BitTextView, completionChanged trigger: CompletionTrigger?)
    /// A completion key. Return `true` when handled (the text view does nothing else).
    func textView(_ textView: BitTextView, completionCommand command: CompletionCommand) -> Bool
}

/// Callbacks a `BitTextView` makes to its owner.
public struct BitTextViewCallbacks {
    /// The text changed (typing, paste, commands, undo). Not called for `load`.
    public var textChanged: (() -> Void)?
    /// A page link was clicked or tapped (the page id, without `p:`).
    public var openPage: ((String) -> Void)?
    /// A heading link was clicked or tapped: the page id and the heading's
    /// text as the link names it. Without it, heading links open through `openPage`.
    public var openHeading: ((_ pageId: String, _ heading: String) -> Void)?
    /// Copy Link on a page link: the markdown link to write for that page (and heading).
    /// Without it, the link's own source is copied.
    public var pageLink: ((_ pageId: String, _ heading: String?) -> String?)?
    /// The page a selection's text names (its title or an alias, any case): the edit and
    /// context menus then lead with Link to ‹Title›.
    public var pageNamed: ((String) -> (id: String, title: String)?)?
    /// Pasted text the owner turns into something else (a page's share link → `[[Title|p:id]]`,
    /// `SmartPaste`), or nil to paste it as it is.
    public var transformPaste: ((String) -> String?)?
    /// A date chip was clicked or tapped (ISO date).
    public var openDate: ((String) -> Void)?
    /// A web or file link was clicked or tapped: true when the owner opened it (else the system does).
    public var openURL: ((URL) -> Bool)?
    /// An inline `#tag` was clicked or tapped (the tag, without `#`): its search.
    public var openTag: ((String) -> Void)?
    /// An attachment (image, PDF) was clicked or tapped: its source (`blob:<sha>`).
    public var openAttachment: ((String) -> Void)?
    /// Pasted or dropped file data: store it and return the markdown line (`![name](blob:<sha>)`).
    public var storeAttachment: ((_ data: Data, _ mime: String, _ name: String?) async -> String?)?
    /// Markdown files dropped or pasted: make them pages and return a
    /// link to each (`[[Title|p:id]]`), which goes in where they landed.
    public var importMarkdownFiles: ((_ files: [URL]) async -> [String])?
    /// iPhone: Edit Drawing on an image that carries its drawing (`DrawingImage`): show the
    /// canvas on `drawing`; call `save` with the new image's source, which replaces the old one.
    public var editDrawing: ((_ drawing: Data, _ save: @escaping (_ source: String) -> Void) -> Void)?
    /// iPhone: a table was tapped. Show an editor; call `save` with the result.
    public var editTable: ((_ table: PipeTable, _ save: @escaping (PipeTable) -> Void) -> Void)?
    /// Mac: Insert ▸ Image or PDF… / Collection View…: the owner's picker for that slash command.
    public var pick: ((SlashCommand) -> Void)?
    #if os(macOS)
    /// Mac: items the owner puts at the top of the text's right-click menu.
    public var contextItems: (() -> [NSMenuItem])?
    #endif
    public init() {}
}

extension String {
    /// Common UTF-16 prefix/suffix diff: the one replacement that turns `self` into `other`.
    func minimalEdit(to other: String) -> (range: Range<Int>, replacement: String)? {
        let a = Array(utf16), b = Array(other.utf16)
        if a == b { return nil }
        var p = 0
        while p < a.count, p < b.count, a[p] == b[p] { p += 1 }
        var s = 0
        while s < a.count - p, s < b.count - p, a[a.count - 1 - s] == b[b.count - 1 - s] { s += 1 }
        while p > 0, (p < a.count && UTF16.isTrailSurrogate(a[p])) || (p < b.count && UTF16.isTrailSurrogate(b[p])) { p -= 1 }
        while s > 0, a.count - s < a.count, UTF16.isTrailSurrogate(a[a.count - s]) { s -= 1 }
        return (p..<(a.count - s), String(decoding: b[p..<(b.count - s)], as: UTF16.self))
    }

    /// The edit that turns `self`, the text after `range` of `before` was replaced, into what
    /// was meant: `before` with exactly `range` replaced by `replacement`. Nil when it landed as
    /// given. UIKit's `replace` can rewrite text beside the range too (a `---` rule on the line
    /// above a table became an em dash), so the repair compares whole texts and never guesses
    /// where the edit landed from the change in length.
    func repair(replacing range: NSRange, of before: String, with replacement: String) -> (range: Range<Int>, replacement: String)? {
        minimalEdit(to: (before as NSString).replacingCharacters(in: range, with: replacement))
    }
}
