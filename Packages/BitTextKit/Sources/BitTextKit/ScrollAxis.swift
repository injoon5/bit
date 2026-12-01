import CoreGraphics

/// Which way a scroll over a sideways scroller (a wide table, a collection embed) goes, on
/// both platforms (owner). The axis is decided from the gesture's first movement, then
/// decided again while it continues: once vertical travel clearly dominates the recent
/// movement (2 : 1, past a few points), the page takes the scroll vertically, even if the
/// gesture began sideways. It never goes back to sideways within one gesture, and the
/// momentum after it keeps the axis the gesture ended on.
///
/// Recent movement is the travel on each axis with older steps fading (each step keeps
/// 80 % of what came before), so a sideways swipe that turns downward hands over after
/// a short vertical stretch, not after it has outrun everything that went sideways.
public struct ScrollAxisLock: Sendable {
    public enum Axis: Sendable, Equatable { case undecided, sideways, vertical }

    public private(set) var axis: Axis = .undecided
    private var recentX: CGFloat = 0
    private var recentY: CGFloat = 0

    /// Travel before the first decision.
    static let decide: CGFloat = 3
    /// How much the recent vertical travel must outweigh the sideways one, and its least length, to hand over.
    static let ratio: CGFloat = 2
    static let handOver: CGFloat = 10
    static let keep: CGFloat = 0.8

    public init() {}

    /// A new gesture.
    public mutating func begin() {
        axis = .undecided
        recentX = 0
        recentY = 0
    }

    /// One step of the gesture (points, either sign); the axis after it.
    @discardableResult
    public mutating func move(dx: CGFloat, dy: CGFloat) -> Axis {
        recentX = recentX * Self.keep + abs(dx)
        recentY = recentY * Self.keep + abs(dy)
        switch axis {
        case .undecided:
            if max(recentX, recentY) >= Self.decide { axis = recentX > recentY ? .sideways : .vertical }
        case .sideways:
            if recentY >= Self.handOver, recentY >= Self.ratio * recentX { axis = .vertical }
        case .vertical:
            break
        }
        return axis
    }
}
