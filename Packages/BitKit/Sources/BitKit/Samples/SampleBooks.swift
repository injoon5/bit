import Foundation

/// A book in the sample collections: the seed's Bookshelf (`-BitSeed`,
/// repeated by `-BitSeedCollection`) and the demo's Reading log (`-BitDemo`).
public struct SampleBook: Sendable {
    public var title: String
    public var author: String
    public var status: String
    public var pages: Int
    /// The collection's date property (Finished, Return by).
    public var date: String?
    public var tags: [String]
    public var owned: Bool
    /// The row page's text under its title.
    public var summary: String
    var link: String? = nil
    /// A line after the summary (the demo's photos).
    var attachment: String? = nil
}

public enum SampleBooks {
    /// The seed's Bookshelf.
    public static let shelf: [SampleBook] = [
        SampleBook(title: "Piranesi", author: "Susanna Clarke", status: "Reading", pages: 272, date: nil, tags: ["fantasy"], owned: true,
                   summary: "The Beauty of the House is immeasurable; its Kindness infinite."),
        SampleBook(title: "The Remains of the Day", author: "Kazuo Ishiguro", status: "Done", pages: 258, date: "2026-10-02", tags: ["novel", "classic"],
                   owned: true, summary: "Stevens drives west and looks back on a life of service."),
        SampleBook(title: "소년이 온다", author: "한강", status: "Done", pages: 216, date: "2026-11-14", tags: ["novel"], owned: false,
                   summary: "1980년 5월 광주. 한 소년과 그를 둘러싼 사람들의 이야기."),
        SampleBook(title: "Middlemarch", author: "George Eliot", status: "To read", pages: 880, date: nil, tags: ["classic"], owned: true,
                   summary: "A study of provincial life."),
        SampleBook(title: "The Dispossessed", author: "Ursula K. Le Guin", status: "To read", pages: 387, date: nil, tags: ["sci-fi", "classic"], owned: true,
                   summary: "An ambiguous utopia."),
        SampleBook(title: "채식주의자", author: "한강", status: "Done", pages: 192, date: "2026-08-21", tags: ["novel"], owned: false,
                   summary: "영혜는 어느 날 고기를 먹지 않겠다고 선언한다."),
    ]
    static let shelfTags = ["novel", "classic", "fantasy", "sci-fi"]

    /// The demo's Reading log: return dates around `today`, and some books
    /// show one of `photos` (attachment lines; none, no photo lines).
    static func readingLog(today: String, photos: [String]) -> [SampleBook] {
        func day(_ n: Int) -> String { DailyNotes.adding(days: n, to: today) }
        func photo(_ i: Int) -> String? { photos.isEmpty ? nil : photos[i % photos.count] }
        return [
            SampleBook(title: "Piranesi", author: "Susanna Clarke", status: "Reading", pages: 272, date: day(0), tags: ["novel"], owned: false,
                       summary: "The Beauty of the House is immeasurable; its Kindness infinite.",
                       link: "https://en.wikipedia.org/wiki/Piranesi_(novel)", attachment: photo(0)),
            SampleBook(title: "The Remains of the Day", author: "Kazuo Ishiguro", status: "Done", pages: 258, date: nil, tags: ["novel", "classic"],
                       owned: true, summary: "Stevens drives west and looks back on a life of service.", attachment: photo(1)),
            SampleBook(title: "소년이 온다", author: "한강", status: "Done", pages: 216, date: nil, tags: ["novel"], owned: true,
                       summary: "1980년 5월 광주. 한 소년과 그를 둘러싼 사람들의 이야기."),
            SampleBook(title: "The Dispossessed", author: "Ursula K. Le Guin", status: "To read", pages: 387, date: day(-2), tags: ["sci-fi", "classic"],
                       owned: false, summary: "An ambiguous utopia. The library copy is overdue.", attachment: photo(2)),
            SampleBook(title: "Upstream", author: "Mary Oliver", status: "To read", pages: 192, date: nil, tags: ["essays", "poetry"], owned: true,
                       summary: "Essays on attention, and on the natural world.", attachment: photo(3)),
            SampleBook(title: "채식주의자", author: "한강", status: "Reading", pages: 192, date: day(5), tags: ["novel"], owned: false,
                       summary: "영혜는 어느 날 고기를 먹지 않겠다고 선언한다."),
        ]
    }
    static let readingLogTags = ["novel", "classic", "essays", "sci-fi", "poetry"]
}

extension Store {
    /// A collection of books (Status, Author, Pages, the date, Tags, Owned, and
    /// Link if asked), one row page each.
    func addBooks(title: String, body: String? = nil, _ books: [SampleBook], date: String, tags: [String], link: Bool = false) async throws -> Page {
        let shelf = try await createCollection(title: title)
        let status = PropDef(name: "Status", type: .select, options: ["To read", "Reading", "Done"])
        let author = PropDef(name: "Author", type: .text)
        let pages = PropDef(name: "Pages", type: .number)
        let dated = PropDef(name: date, type: .date)
        let tagged = PropDef(name: "Tags", type: .multiSelect, options: tags)
        let owned = PropDef(name: "Owned", type: .checkbox)
        let url = PropDef(name: "Link", type: .url)
        try await setSchema(shelf.id, [status, author, pages, dated, tagged, owned] + (link ? [url] : []))
        if let body { try await updateBody(shelf.id, body: body) }
        for b in books {
            var props: [String: PropValue] = [status.key: .select(b.status), author.key: .text(b.author), pages.key: .number(Double(b.pages)),
                                              tagged.key: .multi(b.tags), owned.key: .checkbox(b.owned)]
            if let d = b.date { props[dated.key] = .date(d) }
            if let l = b.link { props[url.key] = .url(l) }
            let row = try await addRow(to: shelf.id, title: b.title, props: props)
            try await updateBody(row.id, body: "# \(b.title)\n\(b.summary)\n" + (b.attachment.map { "\($0)\n" } ?? ""))
        }
        return shelf
    }
}
