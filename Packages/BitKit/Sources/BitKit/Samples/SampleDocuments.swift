import Foundation

/// Fixed documents for the M0 editor spike and its benchmarks.
public enum SampleDocuments {

    public static let editorSample = """
    # On writing slowly
    Most of my notes apps wanted me to build a system before I could write a sentence. Blocks, databases, plugins, templates. This essay is about the opposite: tools that stay out of the way, and the [[Craft, and the cost of whimsy|p:01JD8Y2K]] when they don't.

    Good tools are **quiet**. 좋은 도구는 *조용하다*. 필요할 때만 나타나고, 나머지 시간에는 글이 주인공이다. Mixed lines like this one should keep **one baseline** — 한글과 English가 섞여도.

    > **Rule of thumb.** If a feature needs a tutorial, it probably belongs in a different app.

    ## What I kept from each app
    - Notion: calm layout, nested pages
    - Obsidian: plain markdown, `[[links]]`
    - Things 3: sync you never think about #sync

    ## Before the next draft
    - [x] Cut the second section in half
    - [ ] Find a closing quote @2026-11-29
    - [ ] 마지막 문단 다시 쓰기 @2026-12-03
    1. Read it out loud
    2. Sleep on it

    ### Code
    ```swift
    let tools = notes.filter { $0.isQuiet }
    ```
    Inline `code` stays monospaced. #essay #tools
    """

    /// A deterministic ~20,000-word note with headings, inline syntax, tasks,
    /// quotes, code and Korean, for the scrolling and caret benchmarks.
    public static func longDocument(words target: Int = 20_000) -> String {
        var rng = SplitMix(seed: 7)
        let english = ("the quiet tool stays out of the way while you write and the page keeps its shape " +
                       "sync should feel invisible because nobody wants to think about servers when an idea arrives " +
                       "markdown is plain text and plain text outlives every app that ever claimed to own it " +
                       "a good editor is mostly restraint with a few careful details where the hands touch it")
            .split(separator: " ").map(String.init)
        let korean = ("좋은 도구는 조용하다 필요할 때만 나타나고 나머지 시간에는 글이 주인공이다 " +
                      "동기화는 보이지 않아야 한다 생각이 떠오를 때 서버를 걱정하고 싶은 사람은 없다 " +
                      "마크다운은 평범한 텍스트이고 평범한 텍스트는 어떤 앱보다 오래 산다")
            .split(separator: " ").map(String.init)

        var out = "# A very long note\n"
        var words = 4
        var paragraph = 0
        while words < target {
            paragraph += 1
            if paragraph % 12 == 1 {
                out += "\n## Section \(paragraph / 12 + 1): \(english.randomElement(using: &rng)!) \(korean.randomElement(using: &rng)!)\n"
                words += 4
            }
            switch paragraph % 9 {
            case 3:
                for t in 0..<3 {
                    out += "- [\(t == 0 ? "x" : " ")] \(sentence(english, 5, &rng)) @2026-12-0\(t + 1)\n"
                    words += 7
                }
            case 5:
                out += "> \(sentence(korean, 10, &rng)) **\(english.randomElement(using: &rng)!)**\n"
                words += 12
            case 7:
                out += "```\nlet value = \(paragraph) // \(sentence(english, 4, &rng))\n```\n"
                words += 8
            default:
                var p = ""
                let n = 40 + Int(rng.next() % 60)
                var k = 0
                while k < n {
                    let useKorean = rng.next() % 4 == 0
                    let w = (useKorean ? korean : english).randomElement(using: &rng)!
                    switch rng.next() % 40 {
                    case 0: p += "**\(w)** "
                    case 1: p += "*\(w)* "
                    case 2: p += "[[\(w.capitalized) page|p:\(paragraph)x\(k)]] "
                    case 3: p += "`\(w)` "
                    case 4: p += "#\(w) "
                    default: p += w + " "
                    }
                    k += 1
                }
                out += p.trimmingCharacters(in: .whitespaces) + ".\n"
                words += n
            }
            out += "\n"
        }
        return out
    }

    private static func sentence(_ pool: [String], _ n: Int, _ rng: inout SplitMix) -> String {
        (0..<n).map { _ in pool.randomElement(using: &rng)! }.joined(separator: " ")
    }

    /// Rough word count (whitespace-separated tokens), used to report document size.
    public static func wordCount(_ s: String) -> Int {
        s.split(whereSeparator: { $0 == " " || $0 == "\n" }).count
    }
}

struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
