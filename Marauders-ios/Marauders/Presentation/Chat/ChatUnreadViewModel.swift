//
//  ChatUnreadViewModel.swift
//  Marauders
//

import Foundation
import Observation

/// How many conversations are unread: the badge on the Profile tab. One app-wide instance. The 60-second loop and every
/// conversation screen ask for the count (`refresh`), the inbox sets it from its own answer (`set`), and signing out
/// zeroes it (`reset`). Each of them moves one sequence, so an answer that was asked for before a newer one landed, or
/// before the inbox set the count or the viewer signed out, changes nothing when it arrives.
@MainActor
@Observable
final class ChatUnreadViewModel {
    private(set) var count = 0

    /// Given to every request as it goes out, and moved by `set` and `reset`. An answer older than the newest applied
    /// one is dropped.
    @ObservationIgnored private var lastSequence = 0
    @ObservationIgnored private var appliedSequence = 0

    private let load: LoadChatUnreadCountUseCase

    init(load: LoadChatUnreadCountUseCase) {
        self.load = load
    }

    /// Asks for the count. A failure keeps the one shown: a badge that cannot be refreshed is better left as it was
    /// than cleared.
    func refresh() async {
        let sequence = nextSequence()
        do {
            let answer = try await load.execute()
            guard accepts(sequence) else { return }
            count = answer
        } catch {
            // A request that was cancelled (the loop's task ends on every scene-phase change) has not failed.
            if Task.isCancelled { return }
            AppLog.warning("chat", "unread count failed: \(error.localizedDescription)")
        }
    }

    /// The count from the inbox's own answer. A `refresh` still out is dropped when it lands.
    func set(_ count: Int) {
        appliedSequence = nextSequence()
        self.count = count
    }

    /// Back to zero, for a viewer who signs out. A `refresh` still out is dropped when it lands, so it cannot show the
    /// count of the person who left to the one who signs in next.
    func reset() {
        set(0)
    }

    // MARK: - Answers

    private func nextSequence() -> Int {
        lastSequence += 1
        return lastSequence
    }

    /// True when no newer answer was applied, and records this one as the newest applied.
    private func accepts(_ sequence: Int) -> Bool {
        guard sequence > appliedSequence else { return false }
        appliedSequence = sequence
        return true
    }
}
