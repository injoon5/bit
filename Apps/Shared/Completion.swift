import Foundation
import BitKit
import BitTextKit

/// One row of `[[` / `@` completion.
struct CompletionItem: Hashable {
    enum Action: Hashable {
        case page(id: String, title: String)
        /// A heading of a page; `title` nil for a heading of the page being typed in.
        case heading(id: String, title: String?, heading: String)
        case create(title: String)
        case date(iso: String)
        case slash(SlashCommand)
    }
    var title: String
    var subtitle: String
    var symbol: String
    var tint: PlatformColor?
    var action: Action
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
    /// the iPhone's strip (always, "New Page" with nothing typed), or listed
    /// last on the Mac (only for a title no page has).
    private static func createItem(_ query: String, pinned: Bool) -> CompletionItem {
        let title = pinned ? (query.isEmpty ? "New Page" : "Create “\(query)”") : "Create page “\(query)”"
        return CompletionItem(title: title, subtitle: "New page", symbol: "plus", action: .create(title: query))
    }

    /// The iPhone's strip: the rows, and the create row it pins.
    static func strip(for trigger: CompletionTrigger, excluding currentId: String?,
                      currentHeadings: [PageHeading]? = nil) -> (suggestions: [CompletionItem], create: CompletionItem?) {
        guard case .link(_, let query) = trigger else { return (items(for: trigger, excluding: currentId), nil) }
        // Headings (`[[Page#`) never create a page.
        if headingQuery(query) != nil { return (items(for: trigger, excluding: currentId, currentHeadings: currentHeadings), nil) }
        return (items(for: trigger, excluding: currentId, listsCreate: false),
                createItem(query.trimmingCharacters(in: .whitespaces), pinned: true))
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
        case .link(_, let query):
            if headings, let (page, heading) = headingQuery(query) {
                return headingItems(page: page, heading: heading, currentId: currentId, currentHeadings: currentHeadings)
            }
            // The app's shared summaries and tree (not a fetch and a tree per keystroke, perf audit).
            let feed = PageFeed.shared
            let summaries = feed.summaries.filter { $0.id != currentId && $0.kind != .template && $0.kind != .search }
            let tree = feed.tree
            // Where a page lives, with this page left out (its subpages read as top level, as before).
            func location(_ s: PageSummary) -> String {
                var chain = tree.ancestors(of: s.id)
                if let currentId, let i = chain.firstIndex(where: { $0.id == currentId }) { chain.removeFirst(i + 1) }
                return PageTree.locationLabel(kind: s.kind, ancestors: chain)
            }
            let recentRank = Dictionary(RecentPages.ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            let q = query.trimmingCharacters(in: .whitespaces)
            let aliases = q.isEmpty ? [:] : App.store.aliases()
            var scored: [(PageSummary, Int)] = []
            var viaAlias: [String: String] = [:]
            for s in summaries {
                let recency = recentRank[s.id].map { 30 - min(30, $0) } ?? 0
                if q.isEmpty {
                    if recentRank[s.id] != nil { scored.append((s, recency)) }
                } else if let score = FuzzyMatch.score(q, s.displayTitle) {
                    // The title typed in full outranks any partial match, however recent.
                    let exact = s.displayTitle.compare(q, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame ? 100 : 0
                    scored.append((s, score * 2 + recency + exact))
                } else if let (alias, score) = (aliases[s.id] ?? []).compactMap({ a in FuzzyMatch.score(q, a).map { (a, $0) } }).max(by: { $0.1 < $1.1 }) {
                    // Found by an alias: the link shows the alias, like Obsidian.
                    viaAlias[s.id] = alias
                    scored.append((s, score * 2 + recency))
                }
            }
            scored.sort { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.displayTitle < $1.0.displayTitle }
            var rows = scored.prefix(q.isEmpty ? 8 : 12).map { s, _ in
                if let alias = viaAlias[s.id] {
                    return CompletionItem(title: alias, subtitle: "\(s.displayTitle), alias", symbol: s.symbol, tint: s.tint,
                                          action: .page(id: s.id, title: alias))
                }
                return CompletionItem(title: s.displayTitle, subtitle: location(s),
                                      symbol: s.symbol, tint: s.tint, action: .page(id: s.id, title: s.displayTitle))
            }
            if listsCreate, !q.isEmpty, !summaries.contains(where: { $0.title.compare(q, options: .caseInsensitive) == .orderedSame }) {
                rows.append(createItem(q, pinned: false))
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
            return PageLink.markdown(id: id, title: title)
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
