import Foundation
import BitKit
import BitTextKit

/// One row of `[[` / `@` completion.
struct CompletionItem: Hashable {
    enum Action: Hashable {
        case page(id: String, title: String)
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

    /// The "new page" row for a link trigger: always offered (the iPhone pins it
    /// at the end of the suggestion row; the Mac lists it last).
    static func createItem(for trigger: CompletionTrigger) -> CompletionItem? {
        guard case .link(_, let query) = trigger else { return nil }
        let q = query.trimmingCharacters(in: .whitespaces)
        return CompletionItem(title: q.isEmpty ? "New Page" : "Create “\(q)”", subtitle: "New page", symbol: "plus",
                              action: .create(title: q))
    }

    /// The iPhone's strip: the rows without "Create page…", and the create row
    /// it pins in its own button.
    static func strip(for trigger: CompletionTrigger, excluding currentId: String?) -> (suggestions: [CompletionItem], create: CompletionItem?) {
        let suggestions = items(for: trigger, excluding: currentId).filter { if case .create = $0.action { return false }; return true }
        return (suggestions, createItem(for: trigger))
    }

    /// Rows for a trigger: recents first, fuzzy, "Create page…" last (D6).
    static func items(for trigger: CompletionTrigger, excluding currentId: String?) -> [CompletionItem] {
        switch trigger {
        case .slash(_, let query):
            return SlashCommand.matches(query).prefix(12).map {
                CompletionItem(title: $0.title, subtitle: $0.hint, symbol: $0.symbol, action: .slash($0))
            }
        case .date(_, let query):
            return DateQuery.suggestions(for: query).prefix(8).map {
                CompletionItem(title: $0.label, subtitle: $0.iso == $0.label ? "" : $0.detail, symbol: "calendar",
                               action: .date(iso: $0.iso))
            }
        case .link(_, let query):
            let summaries = App.store.summaries().filter { $0.id != currentId && $0.kind != .template }
            let tree = PageTree(summaries)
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
                    scored.append((s, score * 2 + recency))
                } else if let (alias, score) = (aliases[s.id] ?? []).compactMap({ a in FuzzyMatch.score(q, a).map { (a, $0) } }).max(by: { $0.1 < $1.1 }) {
                    // Found by an alias (4-3): the link shows the alias, like Obsidian.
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
                return CompletionItem(title: s.displayTitle, subtitle: tree.locationLabel(of: s),
                                      symbol: s.symbol, tint: s.tint, action: .page(id: s.id, title: s.displayTitle))
            }
            if !q.isEmpty, !summaries.contains(where: { $0.title.compare(q, options: .caseInsensitive) == .orderedSame }) {
                rows.append(CompletionItem(title: "Create page “\(q)”", subtitle: "New page", symbol: "plus",
                                           action: .create(title: q)))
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
            // Synchronous, so `/date` → `@` opens date completion right away.
            if let edit = slashEdit(command, trigger: trigger, textView: textView) { textView.apply(edit) }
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
            textView.apply(TextEdit(range: trigger.range, replacement: insertion, selection: caret..<caret))
        }
        return nil
    }

    /// The edit a slash command makes, from the text view's current text.
    private static func slashEdit(_ command: SlashCommand, trigger: CompletionTrigger, textView: BitTextView) -> TextEdit? {
        let text = textView.markdown as NSString
        guard trigger.range.upperBound <= text.length else { return nil }
        return EditCommands.slash(command, text: text, document: textView.engine.document, trigger: trigger.range)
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
        case .create(let title):
            guard let page = try? await App.store.createPage(title: title, parentId: parentId) else { return nil }
            return PageLink.markdown(id: page.id, title: title.isEmpty ? PageText.untitled : title)
        }
    }

    /// /collection's choices: every collection in every view kind, as the
    /// line each one inserts (a ` ```bit-view ``` ` block, M4).
    struct CollectionChoice {
        let title: String
        let kind: CollectionView.Kind
        let markdown: String
    }

    static func collectionChoices() -> [CollectionChoice] {
        App.store.summaries().filter { $0.kind == .collection }.flatMap { c in
            CollectionView.Kind.allCases.map { kind in
                CollectionChoice(title: "\(c.displayTitle) — \(kind.title)", kind: kind,
                                 markdown: CollectionEmbed.markdown(collection: c.id, view: kind.rawValue))
            }
        }
    }
}
