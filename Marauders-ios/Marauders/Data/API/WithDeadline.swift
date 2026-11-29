//
//  WithDeadline.swift
//  Marauders
//

import Foundation

/// The operation had not finished when its deadline passed, and the caller stopped waiting for it.
nonisolated struct DeadlineExceededError: Error, Equatable {}

/// Runs `operation` and gives back its result, or throws `DeadlineExceededError` once `deadline` has passed without one.
///
/// The caller never waits for an operation that has overrun: it is cancelled and left behind. That is the point of this
/// function. A request the system has lost is not answered, does not time out, and may ignore its cancellation too, and
/// a task group would wait for every one of its children before it returned. So the operation and the timer are tasks
/// of their own, and the first of them to report wins.
///
/// Cancelling the caller cancels the operation and ends the wait with `CancellationError` at once.
nonisolated func withDeadline<Value: Sendable>(
    _ deadline: Duration,
    operation: @escaping @Sendable () async throws -> Value
) async throws -> Value {
    try Task.checkCancellation()
    // The first outcome stays and later ones are dropped. The stream ends early only when the caller is cancelled.
    let (outcomes, report) = AsyncStream.makeStream(
        of: Result<Value, any Error>.self, bufferingPolicy: .bufferingOldest(1))
    let work = Task {
        do {
            let value = try await operation()
            report.yield(.success(value))
        } catch {
            report.yield(.failure(error))
        }
    }
    let timer = Task {
        do {
            try await Task.sleep(for: deadline)
        } catch {
            return  // cancelled: the operation has finished first
        }
        report.yield(.failure(DeadlineExceededError()))
    }
    defer {
        work.cancel()
        timer.cancel()
    }
    for await outcome in outcomes { return try outcome.get() }
    throw CancellationError()
}
