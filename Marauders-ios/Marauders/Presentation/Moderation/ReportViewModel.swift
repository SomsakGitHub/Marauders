//
//  ReportViewModel.swift
//  Marauders
//

import Foundation
import Observation

/// What a report sheet is opened for: the clip, the comment or the person, and the account that owns it.
struct ReportRoute: Identifiable, Equatable {
    let target: ReportTarget
    /// The account the "Also block" switch would block; nil when the target has none (a clip with no owner account), so
    /// there is nobody to block and no switch to offer.
    let ownerHandle: String?

    /// The target's id, or the normalized handle of a person: one sheet per target.
    var id: String {
        switch target {
        case .clip(let id), .comment(let id): id.uuidString
        case .user(let handle): UserHandle.normalized(handle)
        }
    }
}

/// One report sheet, from the first look to the last word: the viewer picks a reason, may write a note and may turn on
/// the block, and one tap sends one request. Nothing leaves the screen until the Worker has taken the report, and a
/// request that failed leaves the sheet as it was, to try again.
@MainActor
@Observable
final class ReportViewModel {
    enum Phase: Equatable {
        case editing
        case sending
        /// The words the person is shown; they can send again from here.
        case failed(String)
        /// The report was taken (or what it was about is already gone): what it did, which was handed to `apply`.
        case finished(ModerationOutcome)
        /// The Worker answered after the viewer who sent the report was gone (`isCurrent` said no): nothing was applied
        /// and nothing is told to the screen, which belongs to the next viewer now. The sheet just closes.
        case discarded
    }

    let route: ReportRoute
    /// Nil until the viewer picks one: a report needs a reason.
    var reason: ReportReason?
    /// What the viewer has typed. The trimmed note is what is sent, and the Worker refuses one over
    /// `ModerationRules.noteLimit`, so the sheet does not send one.
    var note = ""
    /// The "Also block" switch. It starts on for a person and off for a clip or a comment (reporting one clip should not
    /// silently block its author), and it is only sent when `offersBlock`.
    var alsoBlock: Bool
    private(set) var phase: Phase = .editing

    private let report: ReportContentUseCase
    /// Whether the viewer who opened the sheet is still the one there is. It has no default: a sheet made without an
    /// answer would apply what it learned to whoever is there.
    private let isCurrent: () -> Bool
    private let apply: (ModerationOutcome) -> Void

    init(
        route: ReportRoute, report: ReportContentUseCase, isCurrent: @escaping () -> Bool,
        apply: @escaping (ModerationOutcome) -> Void
    ) {
        self.route = route
        self.report = report
        self.isCurrent = isCurrent
        self.apply = apply
        if case .user = route.target {
            alsoBlock = true
        } else {
            alsoBlock = false
        }
    }

    /// Whether the target has an owner account the report can block.
    var offersBlock: Bool { route.ownerHandle != nil }

    /// The note as it will be sent, counted in Unicode scalars like the Worker counts it.
    var noteCount: Int {
        ModerationRules.normalizedNote(note).map(ModerationRules.noteLength) ?? 0
    }

    var isOverLimit: Bool { noteCount > ModerationRules.noteLimit }

    /// A reason is chosen, the note fits and no request is out. A report that was taken is not sent a second time.
    var canSend: Bool {
        guard reason != nil, !isOverLimit else { return false }
        switch phase {
        case .editing, .failed: return true
        case .sending, .finished, .discarded: return false
        }
    }

    /// Sends the report. A second call while the first is out sends nothing, so a double tap is one request.
    func send() async {
        guard canSend, let reason else { return }
        phase = .sending
        let submission = ReportSubmission(
            target: route.target, reason: reason, note: note, alsoBlock: alsoBlock && offersBlock)
        do {
            let receipt = try await report.execute(submission)
            finish(with: outcome(for: receipt))
        } catch ModerationError.notFound {
            // Not an error to the person: what they reported is already gone, or a block hides it. It leaves the screen.
            finish(with: notFoundOutcome)
        } catch {
            AppLog.warning("moderation", "report failed: \(error.localizedDescription)")
            phase = .failed(String(localized: "Couldn't send your report. Please try again."))
        }
    }

    /// Hands the outcome to `apply` and finishes the sheet, unless the viewer who sent the report is gone: the answer is
    /// theirs, and what it says to hide is not the next viewer's to lose, nor is the screen the sheet was opened from.
    private func finish(with outcome: ModerationOutcome) {
        guard isCurrent() else {
            phase = .discarded
            return
        }
        apply(outcome)
        phase = .finished(outcome)
    }

    /// What the Worker's answer takes off the screen. A report hides its clip or comment for the reporter and a person
    /// not at all (a person is hidden by the block, which the Worker says whether it made).
    private func outcome(for receipt: ReportReceipt) -> ModerationOutcome {
        if receipt.blocked, let owner = route.ownerHandle {
            return ModerationOutcome(
                effects: reportedItem + [.account(owner)],
                banner: String(localized: "Thanks. We blocked \(owner) and will review it."))
        }
        if case .user = route.target {
            return ModerationOutcome(effects: [], banner: String(localized: "Thanks. We'll review it."))
        }
        return ModerationOutcome(
            effects: reportedItem, banner: String(localized: "Thanks. We hid this for you and will review it."))
    }

    /// A target the Worker did not find: the clip or comment, or the person, goes.
    private var notFoundOutcome: ModerationOutcome {
        let effects: [ModerationEffect]
        if case .user(let handle) = route.target {
            effects = [.account(handle)]
        } else {
            effects = reportedItem
        }
        return ModerationOutcome(effects: effects, banner: String(localized: "That's no longer available."))
    }

    /// The clip or comment the report is about; none for a person, who is no item of their own.
    private var reportedItem: [ModerationEffect] {
        switch route.target {
        case .clip(let id): [.clip(id)]
        case .comment(let id): [.comment(id)]
        case .user: []
        }
    }
}
