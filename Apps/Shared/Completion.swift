import Foundation
import BitKit
import BitTextKit

/// One row of `[[` / `@` / `/` / `#` / `:` completion.
struct CompletionItem: Hashable {
    enum Action: Hashable {
        case page(id: String, title: String)
        /// A heading of a page; `title` nil for a heading of the page being typed in.
        case heading(id: String, title: String?, heading: String)
        case create(title: String)
        case date(iso: String)
        case slash(SlashCommand)
        /// A day's journal page (made when picked if it doesn't exist yet).
        case journal(iso: String)
        /// A tag as the vault spells it (without `#`).
        case tag(String)
        case emoji(String)
    }
    var title: String
    var subtitle: String
    var symbol: String
    var tint: PlatformColor?
    var action: Action
    /// The title's characters the query matched (UTF-16), drawn emphasized.
    var matched: [Range<Int>] = []
    /// An emoji in place of the symbol.
    var emoji: String?
}

enum Completion {

    /// Who is completing, supplied by the text's owner: the page being typed
    /// in (left out of `[[`) and where a page created from `[[` goes.
    struct Context {
        var pageId: String?
        var parentId: String?

        /// A page's own editor: a new page goes next to a note (under its
        /// parent); from anything else it goes to the top level.
        static func page(_ id: String?) -> Context {
            Context(pageId: id, parentId: id.flatMap { App.store.summary($0) }.flatMap { $0.kind == .note ? $0.parentId : nil })
        }
    }

    /// What a slash command asks the owner for after its edit.
    enum FollowUp { case pickImage, pickCollection }

    /// The "new page" row for a link: pinned in its own button at the end of
    /// the iPhone's strip (always, "+ New" with nothing typed: the plus says it's
    /// a page), or listed last on the Mac (only for a title no page has).
    private static func createItem(_ query: String, pinned: Bool, similar: String? = nil) -> CompletionItem {
        let title = pinned ? (query.isEmpty ? "New" : "Create “\(query)”") : "Create page “\(query)”"
        // A page with nearly this title exists (it's pinned first): said quietly under Create.
        return CompletionItem(title: title, subtitle: similar.map { "Similar: \($0)" } ?? "New page", symbol: "plus", action: .create(title: query))
    }

    /// The iPhone's strip: the rows, and the create row it pins.
    static func strip(for trigger: CompletionTrigger, excluding currentId: String?,
                      currentHeadings: [PageHeading]? = nil) -> (suggestions: [CompletionItem], create: CompletionItem?) {
        guard case .link(_, let query) = trigger else { return (items(for: trigger, excluding: currentId), nil) }
        // Headings (`[[Page#`) never create a page.
        if headingQuery(query) != nil { return (items(for: trigger, excluding: currentId, currentHeadings: currentHeadings), nil) }
        let q = query.trimmingCharacters(in: .whitespaces)
        let rows = items(for: trigger, excluding: currentId, listsCreate: false)
        let similar = q.isEmpty ? nil : similarTitle(q, excluding: currentId)
        return (rows, createItem(q, pinned: true, similar: similar))
    }

    /// The title of a page that "Create" would nearly duplicate, if any (`LinkRanking.similar`).
    private static func similarTitle(_ q: String, excluding currentId: String?) -> String? {
        LinkRanking.similar(to: q, in: linkCandidates(excluding: currentId, aliases: false), tieBreak: tieBreaks(currentId))?.title
    }

    private static func linkCandidates(excluding currentId: String?, aliases: Bool) -> [LinkRanking.Candidate] {
        let all = aliases ? App.store.aliases() : [:]
        return PageFeed.shared.summaries.filter { $0.id != currentId && $0.kind != .template && $0.kind != .search }
            .map { LinkRanking.Candidate(id: $0.id, title: $0.displayTitle, aliases: all[$0.id] ?? []) }
    }

    /// Frecency on this device, plus a small boost for the current page's parent and siblings.
    private static func tieBreaks(_ currentId: String?) -> [String: Double] {
        let f = Frecencies.pages.current
        var out: [String: Double] = [:]
        let feed = PageFeed.shared.summaries
        let parent = currentId.flatMap { id in feed.first { $0.id == id }?.parentId }
        for s in feed {
            var v = f.score(s.id)
            if let parent, s.id == parent || s.parentId == parent { v += 0.5 }
            if v > 0 { out[s.id] = v }
        }
        return out
    }

    /// The vault's tags, read once per completion (not per keystroke).
    private static var tagCache: (at: Date, uses: [TagUse])?
    private static func tagUses() -> [TagUse] {
        if let tagCache, Date().timeIntervalSince(tagCache.at) < 5 { return tagCache.uses }
        let uses = App.store.tagUses()
        tagCache = (Date(), uses)
        return uses
    }

    /// The text view's suggestion callbacks, the same in every editor: Link to ‹Title› on a
    /// selection that names a page, and a pasted share link of a page becoming its link.
    static func wire(_ textView: BitTextView, pageId: @escaping () -> String?) {
        textView.callbacks.pageNamed = { text in page(named: text, excluding: pageId()) }
        textView.callbacks.transformPaste = { text in
            SmartPaste.replacement(for: text, lookup: .init(pageForShareSlug: { slug in
                App.store.sharedPage(slug: slug).map { ($0.id, $0.displayTitle) }
            }))
        }
    }

    /// Link to ‹Title›: the page a selection's text names (its title or an alias, any case).
    static func page(named text: String, excluding currentId: String?) -> (id: String, title: String)? {
        LinkRanking.exact(text, in: linkCandidates(excluding: currentId, aliases: true)).map { ($0.id, $0.title) }
    }

    /// `[[Page#heading` (or `[[#heading` for this page): the page part and the heading part, split at the last `#`.
    static func headingQuery(_ query: String) -> (page: String, heading: String)? {
        guard let hash = query.lastIndex(of: "#") else { return nil }
        return (String(query[..<hash]).trimmingCharacters(in: .whitespaces), String(query[query.index(after: hash)...]))
    }

    /// The headings of the page a `[[Page#` names, fuzzy: the page by its
    /// exact title (any case), else the best match; `[[#` lists this page's own.
    private static func headingItems(page: String, heading: String, currentId: String?, currentHeadings: [PageHeading]?) -> [CompletionItem] {
        let target: (id: String, title: String?, headings: [PageHeading])
        if page.isEmpty {
            guard let currentId else { return [] }
            target = (currentId, nil, currentHeadings ?? PageHeadings.list(App.store.page(currentId)?.body ?? ""))
        } else {
            let summaries = PageFeed.shared.summaries.filter { $0.kind != .template && $0.kind != .search }
            let exact = summaries.first { $0.displayTitle.compare(page, options: .caseInsensitive) == .orderedSame }
            guard let s = exact ?? summaries.compactMap({ s in FuzzyMatch.score(page, s.displayTitle).map { (s, $0) } }).max(by: { $0.1 < $1.1 })?.0
            else { return [] }
            let headings = s.id == currentId ? (currentHeadings ?? []) : PageHeadings.list(App.store.page(s.id)?.body ?? "")
            target = (s.id, s.displayTitle, headings)
        }
        let symbol = "number"
        return PageHeadings.matching(heading, in: target.headings).prefix(12).map { h in
            CompletionItem(title: h.text, subtitle: target.title ?? "This page", symbol: symbol,
                           action: .heading(id: target.id, title: target.title, heading: h.text))
        }
    }

    /// Rows for a trigger: recents first, fuzzy, "Create page…" last.
    /// `currentHeadings`: the headings of the text being typed in, as it is now (the store may lag a keystroke behind).
    /// `headings` false (a page-link property's picker): a `#` is part of a title, never `[[Page#heading`.
    static func items(for trigger: CompletionTrigger, excluding currentId: String?, listsCreate: Bool = true,
                      currentHeadings: [PageHeading]? = nil, headings: Bool = true) -> [CompletionItem] {
        switch trigger {
        case .slash(_, let query):
            // Nothing typed yet: the ones you used last come first.
            var commands = SlashCommand.matches(query)
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                let recent = RecentSlash.commands.prefix(3)
                commands = Array(recent) + commands.filter { !recent.contains($0) }
            }
            return commands.prefix(12).map {
                CompletionItem(title: $0.title, subtitle: $0.hint, symbol: $0.symbol, action: .slash($0))
            }
        case .date(_, let query):
            // The icon is a calendar page showing the day (`24.calendar`).
            return DateQuery.suggestions(for: query).prefix(8).map {
                let day = DailyNotes.parts(ofISO: $0.iso)?.day
                return CompletionItem(title: $0.label, subtitle: $0.detail, symbol: day.map { "\($0).calendar" } ?? "calendar",
                                      action: .date(iso: $0.iso))
            }
        case .tag(_, let query):
            // The vault's tags, fuzzy, frecency to break ties; the tag as the vault spells it.
            let local = Frecencies.tags.current
            let uses = tagUses()
            let ranked = TagCompletion.rank(query, uses, currentPage: currentId,
                                            local: Dictionary(uses.map { ($0.tag.lowercased(), local.score($0.tag.lowercased())) }, uniquingKeysWith: max))
            return ranked.prefix(12).map { u in
                CompletionItem(title: "#" + u.tag, subtitle: u.count == 1 ? "1 page" : "\(u.count) pages", symbol: "number",
                               action: .tag(u.tag), matched: (FuzzyMatch.matchedRanges(query, u.tag) ?? []).map { ($0.lowerBound + 1)..<($0.upperBound + 1) })
            }
        case .emoji(_, let query):
            return EmojiShortcodes.matches(query).map {
                CompletionItem(title: ":\($0.name):", subtitle: "", symbol: "face.smiling", action: .emoji($0.emoji), emoji: $0.emoji)
            }
        case .link(_, let query):
            if headings, let (page, heading) = headingQuery(query) {
                return headingItems(page: page, heading: heading, currentId: currentId, currentHeadings: currentHeadings)
            }
            // The app's shared summaries and tree (not a fetch and a tree per keystroke, perf audit).
            let feed = PageFeed.shared
            let summaries = feed.summaries.filter { $0.id != currentId && $0.kind != .template && $0.kind != .search }
            let byId = Dictionary(summaries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let tree = feed.tree
            // Where a page lives, with this page left out (its subpages read as top level, as before).
            func location(_ s: PageSummary) -> String {
                var chain = tree.ancestors(of: s.id)
                if let currentId, let i = chain.firstIndex(where: { $0.id == currentId }) { chain.removeFirst(i + 1) }
                return PageTree.locationLabel(kind: s.kind, ancestors: chain)
            }
            let q = query.trimmingCharacters(in: .whitespaces)
            func row(_ s: PageSummary, text: String, viaAlias: Bool) -> CompletionItem {
                let matched = FuzzyMatch.matchedRanges(q, text) ?? []
                if viaAlias {
                    return CompletionItem(title: text, subtitle: "\(s.displayTitle), alias", symbol: s.symbol, tint: s.tint,
                                          action: .page(id: s.id, title: text), matched: matched)
                }
                return CompletionItem(title: s.displayTitle, subtitle: location(s), symbol: s.symbol, tint: s.tint,
                                      action: .page(id: s.id, title: s.displayTitle), matched: matched)
            }
            var rows: [CompletionItem]
            if q.isEmpty {
                // Nothing typed: the pages opened last.
                rows = RecentPages.ids.compactMap { byId[$0] }.prefix(8).map { row($0, text: $0.displayTitle, viaAlias: false) }
            } else {
                let ties = tieBreaks(currentId)
                let candidates = linkCandidates(excluding: currentId, aliases: true)
                var hits = LinkRanking.rank(q, candidates, tieBreak: ties)
                // Duplicate guard: a page with nearly this title goes first.
                if let near = LinkRanking.similar(to: q, in: candidates, tieBreak: ties) {
                    hits.removeAll { $0.id == near.id && !$0.viaAlias }
                    hits.insert(.init(id: near.id, text: near.title, viaAlias: false, score: .max), at: 0)
                }
                rows = hits.prefix(12).compactMap { h in byId[h.id].map { row($0, text: h.text, viaAlias: h.viaAlias) } }
                // `[[today`, `[[fri`, `[[내일`: that day's journal page, first unless a title is typed in full.
                if let day = DateQuery.journalDay(for: q) {
                    let id = PageID.daily(day.iso)
                    rows.removeAll { if case .page(let p, _) = $0.action { p == id } else { false } }
                    let journal = CompletionItem(title: day.label, subtitle: "Journal, \(day.detail)",
                                                 symbol: DailyNotes.parts(ofISO: day.iso).map { "\($0.day).calendar" } ?? "calendar",
                                                 action: .journal(iso: day.iso))
                    let exactTitle = hits.first.map { $0.score >= 100 && $0.score != .max } ?? false
                    rows.insert(journal, at: exactTitle ? 1 : 0)
                }
            }
            if listsCreate, !q.isEmpty, !summaries.contains(where: { $0.title.compare(q, options: .caseInsensitive) == .orderedSame }) {
                rows.append(createItem(q, pinned: false, similar: similarTitle(q, excluding: currentId)))
            }
            return Array(rows)
        }
    }

    /// Picks `item` for `trigger` in `textView`. A slash command edits at once
    /// and returns the picker it asks for; a link or date replaces the trigger
    /// once its text is ready (a new page is written first), with `busy` true
    /// meanwhile.
    @discardableResult
    static func accept(_ item: CompletionItem, trigger: CompletionTrigger, in textView: BitTextView, context: Context,
                       busy: ((Bool) -> Void)? = nil) -> FollowUp? {
        textView.closeCompletion()
        if case .slash(let command) = item.action {
            RecentSlash.touch(command)
            // Synchronous, so `/date` → `@` opens date completion right away.
            textView.runSlash(command, trigger: trigger.range)
            switch command {
            case .image: return .pickImage
            case .collection: return .pickCollection
            default: return nil
            }
        }
        busy?(true)
        Task { @MainActor in
            defer { busy?(false) }
            guard let insertion = await insertion(for: item, parentId: context.parentId),
                  // The trigger text must still be there (nothing typed meanwhile).
                  trigger.range.upperBound <= (textView.markdown as NSString).length else { return }
            let caret = trigger.range.lowerBound + (insertion as NSString).length
            // A link typed with its closer (`[[que|]]`): the link takes the `]]` too.
            let range = if case .link = trigger { TypingRules.linkReplacementRange(text: textView.markdown as NSString, trigger: trigger.range) } else { trigger.range }
            textView.apply(TextEdit(range: range, replacement: insertion, selection: caret..<caret))
        }
        return nil
    }

    /// The text that replaces the trigger when `item` is picked. Creating a page writes it first.
    private static func insertion(for item: CompletionItem, parentId: String?) async -> String? {
        switch item.action {
        case .slash:
            return nil
        case .date(let iso):
            return "@\(iso)"
        case .page(let id, let title):
            Frecencies.pages.bump(id)
            return PageLink.markdown(id: id, title: title)
        case .journal(let iso):
            guard let page = try? await App.store.dailyPage(iso) else { return nil }
            Frecencies.pages.bump(page.id)
            return PageLink.markdown(id: page.id, title: page.title.isEmpty ? iso : page.title)
        case .tag(let tag):
            Frecencies.tags.bump(tag.lowercased())
            return "#" + tag
        case .emoji(let emoji):
            return emoji
        case .heading(let id, let title, let heading):
            return PageLink.markdown(id: id, title: title, heading: heading)
        case .create(let title):
            guard let page = try? await App.store.createPage(title: title, parentId: parentId) else { return nil }
            return PageLink.markdown(id: page.id, title: title.isEmpty ? PageText.untitled : title)
        }
    }

    /// /collection's choices: every collection in every view kind, as the
    /// line each one inserts (a ` ```bit-view ``` ` block).
    struct CollectionChoice {
        let title: String
        let kind: CollectionView.Kind
        let markdown: String
    }

    static func collectionChoices() -> [CollectionChoice] {
        PageFeed.shared.summaries.filter { $0.kind == .collection }.flatMap { c in
            CollectionView.Kind.allCases.map { kind in
                CollectionChoice(title: "\(c.displayTitle) — \(kind.title)", kind: kind,
                                 markdown: CollectionEmbed.markdown(collection: c.id, view: kind.rawValue))
            }
        }
    }
}
