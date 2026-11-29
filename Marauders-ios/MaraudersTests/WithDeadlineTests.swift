//
//  WithDeadlineTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// `withDeadline` is what keeps a request that nobody answers from holding a spinner on for good. The cases that matter
/// are the ones where the operation misbehaves, so most of them use a call that ignores cancellation.
@Suite
struct WithDeadlineTests {
    /// Short enough to keep a test quick, long enough that a loaded machine does not cut a healthy operation.
    private static let shortDeadline = Duration.milliseconds(100)
    /// What a test allows for a deadline, or a cancellation, to be noticed. A `StuckCall` lets go by itself after 5 s,
    /// so a call that waited for it is told apart from one that did not.
    private static let promptly = Duration.seconds(2)

    @Test func anOperationThatFinishesInTimeGivesItsValue() async throws {
        let value = try await withDeadline(.seconds(30)) { 42 }

        #expect(value == 42)
    }

    @Test func anOperationThatFailsInTimeKeepsItsOwnError() async {
        await #expect(throws: StubError.feedFailed) {
            try await withDeadline(.seconds(30)) { () async throws -> Int in throw StubError.feedFailed }
        }
    }

    @Test func anOperationThatOverrunsEndsWithTheDeadlineError() async {
        let started = ContinuousClock.now

        await #expect(throws: DeadlineExceededError()) {
            try await withDeadline(Self.shortDeadline) { () async throws -> Int in
                try await Task.sleep(for: .seconds(5))
                return 1
            }
        }

        #expect(started.duration(to: .now) < Self.promptly)
    }

    /// A request the system has lost does not answer to cancellation either. A structured task group would wait for it
    /// to finish before it returned, so the deadline would never be noticed.
    @Test func anOperationThatIgnoresCancellationDoesNotHoldTheDeadlineBack() async {
        let stuck = StuckCall()
        let started = ContinuousClock.now

        await #expect(throws: DeadlineExceededError()) {
            try await withDeadline(Self.shortDeadline) { () async throws -> Int in
                await stuck.hold()
                return 1
            }
        }

        #expect(started.duration(to: .now) < Self.promptly, "the wait went on for the call that was stuck")
        await stuck.release()
    }

    /// When the screen goes away its request has to stop too, and the caller must not wait for the deadline.
    @Test func cancellingTheCallerCancelsTheOperationAndEndsTheWaitAtOnce() async {
        let probe = CancellationProbe()
        let caller = Task {
            try await withDeadline(.seconds(30)) { () async throws -> Int in
                try await probe.runUntilCancelled()
            }
        }
        await probe.waitUntilRunning()
        let started = ContinuousClock.now

        caller.cancel()
        let outcome = await caller.result

        #expect(started.duration(to: .now) < Self.promptly, "the caller went on waiting after it was cancelled")
        #expect(throws: CancellationError.self) { try outcome.get() }
        var operationWasCancelled = false
        for _ in 0..<200 {
            operationWasCancelled = await probe.sawCancellation
            if operationWasCancelled { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(operationWasCancelled, "the operation was left running after its caller was cancelled")
    }
}

/// An operation that runs until its task is cancelled, and remembers whether it was.
private actor CancellationProbe {
    private(set) var sawCancellation = false
    private var isRunning = false
    private var runningWaiter: CheckedContinuation<Void, Never>?

    func runUntilCancelled() async throws -> Int {
        isRunning = true
        runningWaiter?.resume()
        runningWaiter = nil
        do {
            try await Task.sleep(for: .seconds(60))
        } catch {
            sawCancellation = true
            throw error
        }
        return 1
    }

    func waitUntilRunning() async {
        if isRunning { return }
        await withCheckedContinuation { runningWaiter = $0 }
    }
}
