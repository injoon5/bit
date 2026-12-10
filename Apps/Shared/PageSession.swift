import Foundation
import BitKit
import BitTextKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - Editor ↔ store

/// Binds one open page to a `BitTextView`.
///
/// - Edits are saved 0.5 s after typing stops (and on close), through the
///   store, so every save is also an outbox op.
/// - The page is observed. A change made elsewhere (another window, a rename,
///   a task ticked in the agenda) is merged into the open text per paragraph
///   (`ParagraphMerge`, base = the last saved body), so neither side loses a
///   keystroke. Nothing is applied while Korean IME is composing. A save
///   coming back is ours, even after a newer save went out (`SaveEchoes`).
/// - A day with no page yet (`Store.dailyDraft`) opens unsaved, with the
///   template's text: its first edit makes it (the store's `modify`); leaving
///   it untouched writes nothing. Its page arriving from elsewhere merges in
///   as any change does (base: the template's text).
final class PageSession {

    let pageId: String
    private(set) var page: Page?
    private weak var textView: BitTextView?
    private var observation: StoreObservation?
    /// The body as of the last save, load or merge, and the saves on their way back.
    private var echoes = SaveEchoes(loaded: "")
    private var saveTimer: Timer?
    private var pendingRemote: Page?
    private var retryTimer: Timer?
    /// Called when the page row changes (title, icon, settings…).
    var pageChanged: ((Page?) -> Void)?
    /// An unsaved day to make recent once its page exists.
    private var recentWhenMade = false

    init(pageId: String, textView: BitTextView, touchRecent: Bool = true) {
        self.pageId = pageId
        self.textView = textView
        page = App.store.pageOrUnsavedDay(pageId)
        echoes = SaveEchoes(loaded: page?.body ?? "")
        // Folded headings come back on this device for this page (never synced).
        textView.load(echoes.lastSaved, foldKey: pageId)
        if touchRecent { becomeRecent() }
        observation = App.store.observePage(pageId) { [weak self] page in self?.observed(page) }
        Self.open.add(self)
    }

    /// Every session not yet closed, in every window.
    private static let open = NSHashTable<PageSession>.weakObjects()

    /// Saves every open page and journal day (quitting, resigning active, going to the background).
    static func saveAll() {
        for session in open.allObjects { session.save() }
    }

    deinit {
        MainActor.assumeIsolated {
            saveTimer?.invalidate()
            retryTimer?.invalidate()
        }
    }

    func textChanged() {
        // An edit while the app isn't active (dictation, an agent, a test via
        // Accessibility) saves right away: a background app's timers are
        // throttled, and the edit should sync now, not when the app wakes.
        #if os(macOS)
        if !NSApp.isActive { save(); return }
        #endif
        saveTimer?.invalidate()
        saveTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.save() }
        }
    }

    /// Saves now if there are unsaved edits (closing, switching pages, backgrounding).
    func save() {
        _ = write()
    }

    /// Saves unsaved edits and returns once they are in the store (before a
    /// revert, so the restore is ordered after them).
    func saveAndWait() async {
        await write()?.value
    }

    /// Every session's body writes, one after another: the last one done
    /// means all are (quitting, going to the background).
    private static var lastWrite: Task<Void, Never>?
    private static var writesInFlight = 0

    /// True while a save is on its way to the store.
    static var isWriting: Bool { writesInFlight > 0 }

    /// Returns once every save made so far is in the store.
    static func writesFinished() async {
        await lastWrite?.value
    }

    private func write() -> Task<Void, Never>? {
        saveTimer?.invalidate()
        saveTimer = nil
        guard let text = textView?.markdown else { return nil }
        let body = PageText.normalizedBody(text)
        guard body != echoes.lastSaved else { return nil }
        let previous = echoes.lastSaved
        echoes.saving(body)
        let id = pageId, before = Self.lastWrite
        Self.writesInFlight += 1
        let task = Task { [weak self] in
            defer { Self.writesInFlight -= 1 }
            await before?.value
            do {
                try await App.store.updateBody(id, body: text)
            } catch {
                print("bit: couldn't save \(id): \(error)")
                // Still unsaved: the next save writes it again.
                self?.echoes.failed(body, previous: previous)
            }
        }
        Self.lastWrite = task
        return task
    }

    /// Saves, then brings back a kept version (it arrives as a change made elsewhere).
    func revert(to revision: Int64) async {
        await saveAndWait()
        try? await App.store.restoreRevision(pageId, revision: revision)
    }

    func close() {
        save()
        Self.open.remove(self)
        observation?.cancel()
        observation = nil
    }

    /// Makes it a recent page: now, or for an unsaved day once its page exists (its
    /// first edit), so stepping through days leaves Recents alone.
    func becomeRecent() {
        if App.store.unsavedDay(pageId) == nil {
            RecentPages.touch(pageId)
        } else {
            recentWhenMade = true
        }
    }

    private func observed(_ row: Page?) {
        // Still an unsaved day: no page to follow yet.
        if let day = App.store.unsavedDay(pageId) {
            page = day
            pageChanged?(day)
            return
        }
        if recentWhenMade, row != nil {
            recentWhenMade = false
            RecentPages.touch(pageId)
        }
        self.page = row
        pageChanged?(row)
        guard let page = row, let textView else { return }
        let current = textView.markdown
        if echoes.isOurs(page.body) || page.body == PageText.normalizedBody(current) { return }
        // Changed elsewhere.
        if textView.isComposing {
            pendingRemote = page
            retryTimer?.invalidate()
            retryTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let p = self.pendingRemote else { return }
                    self.pendingRemote = nil
                    self.observed(p)
                }
            }
            return
        }
        let merged = echoes.merge(page.body, into: current)
        if merged.conflicts > 0 {
            let id = pageId, loser = page.body
            Task { try? await App.store.addRevision(id, body: loser, reason: .conflict) }
        }
        textView.applyExternalText(merged.text)
        if PageText.normalizedBody(merged.text) != page.body { textChanged() }
    }
}
