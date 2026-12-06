import CoreGraphics

/// The highlight rectangles of a selection once the components in it tint themselves (an
/// image run, a formula, a table, an embed: `BitLayoutFragment.drawBlockSelection`). The
/// system's rectangle for a component's line is a slab as wide as the page and as tall as
/// the component, and a handle beside it gets a stem that tall. Here the slab goes, and a
/// selection that starts or ends on a component gets a stem one line high at its corner.
enum SelectionLook {
    struct Rect: Equatable {
        var rect: CGRect
        var containsStart = false
        var containsEnd = false
    }

    /// A component the selection covers or stops at.
    struct Unit {
        enum Place {
            /// The selection holds all of it; it starts at its first character, or ends at its last.
            case covered(startsSelection: Bool, endsSelection: Bool)
            /// The selection ends at the start of its line, having taken the line break before it.
            case afterSelection
            /// The selection starts at the end of its line.
            case beforeSelection
        }
        /// The room its lines take, over the full width of the text.
        var lines: CGRect
        /// What it draws (and tints) in that room.
        var drawn: CGRect
        var place: Place
    }

    /// `system`: the text system's rectangles, top to bottom. `stem`: one line's height.
    static func rects(_ system: [Rect], units: [Unit], stem: CGFloat) -> [Rect] {
        var out = system
        for unit in units {
            func inLines(_ r: Rect) -> Bool { r.rect.midY >= unit.lines.minY - 0.5 && r.rect.midY <= unit.lines.maxY + 0.5 }
            let at = out.firstIndex { $0.rect.midY >= unit.lines.minY - 0.5 } ?? out.endIndex
            let removed = out.filter(inLines)
            let height = min(stem, unit.drawn.height)
            let top = Rect(rect: CGRect(x: unit.drawn.minX, y: unit.drawn.minY, width: 0, height: height))
            let bottom = Rect(rect: CGRect(x: unit.drawn.maxX, y: unit.drawn.maxY - height, width: 0, height: height))
            var stems: [Rect] = []
            switch unit.place {
            case .covered(let starts, let ends):
                if starts { stems.append(Rect(rect: top.rect, containsStart: true)) }
                if ends { stems.append(Rect(rect: bottom.rect, containsEnd: true)) }
            case .afterSelection:
                // The system puts the end handle on the component's line, as tall as the component.
                guard removed.contains(where: \.containsEnd) else { continue }
                stems.append(Rect(rect: top.rect, containsEnd: true))
            case .beforeSelection:
                guard removed.contains(where: \.containsStart) else { continue }
                stems.append(Rect(rect: bottom.rect, containsStart: true))
            }
            out.removeAll(where: inLines)
            out.insert(contentsOf: stems, at: min(at, out.count))
        }
        return out
    }
}
