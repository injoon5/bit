import Foundation
import Testing
@testable import BitKit

/// The live-share pass scheduler: a change never cancels a pass that is uploading (it runs
/// one more after), and a pass that isn't done is retried by itself.
@MainActor
@Suite struct PassRunnerTests {
    final class Log {
        var started = 0
        var finished = 0
        var results: [Bool] = []
    }

    @Test func aChangeDuringAPassRunsOneMoreInsteadOfCancelling() async throws {
        let log = Log()
        let runner = PassRunner(debounce: .milliseconds(20), firstRetry: .seconds(60), maxRetry: .seconds(60)) {
            log.started += 1
            try? await Task.sleep(for: .milliseconds(150))      // a slow upload
            if !Task.isCancelled { log.finished += 1 }
            return true
        }
        runner.changed()
        try await Task.sleep(for: .milliseconds(60))              // the pass is uploading
        runner.changed()
        runner.changed()
        try await Task.sleep(for: .milliseconds(500))
        #expect(log.started == 2 && log.finished == 2)           // never cut short; exactly one more
        #expect(!runner.isBehind)
    }

    @Test func aPassThatIsNotDoneIsRetried() async throws {
        let log = Log()
        let runner = PassRunner(debounce: .milliseconds(10), firstRetry: .milliseconds(40), maxRetry: .milliseconds(80)) {
            log.started += 1
            let done = log.started >= 3                            // offline twice, then back
            log.results.append(done)
            return done
        }
        runner.changed()
        try await Task.sleep(for: .milliseconds(400))
        #expect(log.results == [false, false, true])
        #expect(!runner.isBehind)
    }

    @Test func flushWaitsForTheRunningPassThenRunsAgain() async throws {
        let log = Log()
        let runner = PassRunner(debounce: .seconds(10), firstRetry: .seconds(60), maxRetry: .seconds(60)) {
            log.started += 1
            try? await Task.sleep(for: .milliseconds(50))
            log.finished += 1
            return true
        }
        runner.run()
        await runner.flush()
        #expect(log.started == 2 && log.finished == 2)
    }
}
