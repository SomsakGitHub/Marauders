//
//  DefaultReportRepository.swift
//  Marauders
//

import Foundation

struct DefaultReportRepository: ReportRepository {
    private let apiClient: ModerationAPIClient

    init(apiClient: ModerationAPIClient) {
        self.apiClient = apiClient
    }

    func report(_ submission: ReportSubmission) async throws -> ReportReceipt {
        try await apiClient.report(submission)
    }
}
