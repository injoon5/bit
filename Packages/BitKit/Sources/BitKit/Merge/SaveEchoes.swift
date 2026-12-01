import Foundation

/// An open page's saves and the bodies the store sends back (fable-2-2,
/// `PageSession` on both platforms). The store sends a page after each
/// commit, so a save comes back as an echo. The bodies saved and not yet
/// seen again are kept, so an echo of any of them is ours, not a change made
/// elsewhere, even when a newer save went out before it arrived. Merged as a
/// change from elsewhere, it would take the newer save's edits out of the
/// text until its own echo put them back.
public struct SaveEchoes: Sendable {
    /// The body as of the last save, load or merge, in stored (normalized)
    /// form: the base a change made elsewhere merges from.
    public private(set) var lastSaved: String
    /// Saves on their way to the store and back, oldest first.
    private var inFlight: [String] = []
    /// More than this many saves in flight: the oldest can't still be coming.
    private static let limit = 16

    public init(loaded body: String) {
        lastSaved = body
    }

    /// A save of `body` (normalized) starts.
    public mutating func saving(_ body: String) {
        lastSaved = body
        inFlight.append(body)
        if inFlight.count > Self.limit { inFlight.removeFirst() }
    }

    /// The save of `body` failed: it's still unsaved, and the next save writes it again.
    public mutating func failed(_ body: String, previous: String) {
        if let i = inFlight.lastIndex(of: body) { inFlight.remove(at: i) }
        if lastSaved == body { lastSaved = previous }
    }

    /// Whether the store's `body` is ours: the last body saved or loaded, or
    /// one of our saves coming back (the ones before it are done too).
    public mutating func isOurs(_ body: String) -> Bool {
        if let i = inFlight.firstIndex(of: body) {
            inFlight.removeSubrange(...i)
            return true
        }
        return body == lastSaved
    }

    /// Merges `body`, changed elsewhere, into the editor's `text` per
    /// paragraph from the last saved body (yours winning a conflict); `body`
    /// is the new base.
    public mutating func merge(_ body: String, into text: String) -> ParagraphMerge.Result {
        let merged = ParagraphMerge.merge(base: lastSaved, local: text, remote: body, winner: .local)
        lastSaved = body
        return merged
    }
}
