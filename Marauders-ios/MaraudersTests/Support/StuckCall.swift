//
//  StuckCall.swift
//  MaraudersTests
//

import Foundation

/// A call that is never answered, as far as the code under test can tell: it ignores cancellation, the way a request
/// the system has lost does. `release()` lets every stuck call go, and so does `backstop` on its own, so a test of code
/// that does NOT give up on such a call fails in seconds, with a message, instead of hanging the whole run.
actor StuckCall {
    private let backstop: Duration
    private var isReleased = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var backstopTimer: Task<Void, Never>?

    init(backstop: Duration = .seconds(5)) {
        self.backstop = backstop
    }

    /// Returns when the call is let go. Cancelling the task that waits here changes nothing.
    func hold() async {
        if isReleased { return }
        if backstopTimer == nil {
            backstopTimer = Task {
                try? await Task.sleep(for: backstop)
                release()
            }
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        isReleased = true
        backstopTimer?.cancel()
        backstopTimer = nil
        for waiter in waiters { waiter.resume() }
        waiters = []
    }
}
