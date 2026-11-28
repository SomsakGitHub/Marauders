//
//  UITestReportRepository.swift
//  Marauders
//

import Foundation

/// Reports for UI tests — no network. Every report is taken and remembered. With `failsOnce` the first call fails the way
/// an unreachable Worker does (`ModerationError.serverError(503)`), so a test can see the sheet's error and "Try Again",
/// and then send the same report again.
final class UITestReportRepository: ReportRepository, @unchecked Sendable {
    private let failsOnce: Bool
    /// Every report that reached the repository, in order, the one that failed included.
    private(set) var submissions: [ReportSubmission] = []

    init(failsOnce: Bool) {
        self.failsOnce = failsOnce
    }

    func report(_ submission: ReportSubmission) async throws -> ReportReceipt {
        submissions.append(submission)
        if failsOnce, submissions.count == 1 {
            throw ModerationError.serverError(503)
        }
        return ReportReceipt(blocked: submission.alsoBlock)
    }
}
