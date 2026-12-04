//
//  FakeTranscriber.swift
//  MaraudersTests
//

import Foundation
import Synchronization

@testable import Marauders

/// A transcriber whose answers the test controls. Each call takes the next scripted reply; one that waits is parked until
/// the test releases it. With no reply scripted a call waits, so nothing lands on a card that a test did not plan for.
final class FakeTranscriber: VoiceTranscribing {
    struct Call: Sendable {
        let recording: ChatVoiceRecording
        let languageCode: String
        let installingPack: Bool
        let progress: @Sendable (Double) -> Void
    }

    enum Reply: Sendable {
        case answers(VoiceTranscriptionOutcome)
        /// Waits until `release`, and does not notice a cancellation: a transcriber that cannot be trusted to stop.
        case waits
        /// Waits until `release`, and answers `.failed` as soon as it is cancelled, as the real one does after its own
        /// cleanup.
        case waitsAndFailsWhenCancelled
    }

    private struct State {
        var calls: [Call] = []
        var replies: [Reply] = []
        var parked: [Int: CheckedContinuation<VoiceTranscriptionOutcome, Never>] = [:]
        var released: [Int: VoiceTranscriptionOutcome] = [:]
        var cancelled: Set<Int> = []
    }

    private let state = Mutex(State())

    deinit {
        releaseEverything()
    }

    var calls: [Call] { state.withLock { $0.calls } }

    /// Whether the task of the call was cancelled, whether or not the call took any notice.
    func wasCancelled(call index: Int) -> Bool {
        state.withLock { $0.cancelled.contains(index) }
    }

    /// The replies of the next calls, after the ones that are still waiting to be used.
    func script(_ replies: Reply...) {
        state.withLock { $0.replies.append(contentsOf: replies) }
    }

    /// Lets the parked call answer. A call that has not parked yet answers as soon as it does.
    func release(call index: Int, with outcome: VoiceTranscriptionOutcome) {
        let parked = state.withLock { state -> CheckedContinuation<VoiceTranscriptionOutcome, Never>? in
            guard let parked = state.parked.removeValue(forKey: index) else {
                state.released[index] = outcome
                return nil
            }
            return parked
        }
        parked?.resume(returning: outcome)
    }

    /// Lets every call that is still waiting answer `.failed`, so that none leaks its continuation.
    func releaseEverything() {
        let leftovers = state.withLock { state -> [CheckedContinuation<VoiceTranscriptionOutcome, Never>] in
            let parked = Array(state.parked.values)
            state.parked = [:]
            return parked
        }
        for continuation in leftovers {
            continuation.resume(returning: .failed)
        }
    }

    /// Reports install progress through the call's own closure, from whatever thread this runs on.
    func report(_ fraction: Double, call index: Int) {
        let progress = state.withLock { $0.calls[index].progress }
        progress(fraction)
    }

    func transcribe(
        _ recording: ChatVoiceRecording, languageCode: String, installingPack: Bool,
        progress: @escaping @Sendable (Double) -> Void
    ) async -> VoiceTranscriptionOutcome {
        let (index, reply) = state.withLock { state -> (Int, Reply) in
            let index = state.calls.count
            state.calls.append(
                Call(
                    recording: recording, languageCode: languageCode, installingPack: installingPack,
                    progress: progress))
            return (index, state.replies.isEmpty ? .waits : state.replies.removeFirst())
        }
        switch reply {
        case .answers(let outcome):
            return outcome
        case .waits:
            return await withTaskCancellationHandler {
                await park(index, honouringCancellation: false)
            } onCancel: {
                noteCancellation(of: index, answering: false)
            }
        case .waitsAndFailsWhenCancelled:
            return await withTaskCancellationHandler {
                await park(index, honouringCancellation: true)
            } onCancel: {
                noteCancellation(of: index, answering: true)
            }
        }
    }

    private func park(_ index: Int, honouringCancellation: Bool) async -> VoiceTranscriptionOutcome {
        await withCheckedContinuation { continuation in
            let early = state.withLock { state -> VoiceTranscriptionOutcome? in
                if let released = state.released.removeValue(forKey: index) { return released }
                if honouringCancellation, state.cancelled.contains(index) { return .failed }
                state.parked[index] = continuation
                return nil
            }
            if let early { continuation.resume(returning: early) }
        }
    }

    /// The call's task was cancelled. A call that honours it answers `.failed` at once; one that does not goes on waiting.
    private func noteCancellation(of index: Int, answering: Bool) {
        let parked = state.withLock { state -> CheckedContinuation<VoiceTranscriptionOutcome, Never>? in
            state.cancelled.insert(index)
            return answering ? state.parked.removeValue(forKey: index) : nil
        }
        parked?.resume(returning: .failed)
    }
}
