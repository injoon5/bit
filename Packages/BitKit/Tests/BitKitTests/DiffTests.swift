import Testing
@testable import BitKit

/// Revert To's diffs.
@Suite struct DiffTests {

    /// Hunks keep 3 lines of context, the rest folds into gaps (also before
    /// the first hunk and after the last); lines carry their old and new
    /// numbers; a removed and an added line sharing most words are paired
    /// and the differing words marked (UTF-16 ranges, joined across spaces,
    /// Hangul words as words); a line with nothing in common isn't marked.
    @Test func hunksContextNumbersAndWords() throws {
        let same = (1...12).map { "line \($0)" }
        let old = (["# Title"] + same + ["The quick brown fox jumps.", "오늘은 날씨가 좋다", "Gone entirely"] + same + ["end"]).joined(separator: "\n")
        let new = (["# Title"] + same + ["The quick red fox leaps.", "오늘은 날씨가 흐리다", "Something else"] + same + ["end", "added"]).joined(separator: "\n")
        let d = UnifiedDiff.make(from: old, to: new)
        #expect(d.added == 4 && d.removed == 3)

        // A gap of lines 1–10 (the title and line 1…9), three lines of context, the change, context, a gap, context, the addition.
        guard case .gap(let top) = d.rows[0] else { Issue.record("no top gap"); return }
        #expect(top.count == 10 && top.lines.first?.old == 1 && top.lines.last?.new == 10)
        let lines = d.rows.compactMap { if case .line(let l) = $0 { l } else { nil } }
        #expect(lines.prefix(3).map(\.text) == ["line 10", "line 11", "line 12"])
        #expect(lines.prefix(3).map(\.old) == [11, 12, 13] && lines.prefix(3).map(\.new) == [11, 12, 13])
        let changed = lines.filter { $0.kind != .context }
        #expect(changed.map(\.kind) == [.removed, .removed, .removed, .added, .added, .added, .added])
        #expect(changed.map(\.old) == [14, 15, 16, nil, nil, nil, nil])
        #expect(changed.map(\.new) == [nil, nil, nil, 14, 15, 16, 30])

        // "brown fox jumps" vs "red fox leaps": brown and jumps / red and leaps.
        func marked(_ l: UnifiedDiff.Line) -> [String] {
            let u = Array(l.text.utf16)
            return l.changes.map { String(decoding: u[$0], as: UTF16.self) }
        }
        #expect(marked(changed[0]) == ["brown", "jumps"] && marked(changed[3]) == ["red", "leaps"])
        #expect(marked(changed[1]) == ["좋다"] && marked(changed[4]) == ["흐리다"])
        #expect(changed[2].changes.isEmpty && changed[5].changes.isEmpty)

        // The middle gap: old lines 20–26, between the context after the change and before the addition.
        let gaps = d.rows.compactMap { if case .gap(let g) = $0 { g } else { nil } }
        #expect(gaps.map(\.count) == [10, 7])
        #expect(gaps[1].lines.first?.old == 20 && gaps[1].lines.first?.new == 20)
        #expect(lines.last?.text == "added")

        // Nothing changed: no rows.
        #expect(UnifiedDiff.make(from: old, to: old).rows.isEmpty)
        // Joined across a space: two neighbouring changed words are one mark.
        let pair = UnifiedDiff.make(from: "a b c d e f", to: "a b X Y e f")
        let r = pair.rows.compactMap { if case .line(let l) = $0 { l } else { nil } }
        #expect(marked(r[0]) == ["c d"] && marked(r[1]) == ["X Y"])

        // The paragraph runs: removed before added at a change.
        let runs = ParagraphDiff.runs(from: (["# T", "a", "b"] + same + ["c"]).joined(separator: "\n"),
                                      to: (["# T", "a", "B"] + same + ["c", "d"]).joined(separator: "\n"))
        #expect(runs == [
            .init(kind: .same, lines: ["# T", "a"]), .init(kind: .removed, lines: ["b"]), .init(kind: .added, lines: ["B"]),
            .init(kind: .same, lines: same + ["c"]), .init(kind: .added, lines: ["d"]),
        ])
    }
}
