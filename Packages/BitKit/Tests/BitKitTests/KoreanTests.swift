import Foundation
import Testing
@testable import BitKit

@Suite struct KoreanTests {

    /// The checker flags the common misspellings and dependent-noun spacing,
    /// and never flags correct text that looks like them (particles,
    /// endings, compounds, nouns).
    @Test func checkFlagsMistakesAndLeavesCorrectTextAlone() {
        func fixes(_ text: String) -> [String: String] {
            Dictionary(KoreanCheck.check(text).map { ($0.text, $0.replacements.first ?? "") }, uniquingKeysWith: { a, _ in a })
        }
        let wrong: [(String, String, String)] = [
            ("몇일 걸려요?", "몇일", "며칠"), ("몇 일이 걸려요", "몇 일", "며칠"), ("금새 끝났다", "금새", "금세"),
            ("왠만하면 가자", "왠만", "웬만"), ("안되요", "되요", "돼요"), ("그러면 되요.", "되요", "돼요"),
            ("그건 않돼", "않돼", "안 돼"), ("숙제를 않했다", "않했", "안 했"), ("노력함으로서 이겼다", "함으로서", "함으로써"),
            ("내일 할께요", "할께요", "할게요"), ("먼저 갈께", "갈께", "갈게"), ("잘됬다", "됬", "됐"),
            ("할수있다", "할수있", "할 수 있"), ("할수 있다", "할수", "할 수"), ("할 수있다", "수있", "수 있"),
            ("하는것이 좋다", "는것", "는 것"), ("내가 할거야", "할거", "할 거"), ("갈데가 없다", "갈데", "갈 데"),
            ("먹을만큼 먹어", "을만큼", "을 만큼"), ("할뿐이다", "할뿐", "할 뿐"), ("할줄 알아", "할줄", "할 줄"),
            ("할 수 밖에 없다", "수 밖에", "수밖에"), ("있읍니다", "있읍니다", "있습니다"),
        ]
        for (text, flagged, fix) in wrong {
            #expect(fixes(text)[flagged] == fix, "\(text): expected \(flagged) → \(fix), got \(fixes(text))")
        }
        let right = [
            "선생님들께 드렸다", "부모님께 여쭤봐", "남궁열께 보냈다", "김한열께 편지를 썼다", "할수록 좋다", "날것으로 먹는다", "별것 아니야", "마을만큼 큰 도시",
            "작은마을만큼", "하늘만큼 땅만큼", "길거리에서", "알거지가 됐다", "제작년도를 적는다", "몇 일본인이 왔다",
            "칼을 갈려고", "그렇지 않다", "먹지 않고", "되도록 빨리", "갔는데 없었다", "너뿐이야", "물줄기가 세다",
            "할 수 있다", "할 수밖에 없다", "하는 것이 좋다", "며칠 걸려요", "금세 끝났다", "돼요", "됐다", "아이를 안고",
        ]
        for text in right {
            #expect(KoreanCheck.check(text).isEmpty, "\(text) was flagged: \(fixes(text))")
        }
        // UTF-16 ranges point at the flagged text inside a longer line, and accepted words are skipped.
        let line = "- [ ] 내일 English와 함께 할수있다"
        let issue = KoreanCheck.check(line).first
        #expect(issue.map { (line as NSString).substring(with: NSRange($0.range)) } == "할수있")
        #expect(KoreanCheck.check(line, accepted: { $0 == "할수있" }).isEmpty)
    }

    /// Decomposed Hangul (NFD) is stored composed (NFC), and Korean pages
    /// count characters with and without spaces; markup and code don't count.
    /// The system checker's marks bit drops: correct Korean it doesn't know, and romanized
    /// names among Korean (A1-13, A2-09). Latin typos stay.
    @Test func spellingFilterDropsKoreanAndRomanizedNames() {
        let line = "민준이랑 카카오톡으로 Minjun과 Gangneung에 갔다, teh end"
        for w in ["민준이랑", "카카오톡으로", "정리하고", "Minjun", "Gangneung"] {
            #expect(!SpellingFilter.keepsSystemMark(w, inLine: line), "\(w)")
        }
        #expect(SpellingFilter.keepsSystemMark("teh", inLine: line))
        #expect(SpellingFilter.keepsSystemMark("Teh", inLine: "Teh quick brown fox"))
    }

    @Test func koreanNormalizationAndCounts() {
        let nfd = "# \u{1112}\u{1161}\u{11AB}\u{1100}\u{1173}\u{11AF}\n"   // "# 한글" decomposed
        #expect(PageText.normalizedBody(nfd) == "# 한글\n")
        #expect(PageText.normalizedBody(nfd).utf16.count == 5)

        let s = PageText.stats("# 제목\n**좋은** 도구는 조용하다.\n")
        #expect(s.isMostlyKorean)
        #expect(s.charactersWithoutSpaces == 2 + 10)           // 제목 + 좋은도구는조용하다.
        #expect(s.characters == 2 + 12)                        // 제목 + 좋은 도구는 조용하다. (line breaks don't count)
        #expect(s.short == "14 characters")
        #expect(!PageText.stats("# Notes\nquiet tools, 한 word").isMostlyKorean)
        // 원고지: 1 + 39 characters = 2 rows; the title 1 row; 190 rows → 19 sheets.
        #expect(PageText.stats("# 제목\n" + String(repeating: "가", count: 39)).manuscriptRows == 3)
        let long = "# 제목\n" + Array(repeating: String(repeating: "가", count: 39), count: 94).joined(separator: "\n")
        #expect(PageText.stats(long).manuscriptSheets == 19)

        // The lines inside a code fence are neither counted nor indexed.
        let code = "# 제목\n본문\n```\nlet total = 42\n```\n"
        #expect(PageText.wordCount(code) == 2)
        #expect(PageText.stats(code).characters == 4)
        #expect(PageText.searchForms(code).noSpace == "제목본문")
    }

    /// Korean search: spacing is ignored for Hangul, 초성 matches bodies,
    /// and the snippet shows the text as written.
    @Test func searchIgnoresSpacingAndMatchesChoseongInBodies() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bit-ko-\(UUID().uuidString)")
        let store = try Store(url: dir.appendingPathComponent("bit.sqlite"))
        let a = try await store.createPage(body: "# 메모\n이번 주에는 **할 수 있다**고 믿는다.\n")
        let b = try await store.createPage(body: "# Trip\n도쿄 여행 준비물 챙기기\n")
        let c = try await store.createPage(body: "# English\nplain words only\n")

        let spaced = store.search("할수있다")
        #expect(spaced.map(\.id) == [a.id])
        #expect(spaced.first?.snippet.contains("할 수 있다") == true)
        #expect(store.search("ㄷㅋ").map(\.id) == [b.id])
        #expect(store.search("ㅈㅂㅁ").first?.snippet.contains("준비물") == true)
        #expect(store.search("여행준비").map(\.id) == [b.id])
        #expect(store.search("plain").map(\.id) == [c.id])
        #expect(store.search("도쿄").map(\.id) == [b.id])

        // An edit reindexes.
        try await store.updateBody(b.id, body: "# Trip\n오사카로 바뀜\n")
        #expect(store.search("ㄷㅋ").isEmpty)
        #expect(store.search("ㅇㅅㅋ").map(\.id) == [b.id])
    }
}
