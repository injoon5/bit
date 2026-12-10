import Foundation
import BitKit

/// What a page's footer shows, on both platforms (Q-G): a daily
/// note's "Due today", the pages linking here, and where this page is
/// mentioned without a link. The footer views only draw `Content`.
@MainActor
final class PageFooterModel {
    struct Content: Equatable {
        /// A daily note's agenda without the tasks written in the note itself
        /// (they're on the page already); nil on other pages.
        var agenda: [TaskItem]?
        var backlinks: [Backlink] = []
        var mentions: [Mention] = []
        /// The mentions row is open (it starts collapsed: pull, not push).
        var mentionsExpanded = false

        var isEmpty: Bool { backlinks.isEmpty && (agenda?.isEmpty ?? true) && mentions.isEmpty }

        static let agendaTitle = "Due today"
        /// Backlinks listed; the header counts the pages.
        static let backlinkRows = 30
        /// Mentions listed; the header counts them all.
        #if os(macOS)
        static let mentionRows = 20
        #else
        static let mentionRows = 30
        #endif

        /// Agenda tasks listed; past them one row, "N more in Tasks",
        /// opens Tasks. The header still counts them all.
        static let agendaRows = 30

        /// The agenda's rows shown, the first `agendaRows`.
        var agendaShown: ArraySlice<TaskItem> { (agenda ?? []).prefix(Self.agendaRows) }

        /// "12 more in Tasks" past the cap; nil when every task is listed.
        var agendaMore: String? {
            let more = (agenda?.count ?? 0) - Self.agendaRows
            return more > 0 ? "\(more.formatted()) more in Tasks" : nil
        }

        /// "2 of 5": the agenda's tasks done.
        var agendaProgress: String {
            "\(agenda?.filter(\.checked).count ?? 0) of \(agenda?.count ?? 0)"
        }

        /// "Mentioned in 3 pages": pages, not mentions.
        var mentionsTitle: String {
            let pages = Set(mentions.map(\.source.id)).count
            return pages == 1 ? "Mentioned in 1 page" : "Mentioned in \(pages) pages"
        }

        /// "Linked from 3 pages": pages, not links.
        var backlinksTitle: String {
            let pages = Set(backlinks.map(\.source.id)).count
            return pages == 1 ? "Linked from 1 page" : "Linked from \(pages) pages"
        }

        /// "due yesterday" after an overdue task; nil when it isn't overdue.
        static func overdueNote(_ task: TaskItem, today: String = DailyNotes.today()) -> String? {
            guard task.isOverdue(today: today), let due = task.due else { return nil }
            return "due \(DailyNotes.dueWords(due, today: today, midSentence: true))"
        }
    }

    private(set) var content: Content
    private let pageId: String
    private let onChange: (Content) -> Void
    private var observations: [StoreObservation] = []
    private var mentionsTask: Task<Void, Never>?
    private var mentionsTimer: Timer?
    private var pages: [PageSummary]?

    /// The vault's pages, for the subpages under the text: from the
    /// mentions scan's observation, so a page open fetches them once. Gets
    /// the latest right away when set; nothing comes for daily notes and
    /// templates (they list no subpages).
    var onPages: (([PageSummary]) -> Void)? {
        didSet { if let pages { onPages?(pages) } }
    }

    /// Follows `page`'s footer; `onChange` gets every new content (the first
    /// right away).
    init(page: Page, onChange: @escaping (Content) -> Void) {
        pageId = page.id
        self.onChange = onChange
        // The spell checker's vault words follow edits made since the last page opened.
        VaultWordsService.refresh()
        content = Content(agenda: page.kind == .daily ? [] : nil)
        observations.append(App.store.observeBacklinks(page.id, date: page.dailyDate) { [weak self] links in
            self?.content.backlinks = links
            self?.publish()
        })
        // Unlinked mentions: not for daily notes or templates. A scan of
        // the other pages off the main thread, again a second after the
        // vault's pages change (a new page, a title).
        if page.kind != .daily, page.kind != .template {
            observations.append(App.store.observeSummaries { [weak self] summaries in
                guard let self else { return }
                pages = summaries
                onPages?(summaries)
                if mentionsTask == nil { scanMentions() } else { scheduleMentions() }
            })
        }
        // The agenda (hundreds of rows in a big vault) arrives after the page's
        // first frame: it sits below the text (perf audit).
        if let date = page.dailyDate {
            observations.append(App.store.observeAgenda(date, immediately: false) { [weak self] tasks in
                self?.content.agenda = tasks.filter { $0.page.id != page.id }
                self?.publish()
            })
        }
    }

    /// Links a mention (`[[text|p:id]]`); it leaves the list right away.
    func link(_ mention: Mention) {
        content.mentions.removeAll { $0.id == mention.id }
        publish()
        let id = pageId
        Task { try? await App.store.linkMention(mention, to: id) }
    }

    /// Opens or closes the mentions row.
    func toggleMentions() {
        content.mentionsExpanded.toggle()
        publish()
    }

    private func publish() { onChange(content) }

    private func scheduleMentions() {
        mentionsTimer?.invalidate()
        mentionsTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.scanMentions() }
        }
    }

    private func scanMentions() {
        mentionsTask?.cancel()
        let id = pageId
        let store = App.store
        mentionsTask = Task { [weak self] in
            let found = await Task.detached(priority: .utility) { store.unlinkedMentions(of: id) }.value
            guard !Task.isCancelled, let self, found != content.mentions else { return }
            content.mentions = found
            publish()
        }
    }
}
