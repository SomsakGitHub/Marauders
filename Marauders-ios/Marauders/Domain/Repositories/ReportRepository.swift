//
//  ReportRepository.swift
//  Marauders
//

import Foundation

protocol ReportRepository: Sendable {
    /// Reports a clip, a comment or a person as the signed-in viewer. Safe to repeat: the Worker keeps one report for
    /// each reporter and target and answers a repeat as it answered the first. The receipt says whether the owner of the
    /// target is blocked as a result.
    func report(_ submission: ReportSubmission) async throws -> ReportReceipt
}
