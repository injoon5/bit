import Foundation

extension Store {

    /// Fills an empty store with the sample tree used for screenshots and
    /// benchmarks (`-BitSeed YES`). Does nothing if the store has pages.
    public func seedSamples(includeLongNote: Bool = true) async throws {
        guard summaries().isEmpty else { return }
        let essays = try await createPage(title: "Essays")
        let craft = try await createPage(body: """
            # Craft, and the cost of whimsy
            Whimsy is a loan against the reader's attention. Apple pays it back with physics: 체크박스가 살짝 튀어 오르는 건 장식이 아니라 피드백이다.
            """, parentId: essays.id)
        let sample = SampleDocuments.editorSample.replacingOccurrences(of: "p:01JD8Y2K", with: "p:\(craft.id)")
        let slowly = try await createPage(body: sample, parentId: essays.id, after: nil)
        try await move(slowly.id, toParent: essays.id, index: 0)
        let native = try await createPage(body: "# Why native still matters\nAppKit and UIKit still do the hard parts: input methods, accessibility, undo.\n", parentId: essays.id)
        _ = try await createPage(body: "# Notes on AppKit\n- [ ] Window restoration @\(DailyNotes.today())\n- [x] Stock sidebar\n", parentId: native.id)

        let design = try await createPage(title: "bit — design notes")
        try await setIcon(design.id, symbol: "pencil.and.ruler", color: IconColor.orange.rawValue)
        let sync = try await createPage(body: """
            # Sync engine
            Ops go to an outbox in the same transaction. The server numbers them and never merges.
            서버는 순서만 매기고 절대 병합하지 않는다.
            - [ ] Outbox schema review @\(DailyNotes.today())
            """, parentId: design.id)
        try await setIcon(sync.id, symbol: "arrow.triangle.2.circlepath", color: IconColor.blue.rawValue)
        _ = try await createPage(body: "# Typography\nSF Pro for UI, New York for long reading. 한글은 나눔명조.\n", parentId: design.id)
        _ = try await createPage(body: #"""
            # Notes on math
            A circle of radius $r$ has area $A = \pi r^2$, and the mean is $\bar{x} = \frac{1}{n}\sum x_i$ for short.
            $$
            \sum_{i=1}^{n} i = \frac{n(n+1)}{2}
            $$
            Prices like $5 and $10 stay text. 원의 넓이는 $\pi r^2$ 이다.
            """#, parentId: design.id)

        let reading = try await createPage(body: """
            # Reading list
            Books for the winter, with what I thought of them.
            | Title | Author | Pages | Finished |
            | --- | --- | ---: | --- |
            | Piranesi | Susanna Clarke | 272 | |
            | The Remains of the Day | Kazuo Ishiguro | 258 | @2026-10-02 |
            | 소년이 온다 | 한강 | 216 | @2026-11-14 |
            | **Middlemarch** | George Eliot | 880 | |
            {: widths=4,3,1,2}
            - [ ] Piranesi
            - [x] The Remains of the Day
            - [ ] 소년이 온다
            """)
        try await setIcon(reading.id, symbol: "books.vertical", color: IconColor.brown.rawValue)
        try await setPinned(reading.id, true)
        let projects = try await createPage(body: "# Projects\n- [[Sync engine|p:\(sync.id)]]\n- [[bit — design notes|p:\(design.id)]]\n")
        try await setIcon(projects.id, symbol: "hammer", color: IconColor.gray.rawValue)
        try await setPinned(projects.id, true)

        let tokyo = try await createPage(body: """
            # 도쿄 여행
            12월 10일 출발. 숙소는 신주쿠.
            - [ ] 료칸 예약 @\(DailyNotes.adding(days: 3, to: DailyNotes.today()))
            - [ ] JR 패스 @\(DailyNotes.today())
            Day 1 — Kiyosumi, then coffee.
            """)
        try await setIcon(tokyo.id, symbol: "airplane", color: IconColor.teal.rawValue)

        if includeLongNote {
            let spikes = try await createPage(title: "Spikes")
            _ = try await createPage(body: SampleDocuments.longDocument(), parentId: spikes.id)
        }
        let today = try await dailyPage(DailyNotes.today())
        try await updateBody(today.id, body: today.body + "Finished the sync design. 오후에는 표 편집기 프로토타입을 만들어 보기로.\n- [ ] Send the draft of [[On writing slowly|p:\(slowly.id)]]\n")
    }
}
