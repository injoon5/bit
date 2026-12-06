import Foundation

/// On-device Korean spelling additions: no AI, no network.
///
/// The system checker stays on and catches non-words (됬다). It doesn't know
/// the misspellings that *are* plausible syllables: 몇일, 금새, 왠만하면, 되요,
/// 않돼, or the spacing of dependent nouns (할수있다, 할것이다). This adds a
/// small, bundled list of 국립국어원's frequent misspellings and a few spacing
/// rules, each written so that correct text is never flagged (an exception
/// list beats a clever rule: 날것, 별것, 들것 are one word; 할수록 is an ending).
///
/// Pure and cheap (a scan over one paragraph's Hangul words), so the editors
/// run it only when the system's own checker looks at a changed paragraph.
public enum KoreanCheck {

    public struct Issue: Sendable, Hashable {
        /// UTF-16 range in the checked text.
        public var range: Range<Int>
        /// The flagged text, as written.
        public var text: String
        /// Fixes, best first.
        public var replacements: [String]

        public init(range: Range<Int>, text: String, replacements: [String]) {
            self.range = range
            self.text = text
            self.replacements = replacements
        }
    }

    /// Issues in `text` (one paragraph or line), sorted, non-overlapping.
    /// `accepted` says whether a flagged string was ignored or learned.
    public static func check(_ text: String, accepted: (String) -> Bool = { _ in false }) -> [Issue] {
        let units = Array(text.utf16)
        guard units.contains(where: Hangul.isSyllable) else { return [] }
        let words = hangulWords(units)
        var issues: [Issue] = []
        for (n, w) in words.enumerated() {
            spelling(w, units: units, into: &issues)
            spacing(w, next: n + 1 < words.count ? words[n + 1] : nil,
                    prev: n > 0 ? words[n - 1] : nil, units: units, into: &issues)
        }
        issues.sort { ($0.range.lowerBound, -$0.range.count) < ($1.range.lowerBound, -$1.range.count) }
        var out: [Issue] = []
        for i in issues where !(out.last.map { $0.range.overlaps(i.range) } ?? false) {
            if !accepted(i.text) { out.append(i) }
        }
        return out
    }

    // MARK: - Words

    struct Word {
        var range: Range<Int>        // in the text, UTF-16
        var s: [UInt16]              // the Hangul run
        /// Whether a space (not other punctuation) separates this word from the next one.
        var spaceAfter: Bool
    }

    /// Maximal runs of Hangul syllables (precomposed, NFC).
    static func hangulWords(_ u: [UInt16]) -> [Word] {
        var words: [Word] = []
        var i = 0
        while i < u.count {
            guard Hangul.isSyllable(u[i]) else { i += 1; continue }
            var j = i
            while j < u.count, Hangul.isSyllable(u[j]) { j += 1 }
            var k = j, spaces = 0
            while k < u.count, u[k] == 0x20 { k += 1; spaces += 1 }
            words.append(Word(range: i..<j, s: Array(u[i..<j]),
                              spaceAfter: spaces == 1 && k < u.count && Hangul.isSyllable(u[k])))
            i = j
        }
        return words
    }

    /// `Hangul.coda` of ㄹ and ㄴ.
    static let rieul = 8, nieun = 4

    // MARK: - Misspellings (a word list, matched at word starts unless noted)

    /// `(wrong, right)` pairs. A wrong form matches at the start of a Hangul
    /// word, so particles after it (몇일이, 금새는) are fine.
    static let atWordStart: [(String, String)] = [
        ("몇일", "며칠"), ("금새", "금세"), ("왠만", "웬만"), ("왠일", "웬일"), ("웬지", "왠지"), ("왠걸", "웬걸"),
        ("오랫만", "오랜만"), ("설겆이", "설거지"), ("역활", "역할"), ("희안", "희한"), ("어의없", "어이없"),
        ("갯수", "개수"), ("일일히", "일일이"), ("깨끗히", "깨끗이"), ("따뜻히", "따뜻이"), ("틈틈히", "틈틈이"),
        ("번번히", "번번이"), ("곰곰히", "곰곰이"), ("솔직이", "솔직히"), ("꼼꼼이", "꼼꼼히"), ("일찌기", "일찍이"),
        ("더우기", "더욱이"), ("어떻해", "어떡해"), ("어떡게", "어떻게"), ("제작년", "재작년"), ("요컨데", "요컨대"),
        ("내노라", "내로라"), ("닥달", "닦달"), ("궁시렁", "구시렁"), ("건들이", "건드리"), ("설레임", "설렘"),
        ("어줍잖", "어쭙잖"), ("되물림", "대물림"), ("뒷처리", "뒤처리"), ("뒷풀이", "뒤풀이"), ("윗층", "위층"),
        ("윗쪽", "위쪽"), ("아랫층", "아래층"), ("윗어른", "웃어른"), ("들어나", "드러나"), ("들어났", "드러났"),
        ("그러므로써", "그럼으로써"), ("할려고", "하려고"), ("할려면", "하려면"), ("할려는", "하려는"),
        ("볼려고", "보려고"), ("볼려면", "보려면"),
    ]
    /// A wrong form that is right when followed by this syllable (제작년도, 금새우).
    static let unlessFollowedBy: [String: Character] = ["제작년": "도", "금새": "우"]

    /// Wrong forms that match anywhere inside a word (endings: 안되요, 잘됬다).
    static let anywhere: [(String, String)] = [
        ("되요", "돼요"), ("되서", "돼서"), ("되야", "돼야"), ("됬", "됐"), ("뵈요", "봬요"), ("뵜", "뵀"),
        ("돼는", "되는"), ("돼면", "되면"), ("돼고", "되고"),
        ("있읍니다", "있습니다"), ("없읍니다", "없습니다"), ("했읍니다", "했습니다"), ("겠읍니다", "겠습니다"),
        ("함으로서", "함으로써"), ("됨으로서", "됨으로써"), ("있음으로서", "있음으로써"), ("없음으로서", "없음으로써"),
        ("했음으로서", "했음으로써"), ("시킴으로서", "시킴으로써"),
    ]

    /// `-ㄹ께` is always `-ㄹ게`, but `께` alone is also the honorific particle
    /// (선생님들께), so only these verb forms are flagged, at the end of a word or before 요.
    static let ggeVerbs: Set<String> = [
        "할", "갈", "줄", "볼", "올", "될", "알", "잘", "놀", "드릴", "먹을", "있을", "없을", "읽을", "들을", "도울",
        "만들", "쓸", "찾을", "보낼", "기다릴", "물어볼", "해줄", "해볼", "가볼", "와줄", "도와줄", "풀", "열", "걸", "팔",
    ]

    /// Whole words only: 구지 is also a place name inside longer words.
    static let wholeWord: [(String, String)] = [("구지", "굳이")]

    private static func spelling(_ w: Word, units: [UInt16], into issues: inout [Issue]) {
        let word = String(decoding: w.s, as: UTF16.self)
        func add(_ offset: Int, _ wrong: String, _ right: [String]) {
            let start = w.range.lowerBound + offset
            issues.append(Issue(range: start..<(start + wrong.utf16.count), text: wrong, replacements: right))
        }
        for (wrong, right) in atWordStart where word.hasPrefix(wrong) {
            if let not = unlessFollowedBy[wrong], word.dropFirst(wrong.count).first == not { continue }
            add(0, wrong, [right])
        }
        for (wrong, right) in anywhere {
            var from = word.startIndex
            while let r = word.range(of: wrong, range: from..<word.endIndex) {
                add(word.utf16.distance(from: word.utf16.startIndex, to: r.lowerBound.samePosition(in: word.utf16)!), wrong, [right])
                from = r.upperBound
            }
        }
        for (wrong, right) in wholeWord where word == wrong { add(0, wrong, [right]) }
        // 몇 일 (two words) → 며칠, unless 일 starts another word (몇 일본인).
        if word == "몇", w.spaceAfter, w.range.upperBound + 1 < units.count, units[w.range.upperBound + 1] == 0xC77C {   // 일
            let after = w.range.upperBound + 2
            let tail = after < units.count && Hangul.isSyllable(units[after]) ? Character(Unicode.Scalar(units[after])!) : nil
            if tail == nil || "이에은을간동째만쯤도까".contains(tail!) {
                issues.append(Issue(range: w.range.lowerBound..<(w.range.upperBound + 2), text: "몇 일", replacements: ["며칠"]))
            }
        }
        // -ㄹ께(요) → -ㄹ게(요), only where a clause ends: before 요, or at the end of the line or
        // before punctuation. Before another word, 께 is the honorific particle after a name
        // (남궁열께 보냈다), which no list of verb stems can tell apart.
        if let g = word.range(of: "께", options: .backwards) {
            let stem = String(word[..<g.lowerBound])
            let after = String(word[g.upperBound...])
            let next = w.range.upperBound < units.count ? units[w.range.upperBound] : nil
            let endsClause = after == "요" || next.map { $0 == 0x0A || ".!?,~…)\"'".utf16.contains($0) } ?? true
            if after.isEmpty || after == "요", endsClause, let verb = ggeVerbs.filter({ stem.hasSuffix($0) }).max(by: { $0.count < $1.count }) {
                let wrong = verb + "께" + after
                add(word.utf16.count - wrong.utf16.count, wrong, [verb + "게" + after])
            }
        }
        // 않 + 하/되/돼: 않 is only ever 않다 (않아, 않고, 않는…).
        if let r = word.range(of: "않"), r.upperBound < word.endIndex {
            let next = word[r.upperBound]
            if "하해했할함되돼된될됩".contains(next) {
                let o = word.utf16.distance(from: word.utf16.startIndex, to: r.lowerBound.samePosition(in: word.utf16)!)
                add(o, "않" + String(next), ["안 " + String(next)])
            }
        } else if word == "않", w.spaceAfter, w.range.upperBound + 1 < units.count,
                  let n = Unicode.Scalar(units[w.range.upperBound + 1]), "하해했할되돼된될".unicodeScalars.contains(n) {
            issues.append(Issue(range: w.range, text: "않", replacements: ["안"]))
        }
        // 삼가해 주세요 → 삼가 주세요; 삼가하시기 → 삼가시기
        if word.hasPrefix("삼가해") { add(0, "삼가해", ["삼가"]) }
        if word.hasPrefix("삼가하") { add(0, "삼가하", ["삼가"]) }
    }

    // MARK: - Spacing (dependent nouns: 수, 것, 거, 데, 만큼, 뿐, 줄)

    /// Words that are one word in the dictionary although they look like
    /// `adnominal + dependent noun`.
    static let compounds: Set<String> = [
        "날것", "별것", "들것", "탈것", "헌것",
    ]
    /// Nouns ending in `을` (마을만큼 is noun + particle, not 먹을 만큼).
    static let eulNouns = ["마을", "가을", "고을", "노을", "이을"]

    private static func spacing(_ w: Word, next: Word?, prev: Word?, units: [UInt16], into issues: inout [Issue]) {
        let s = w.s
        let word = String(decoding: s, as: UTF16.self)
        func add(_ r: Range<Int>, _ fixed: String) {
            let wrong = String(decoding: units[r], as: UTF16.self)
            issues.append(Issue(range: r, text: wrong, replacements: [fixed]))
        }
        let base = w.range.lowerBound
        let su: UInt16 = 0xC218, it: UInt16 = 0xC788, eop: UInt16 = 0xC5C6      // 수 있 없
        let geot: UInt16 = 0xAC83, geo: UInt16 = 0xAC70, de: UInt16 = 0xB370     // 것 거 데
        let jul: UInt16 = 0xC904, al: UInt16 = 0xC54C, mol: UInt16 = 0xBAB0, mo: UInt16 = 0xBAA8   // 줄 알 몰 모
        let neun: UInt16 = 0xB294, deon: UInt16 = 0xB358                          // 는 던

        for i in 1..<max(1, s.count) {
            let p = s[i - 1], c = s[i]
            let rest = String(decoding: s[(i + 1)...], as: UTF16.self)
            let stem = String(decoding: s[..<(i + 1)], as: UTF16.self)
            let before = String(decoding: s[..<i], as: UTF16.self)
            let ps = String(decoding: [p], as: UTF16.self)
            let adnominalRieul = Hangul.coda(p) == rieul && !eulNouns.contains { before.hasSuffix($0) }

            // 할수있다 / 할수 있다 / 할 수있다 → 할 수 있다 (not 할수록: an ending).
            if c == su, Hangul.coda(p) == rieul {
                if i + 1 < s.count, s[i + 1] == it || s[i + 1] == eop {
                    add((base + i - 1)..<(base + i + 2), ps + " 수 " + String(decoding: [s[i + 1]], as: UTF16.self))
                } else if i + 1 == s.count, w.spaceAfter, let n = next, n.s.first == it || n.s.first == eop {
                    add((base + i - 1)..<(base + i + 1), ps + " 수")
                }
            }
            // 하는것 / 할것 / 먹은것 → 하는 것 (날것, 별것… are one word).
            if c == geot, Hangul.coda(p) == rieul || Hangul.coda(p) == nieun || p == neun || p == deon,
               !compounds.contains(where: { stem.hasSuffix($0) }) {
                add((base + i - 1)..<(base + i + 1), ps + " 것")
            }
            // 할거야 / 갈거예요 → 할 거야 (길거리, 알거지… are words).
            if c == geo, Hangul.coda(p) == rieul,
               ["야", "예요", "에요", "다", "라고", "든지", "면", "니까", "같"].contains(where: { rest.hasPrefix($0) }) {
                add((base + i - 1)..<(base + i + 1), ps + " 거")
            }
            // 갈데가 없다 → 갈 데가 (-ㄹ데 is never an ending).
            if c == de, Hangul.coda(p) == rieul, ["가", "를", "도", "는", "에", "로", "까지"].contains(where: { rest.hasPrefix($0) }) {
                add((base + i - 1)..<(base + i + 1), ps + " 데")
            }
            // 먹을만큼 / 하는만큼 → 먹을 만큼 (마을만큼, 하늘만큼 are noun + particle).
            if c == 0xB9CC, i + 1 < s.count, s[i + 1] == 0xD07C,               // 만큼
               p == neun || p == deon || (adnominalRieul && ["을", "할", "될", "갈", "볼", "올"].contains(ps)) {
                add((base + i - 1)..<(base + i + 2), ps + " 만큼")
            }
            // 할뿐이다 → 할 뿐이다 (너뿐 is a particle).
            if c == 0xBFD0, adnominalRieul, ["을", "할", "될", "럴"].contains(ps) {
                add((base + i - 1)..<(base + i + 1), ps + " 뿐")
            }
            // 할줄 알다 / 할줄알다 → 할 줄 알다 (물줄기, 밑줄 are words).
            if c == jul, Hangul.coda(p) == rieul {
                if i + 1 < s.count, s[i + 1] == al || s[i + 1] == mol || s[i + 1] == mo {
                    add((base + i - 1)..<(base + i + 2), ps + " 줄 " + String(decoding: [s[i + 1]], as: UTF16.self))
                } else if i + 1 == s.count, w.spaceAfter, let n = next, let f = n.s.first, f == al || f == mol || f == mo {
                    add((base + i - 1)..<(base + i + 1), ps + " 줄")
                }
            }
        }
        // 할 수있다 → 할 수 있다
        if s.count >= 2, s[0] == su, s[1] == it || s[1] == eop, let pr = prev, pr.spaceAfter, let last = pr.s.last, Hangul.coda(last) == rieul {
            add(base..<(base + 2), "수 " + String(decoding: [s[1]], as: UTF16.self))
        }
        // 할 수 밖에 없다 → 할 수밖에 없다 (밖에 is a particle here).
        if word == "수", w.spaceAfter, let n = next, String(decoding: n.s, as: UTF16.self).hasPrefix("밖에") {
            add(base..<(n.range.lowerBound + 2), "수밖에")
        }
    }
}
