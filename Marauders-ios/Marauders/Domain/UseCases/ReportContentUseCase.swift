//
//  ReportContentUseCase.swift
//  Marauders
//

import Foundation

struct ReportContentUseCase: Sendable {
    private let repository: ReportRepository

    init(repository: ReportRepository) {
        self.repository = repository
    }

    /// Sends the report with its note trimmed (a blank note is no note) and everything else as it came. A note over
    /// `ModerationRules.noteLimit` is not cut: the Worker refuses it (`ModerationError.refused`).
    func execute(_ submission: ReportSubmission) async throws -> ReportReceipt {
        try await repository.report(
            ReportSubmission(
                target: submission.target,
                reason: submission.reason,
                note: submission.note.flatMap(ModerationRules.normalizedNote),
                alsoBlock: submission.alsoBlock
            )
        )
    }
}
