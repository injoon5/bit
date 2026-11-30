import Foundation

extension Store {
    /// The perf audit's big vault (`-BitSeedPages 5000`): `pages` pages under
    /// 50 folders, Latin and Korean titles and text, inline `#tags`, a few
    /// tasks. Every 25th page links to "Vault hub" (200 backlinks at 5,000)
    /// and every 50th names it in plain text (a mention). Does nothing if the
    /// hub exists. Search terms the benches use: "lantern" (Latin, about 1 in
    /// 7 pages), "등불" (Korean), "ㄷㅂ" (its 초성), `#travel`.
    public func seedVault(pages count: Int) async throws {
        guard count > 0, !summaries().contains(where: { $0.title == SampleDocuments.Titles.vaultHub }) else { return }
        let hub = try await createPage(body: "# \(SampleDocuments.Titles.vaultHub)\nThe page the vault links to.\n")
        var folders: [String] = []
        for f in 1...50 { folders.append(try await createPage(title: "Folder \(f)").id) }
        let latin = ["river", "lantern", "garden", "harbor", "window", "letter", "orchard", "station", "ledger", "meadow", "compass"]
        let korean = ["강", "등불", "정원", "항구", "창문", "편지", "과수원", "기차역", "장부", "초원", "나침반"]
        let tags = ["#travel", "#reading", "#idea", "#work", "#여행", "#home/kitchen"]
        let lines = [
            "Walked along the %@ before the rain; the light was flat and grey.",
            "오늘은 %@ 이야기를 조금 더 적어 두었다. 생각보다 길어졌다.",
            "Notes on the %@: what worked, what didn't, what to try next week.",
            "%@ 근처에서 커피를 마시고 두 시간 동안 읽었다.",
            "A short paragraph about the %@, long enough to wrap once in the column at the standard width.",
        ]
        for i in 0..<count {
            let w = i % 7 == 0 ? "lantern" : latin[(i * 3) % latin.count]
            let k = i % 7 == 0 ? "등불" : korean[(i * 5) % korean.count]
            let title = i % 2 == 0 ? "\(w.capitalized) notes \(i)" : "\(k) 기록 \(i)"
            var body = "# \(title)\n"
            for n in 0..<(3 + i % 4) { body += String(format: lines[(i + n) % lines.count], n % 2 == 0 ? w : k) + "\n" }
            body += tags[i % tags.count] + (i % 3 == 0 ? " " + tags[(i / 3) % tags.count] : "") + "\n"
            if i % 9 == 0 { body += "- [ ] Follow up on \(w) @\(DailyNotes.adding(days: i % 30 - 10, to: DailyNotes.today()))\n" }
            if i % 25 == 0 { body += "See \(PageLink.markdown(id: hub.id, title: SampleDocuments.Titles.vaultHub)) for the rest.\n" }
            if i % 50 == 1 { body += "Mentioned the \(SampleDocuments.Titles.vaultHub) again today.\n" }
            _ = try await createPage(body: body, parentId: folders[i % folders.count])
        }
    }
}
