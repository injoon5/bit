import Foundation

/// Fixed documents for the M0 editor spike and its benchmarks.
public enum SampleDocuments {

    /// Titles that other code finds sample pages by (`-BitPage`, `-BitShow
    /// trash`, the demo's run-once check).
    public enum Titles {
        /// `editorSample` (`-BitPage sample`).
        public static let sample = "On writing slowly"
        /// `longDocument` (`-BitPage long`).
        public static let long = "A very long note"
        /// Seeded pages that `-BitShow trash` moves to the Trash.
        public static let typography = "Typography"
        public static let appKitNotes = "Notes on AppKit"
        /// The demo's hub; the demo runs only while no page has this title.
        public static let demoStart = "Start here"
        /// `-BitSeedCollection N`: the collection the M4 benchmark opens.
        public static let bigCollection = "Big collection"
        /// `-BitSeedPages N` (perf audit): the page 1 in 25 of the vault links to.
        public static let vaultHub = "Vault hub"
    }

    /// The page id in `editorSample`'s link (Seed points it at a real page; benches find the link by it).
    public static let linkId = "01JD8Y2K"
    /// The end of the sentence with that link: screenshots put the caret there.
    public static let caretAfter = "when they don't."

    public static let editorSample = """
    # \(Titles.sample)
    Most of my notes apps wanted me to build a system before I could write a sentence. Blocks, databases, plugins, templates. This essay is about the opposite: tools that stay out of the way, and the [[Craft, and the cost of whimsy|p:\(linkId)]] \(caretAfter)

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

    /// Print previews (M3): every element a template must handle, mostly English.
    public static let printEnglish = #"""
    # On writing slowly
    Most of my notes apps wanted me to build a system before I could write a sentence. This essay is about the opposite: tools that stay out of the way, and the [[Craft, and the cost of whimsy|p:x]] when they don't.[^1]

    Good tools are **quiet**. They show up when you need them and *disappear* the rest of the time. 좋은 도구는 조용하다. Mixed lines like this one should keep **one baseline** — 한글과 English가 섞여도.

    > [!note] Rule of thumb
    > If a feature needs a tutorial, it probably belongs in a different app.

    ## What I kept from each app
    - Notion: calm layout, nested pages
    - Obsidian: plain markdown and `[[links]]`
    - Things 3: sync you never think about
      - per-field merges, no conflict dialogs

    | App | Started | Notes | Price |
    | --- | --- | ---: | ---: |
    | Notion | 2016 | 1,240 | $10 |
    | Obsidian | 2020 | 860 | $0 |
    | bit | 2026 | 214 | $0 |

    ## A little arithmetic
    If a page takes $t = \frac{w}{v}$ minutes to read at $v$ words a minute, a year of daily notes is
    $$
    T = \sum_{d=1}^{365} \frac{w_d}{v} \approx 365 \cdot \bar{w} / v
    $$
    ```swift
    let quiet = notes.filter { $0.isQuiet }
    ```
    > Simplicity is not the absence of clutter; that's a consequence of simplicity.

    ## Before the next draft
    - [x] Cut the second section in half
    - [ ] Find a closing quote @2026-11-29
    - [ ] Read it out loud
    ---
    More at https://bit.ij5.dev and in ==the plan==. #essay
    [^1]: Craft is lovely. The whimsy is the cost.
    """#

    /// Print previews (M3): a Korean-heavy page.
    public static let printKorean = #"""
    # 올림픽이 남긴 것
    2026년 10월 답사 둘째 날 아침, 숙소를 나선 버스가 횡계 시가지를 지났다. 길가 1층 가게 중에는 간판은 걸려 있는데 문이 닫힌 곳이 여럿 보였다. 같은 대회의 또 다른 개최지인 강릉은 평일 낮에도 사람이 많았다. 두 곳의 차이가 *어디에서* 생겼는지 알아보려고 모둠의 이동 기록과 통계연보를 모았다.[^1]

    > [!abstract]
    > 대관령면 숙박·음식점업은 2017년보다 사업체 수가 17% 늘었지만 종사자 수는 41% 줄었다. 경기장의 위치와 크기, 유지비를 맡을 주체는 **대회가 끝난 뒤를 기준으로** 정했어야 한다.

    ## 탐구 동기
    성화대만 남아 있었고 경기장 건물이 있던 자리는 빈터였다. 우리는 KTX 강릉선(Gangneung Line)의 효과가 종착역과 사계절 관광지를 모두 갖춘 강릉에 몰렸다고 보았다.

    ### 조사 방법
    1. 이동 기록과 사진을 시간순으로 정리했다
    2. 평창군 통계연보에서 업종별 사업체 수를 뽑았다
    3. 경기장 운영 자료로 연간 적자를 계산했다

    | 구분 | 2017년 | 2023년 | 증감 |
    | --- | ---: | ---: | ---: |
    | 사업체 수 | 412 | 482 | +17% |
    | 종사자 수 | 2,310 | 1,363 | −41% |

    연간 적자의 평균은 $\bar{L} = \frac{1}{n}\sum_{i=1}^{n} L_i$ 로 구했다.

    > 올림픽은 2주였지만 경기장은 50년을 버텨야 한다.

    ## 할 일
    - [x] 사진 정리
    - [ ] 결론 다시 쓰기 @2026-12-03
    [^1]: 평창군 통계연보, 2017–2023년판.
    """#

    /// Print previews (M3): a speech with its notecards.
    public static let printSpeech = #"""
    # Who Benefits?
    If the fastest runner in a race asked the referee to slow everyone down, would you trust him? That's what top AI companies just did: they asked governments to help slow down AI for everyone. Today I want to show you why we should care about who is making that choice.

    ## The world
    First, this affects the whole world. Training the best models costs more every year, so only a few companies can afford to build them, and now those same companies want to set the speed limit for everyone.

    ## Korea
    Naver and LG are building AI for the Korean language. If a few companies set the pace, Korean AI could always stay behind. Do we really want Korea's future to depend on someone else's rules?

    ## Conclusion
    AI will shape our world, so we can't ignore who controls it. Next time a big company says, "Trust us," ask one question: who benefits?

    ## Notecards
    ### Hook and problem
    Fastest runner asks the referee to slow everyone down.
    Why should we care who decides?
    ### Logos · the world
    Training costs grow every year; only a few can afford it.
    ### Pathos · Korea
    Naver and LG; Korea's future on someone else's rules?
    ### Conclusion
    "Trust us" → who benefits?
    """#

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

        var out = "# \(Titles.long)\n"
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
