import Foundation

extension Store {
    /// Titles of M7's sample pages (launch hooks open them by name).
    public enum M7Titles {
        public static let trip = "Kyoto in November"
        public static let packing = "Packing list"
    }

    /// M7's samples (`-BitSeedM7 YES`): a page with headings and heading
    /// links (to itself and to another page), an image with a width and a
    /// caption, a captioned gallery of three, and earlier versions to revert to.
    /// `photos`: four images (the app draws them). Runs once.
    public func seedM7(photos: [DemoFile]) async throws {
        guard !summaries().contains(where: { $0.title == M7Titles.trip }) else { return }
        var images: [String] = []
        for p in photos { images.append(try await addBlob(p.data, mime: p.mime, name: p.name)) }
        func image(_ i: Int, width: Int? = nil) -> String {
            guard i < images.count else { return "" }
            guard let width else { return images[i] }
            return images[i].replacingOccurrences(of: "](", with: "|\(width)](")
        }
        let packing = try await createPage(body: """
            # \(M7Titles.packing)
            ## Clothes
            - Rain jacket, the light one
            - Two sweaters
            ## Shoes
            - Walking shoes, broken in
            - Slippers for the ryokan
            ## Papers
            - Passport, rail pass
            """)
        let trip = try await createPage(title: M7Titles.trip)
        let body = """
            # \(M7Titles.trip)
            Four days, mostly on foot. The route is under \(PageLink.markdown(id: trip.id, title: nil, heading: "Day two")); bring what \(PageLink.markdown(id: packing.id, title: M7Titles.packing, heading: "Shoes")) says.
            ## Day one
            Arrived at noon and walked up to the temple before the crowds.
            \(image(0, width: 340))
            *Kiyomizu-dera, the stage in the morning*
            The maples were a week past their best, still red at the top of the hill.
            ## Day two
            Three gardens in one afternoon:
            \(image(1))
            \(image(2))
            \(image(3))
            *Moss, sand and water*
            Tea at the last one. 다음에는 아침 일찍 가기.
            ## Day three
            Rain. A long lunch, then the bookshops.
            """
        try await updateBody(trip.id, body: body)
        // Earlier versions (M7-6): the first draft, and one before Day three was written.
        let draft = """
            # \(M7Titles.trip)
            Four days, mostly on foot.
            ## Day one
            Arrived at noon.
            ## Day two
            Gardens.
            """
        try await addRevision(trip.id, body: draft, reason: .edit)
        let middle = body.components(separatedBy: "\n## Day three")[0]
            .replacingOccurrences(of: "Tea at the last one. 다음에는 아침 일찍 가기.", with: "Tea at the last one.")
        try await addRevision(trip.id, body: middle, reason: .sync)
    }
}
