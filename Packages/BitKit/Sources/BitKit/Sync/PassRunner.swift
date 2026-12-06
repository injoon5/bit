import Foundation

/// Runs a pass of work (a share upload) after changes settle, and never cancels one that
/// is running: a change during a pass asks for one more pass after it (cancelling would
/// abort an upload in flight). A pass that reports it isn't done is tried again with
/// backoff, doubling from `firstRetry` up to `maxRetry`.
@MainActor
public final class PassRunner {
    public typealias Work = @MainActor () async -> Bool

    let debounce: Duration
    let firstRetry: Duration
    let maxRetry: Duration
    let work: Work

    private var running: Task<Void, Never>?
    private var waiting: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var again = false
    private var retryDelay: Duration
    /// The last pass left work undone (a retry is scheduled).
    public private(set) var isBehind = false

    public init(debounce: Duration, firstRetry: Duration, maxRetry: Duration, work: @escaping Work) {
        self.debounce = debounce
        self.firstRetry = firstRetry
        self.maxRetry = maxRetry
        self.work = work
        retryDelay = firstRetry
    }

    /// Something changed: one pass once changes stop for `debounce`.
    public func changed() {
        waiting?.cancel()
        waiting = Task { [weak self, debounce] in
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled else { return }
            self?.run()
        }
    }

    /// A pass now (or one more after the running one), skipping the debounce and the backoff.
    public func run() {
        guard running == nil else { again = true; return }
        retry?.cancel()
        running = Task { [weak self] in
            guard let self else { return }
            var done = true
            repeat {
                again = false
                done = await work()
            } while again
            running = nil
            finished(done)
        }
    }

    /// Waits for a running pass, then runs one more and waits for it (going to sleep).
    public func flush() async {
        waiting?.cancel()
        if let running { await running.value }
        run()
        if let running { await running.value }
    }

    /// The network is back: a pass that is behind runs now with the backoff reset.
    public func retryNow() {
        guard isBehind else { return }
        retryDelay = firstRetry
        run()
    }

    private func finished(_ done: Bool) {
        isBehind = !done
        guard !done else { retryDelay = firstRetry; return }
        let delay = retryDelay
        retryDelay = min(retryDelay * 2, maxRetry)
        retry = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.run()
        }
    }
}
