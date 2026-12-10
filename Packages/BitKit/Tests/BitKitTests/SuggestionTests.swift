import Foundation
import Testing
@testable import BitKit

/// Completion's triggers, ranking and matching (batch 3: suggestions and completion).
@Suite struct SuggestionTests {

    private func trigger(_ text: String, emoji: Bool = false) -> CompletionTrigger? {
        let ns = text as NSString
        return EditCommands.completionTrigger(text: ns, document: MarkdownDocument(text), caret: ns.length, emoji: emoji)
    }

    // MARK: - `#` tags

    @Test func tagTrigger() {
        guard case .tag(let r, let q)? = trigger("# T\nmeeting #wor") else { Issue.record("no tag trigger"); return }
        #expect(q == "wor")
        #expect(r == 12..<16)
        #expect(trigger("# T\n#pro")?.query == "pro")
        #expect(trigger("# T\n- [ ] call #a/b")?.query == "a/b")
        #expect(trigger("# T\n(#한글")?.query == "한글")
        // Not a tag: no letter yet, a number, inside a word, a heading, the title, code, a URL, a link target.
        for text in ["# T\nnote #", "# T\nissue #12", "# T\nC#x", "# T\n## Plan #wo", "# Title #wo", "# T\n`a #co",
                     "# T\n```\n#co", "# T\nsee https://x.com/#an", "# T\n[a](#an"] {
            if case .tag = trigger(text) { Issue.record("\(text) opened tag completion") }
        }
        // A link's heading part stays a link.
        if case .link = trigger("# T\n[[Page#he") {} else { Issue.record("[[Page# is a link") }
    }

    @Test func tagRanking() {
        let uses = [TagUse(tag: "work", count: 5, frecency: 1), TagUse(tag: "Workshop", count: 2, frecency: 3),
                    TagUse(tag: "project/web", count: 3, frecency: 2), TagUse(tag: "wo", count: 1, frecency: 1, onlyPage: "me")]
        // Fuzzy first: `wor` is a prefix of both, the shorter scores higher; the typed tag only here is left out.
        #expect(TagCompletion.rank("wo", uses, currentPage: "me").map(\.tag) == ["work", "Workshop"])
        // The existing case is what's offered.
        #expect(TagCompletion.rank("workshop", uses).first?.tag == "Workshop")
        // Nested tags match on their part.
        #expect(TagCompletion.rank("web", uses).first?.tag == "project/web")
        // Equal scores: frecency breaks the tie.
        let tied = [TagUse(tag: "abc", count: 1, frecency: 1), TagUse(tag: "abd", count: 1, frecency: 2)]
        #expect(TagCompletion.rank("ab", tied).map(\.tag) == ["abd", "abc"])
        #expect(TagCompletion.rank("ab", tied, local: ["abc": 5]).map(\.tag) == ["abc", "abd"])
    }

    @Test func tagUsesFromTheVault() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bit-tests-\(UUID().uuidString)")
        let store = try Store(url: dir.appendingPathComponent("bit.sqlite"))
        _ = try await store.createPage(title: "A", body: "# A\n#Work and #idea")
        _ = try await store.createPage(title: "B", body: "# B\n#work #work/deep")
        _ = try await store.createPage(title: "C", body: "# C\n#work")
        let uses = Dictionary(uniqueKeysWithValues: store.tagUses().map { ($0.tag, $0) })
        // The most used spelling wins.
        #expect(uses["work"]?.count == 3)
        #expect(uses["Work"] == nil)
        #expect(uses["work/deep"]?.count == 1)
        #expect(uses["idea"]?.onlyPage != nil)
        #expect((uses["work"]?.frecency ?? 0) > 2.9)
    }

    // MARK: - `:` emoji (Mac)

    @Test func emojiTrigger() {
        #expect(trigger("# T\nnice :sm", emoji: true)?.query == "sm")
        #expect(trigger("# T\n:thumbs", emoji: true)?.query == "thumbs")
        #expect(trigger("# T\n- :he", emoji: true)?.query == "he")
        for text in ["# T\nNote:", "# T\nNote:ab", "# T\n10:30", "# T\nat 10:30", "# T\nhttp://ab", "# T\nsee :s",
                     "# T\n`a :sm", "# T\n## Title :sm"] {
            if case .emoji = trigger(text, emoji: true) { Issue.record("\(text) opened emoji completion") }
        }
        // Off unless asked for (the iPhone).
        if case .emoji = trigger("# T\nnice :sm") { Issue.record("emoji without the flag") }
    }

    @Test func emojiTable() {
        #expect(EmojiShortcodes.all.count >= 300)
        #expect(EmojiShortcodes.matches("smile").first?.emoji == "😄")
        #expect(EmojiShortcodes.matches("thumbsu").first?.emoji == "👍")
        let hearts = EmojiShortcodes.matches("heart").map(\.name)
        #expect(hearts.first == "heart")
        #expect(hearts.contains("heart_eyes"))
        #expect(EmojiShortcodes.matches("tada").first?.emoji == "🎉")
        #expect(EmojiShortcodes.matches("zzzzqq").isEmpty)
    }

    // MARK: - `[[` ranking

    @Test func linkRanking() {
        let pages = [LinkRanking.Candidate(id: "1", title: "Project plan"), LinkRanking.Candidate(id: "2", title: "Project page"),
                     LinkRanking.Candidate(id: "3", title: "Tokyo", aliases: ["도쿄"]), LinkRanking.Candidate(id: "4", title: "Plan")]
        // Fuzzy first, then frecency among equals.
        #expect(LinkRanking.rank("project p", pages).map(\.id).prefix(2) == ["2", "1"])
        #expect(LinkRanking.rank("project p", pages, tieBreak: ["1": 2]).map(\.id).prefix(2) == ["1", "2"])
        // Frecency never lifts a worse match over a better one.
        #expect(LinkRanking.rank("plan", pages, tieBreak: ["1": 50]).first?.id == "4")
        // An alias finds its page and becomes the link's text.
        let alias = LinkRanking.rank("도쿄", pages).first
        #expect(alias?.id == "3")
        #expect(alias?.viaAlias == true)
        #expect(alias?.text == "도쿄")
    }

    @Test func frecency() {
        var f = Frecency()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        f.bump("a", at: t0)
        f.bump("a", at: t0)
        #expect(f.score("a", at: t0) == 2)
        #expect(abs(f.score("a", at: t0.addingTimeInterval(Frecency.halfLife)) - 1) < 0.0001)
        f.bump("b", at: t0.addingTimeInterval(Frecency.halfLife * 2))
        #expect(f.score("b", at: t0.addingTimeInterval(Frecency.halfLife * 2)) > f.score("a", at: t0.addingTimeInterval(Frecency.halfLife * 2)))
        #expect(Frecency(data: f.data) == f)
        #expect(Frecency(data: nil).score("a") == 0)
    }

    @Test func matchedRanges() {
        #expect(FuzzyMatch.matchedRanges("pp", "Project plan") == [0..<1, 8..<9])
        #expect(FuzzyMatch.matchedRanges("proj", "Project plan") == [0..<4])
        #expect(FuzzyMatch.matchedRanges("ㄷㅋ", "도쿄") == [0..<2])
        #expect(FuzzyMatch.matchedRanges("x", "Project") == nil)
        #expect(FuzzyMatch.matchedRanges("😀b", "a😀b") == [1..<4])
    }

    // MARK: - Duplicate guard

    @Test func nearMatch() {
        #expect(NearMatch.isNear("Meeting notes", "meeting-notes"))
        #expect(NearMatch.isNear("Meeting Notes", "meetingnotes"))
        #expect(NearMatch.isNear("Meetng notes", "Meeting notes"))       // one letter off
        #expect(NearMatch.isNear("회의록", "회의론"))                        // same 초성
        #expect(NearMatch.isNear("ㅎㅇㄹ", "회의록"))
        #expect(!NearMatch.isNear("Plan", "Plot"))
        #expect(!NearMatch.isNear("Cat", "Car"))                            // too short for an edit
        #expect(!NearMatch.isNear("회의", "효율"))                           // two syllables: too short
        let pages = [LinkRanking.Candidate(id: "1", title: "Meeting notes"), LinkRanking.Candidate(id: "2", title: "Recipes")]
        #expect(LinkRanking.similar(to: "meeting-notes", in: pages)?.id == "1")
        #expect(LinkRanking.similar(to: "Meeting notes", in: pages) == nil)  // the title itself exists
        #expect(LinkRanking.similar(to: "Groceries", in: pages) == nil)
    }

    // MARK: - Link to a selection

    @Test func selectionNamesAPage() {
        let pages = [LinkRanking.Candidate(id: "1", title: "Project Plan"), LinkRanking.Candidate(id: "2", title: "Tokyo", aliases: ["도쿄"])]
        #expect(LinkRanking.exact("project plan", in: pages)?.id == "1")
        #expect(LinkRanking.exact(" Tokyo ", in: pages)?.id == "2")
        #expect(LinkRanking.exact("도쿄", in: pages)?.id == "2")
        #expect(LinkRanking.exact("Project", in: pages) == nil)
        #expect(LinkRanking.exact("Project\nPlan", in: pages) == nil)
    }

    @Test func linkSelectionEdit() {
        func link(_ text: String, _ sel: Range<Int>) -> String? {
            let ns = text as NSString
            guard let (title, e) = EditCommands.linkSelection(text: ns, document: MarkdownDocument(text), selection: sel,
                                                              named: { $0.lowercased() == "project plan" ? (id: "p1", title: "Project Plan") : nil })
            else { return nil }
            #expect(title == "Project Plan")
            return ns.replacingCharacters(in: NSRange(location: e.range.lowerBound, length: e.range.count), with: e.replacement)
        }
        #expect(link("# T\nsee project plan now", 8..<20) == "# T\nsee [[project plan|p:p1]] now")
        #expect(link("# T\nsee project plan now", 7..<21) == "# T\nsee [[project plan|p:p1]] now")   // spaces stay outside
        #expect(link("# T\nsee `project plan` now", 9..<21) == nil)                                   // code
        #expect(link("# T\nsee project now", 8..<15) == nil)                                          // no such page
        #expect(link("# project plan", 2..<14) == nil)                                                 // the title
    }

    // MARK: - Paste a page's share link

    @Test func shareLinkPaste() {
        let slug = "Abcdefghijklmnopqrstuv"
        #expect(SmartPaste.shareSlug(in: "https://bit.example.com/s/\(slug)") == slug)
        #expect(SmartPaste.shareSlug(in: "  http://127.0.0.1:8787/s/\(slug)\n") == slug)
        #expect(SmartPaste.shareSlug(in: "https://bit.example.com/s/\(slug)/b/abc") == nil)
        #expect(SmartPaste.shareSlug(in: "see https://bit.example.com/s/\(slug)") == nil)
        #expect(SmartPaste.shareSlug(in: "https://example.com/x/\(slug)") == nil)
        let lookup = SmartPaste.Lookup { $0 == slug ? (id: "p1", title: "Trip | plan") : nil }
        #expect(SmartPaste.replacement(for: "https://h/s/\(slug)", lookup: lookup) == "[[Trip - plan|p:p1]]")
        #expect(SmartPaste.replacement(for: "https://h/s/other-slug", lookup: lookup) == nil)
    }

    // MARK: - Property values

    @Test func valueMatches() {
        let values = ["Seoul", "San Francisco", "New York", "seoul"]
        #expect(ValueCompletion.matches("s", in: values) == ["Seoul", "San Francisco", "seoul"])
        #expect(ValueCompletion.matches("york", in: values) == ["New York"])
        #expect(ValueCompletion.matches("Seoul", in: values) == [])
        #expect(ValueCompletion.matches("", in: values) == [])
    }

    @Test func propertyValuesFromTheVault() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bit-tests-\(UUID().uuidString)")
        let store = try Store(url: dir.appendingPathComponent("bit.sqlite"))
        let a = try await store.createPage(title: "A")
        let b = try await store.createPage(title: "B")
        let c = try await store.createPage(title: "C")
        try await store.addProp(a.id, name: "City", .text("Seoul"))
        try await store.addProp(b.id, name: "city", .text("Busan"))
        try await store.addProp(c.id, name: "City", .text("Seoul"))
        #expect(store.propertyValues(name: "City", key: "City", collection: nil) == ["Seoul", "Busan"])
        #expect(store.propertyValues(name: "City", key: "City", collection: nil, excluding: b.id) == ["Seoul"])
    }

    // MARK: - `@` and journal days

    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Seoul")!
        c.locale = Locale(identifier: "en_US")
        return c
    }()
    /// Thursday 2026-12-10.
    var today: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 9))! }

    /// The first row is the reading of the whole query, in English and Korean.
    @Test func naturalDatesLead() {
        func first(_ q: String) -> [String]? {
            DateQuery.suggestions(for: q, today: today, calendar: calendar, locale: Locale(identifier: "en_US")).first.map { [$0.label, $0.iso] }
        }
        #expect(first("next fri") == ["Next Friday", "2026-12-18"])
        #expect(first("in 3 days") == ["In 3 days", "2026-12-13"])
        #expect(first("dec 18") == ["Fri, Dec 18", "2026-12-18"])
        #expect(first("다음 주 금요일") == ["Next Friday", "2026-12-18"])
        #expect(first("모레") == ["In 2 days", "2026-12-12"])
        #expect(first("3일 후") == ["In 3 days", "2026-12-13"])
    }

    @Test func journalDays() {
        func day(_ q: String) -> String? {
            DateQuery.journalDay(for: q, today: today, calendar: calendar, locale: Locale(identifier: "en_US"))?.iso
        }
        #expect(day("today") == "2026-12-10")
        #expect(day("yesterday") == "2026-12-09")
        #expect(day("fri") == "2026-12-11")
        #expect(day("friday") == "2026-12-11")
        #expect(day("내일") == "2026-12-11")
        #expect(day("next fri") == "2026-12-18")
        #expect(day("dec 18") == "2026-12-18")
        #expect(day("3일 후") == "2026-12-13")
        #expect(day("in 2 weeks") == "2026-12-24")
        // A title only begun, or a bare number, stays a title search.
        #expect(day("to") == nil)
        #expect(day("tod") == nil)
        #expect(day("fr") == nil)
        #expect(day("15") == nil)
        #expect(day("project") == nil)
    }
}
