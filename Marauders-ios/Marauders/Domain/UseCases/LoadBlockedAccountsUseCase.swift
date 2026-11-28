//
//  LoadBlockedAccountsUseCase.swift
//  Marauders
//

import Foundation

struct LoadBlockedAccountsUseCase: Sendable {
    private let repository: UserBlockRepository

    init(repository: UserBlockRepository) {
        self.repository = repository
    }

    /// The accounts the viewer has blocked, newest block first.
    func execute() async throws -> [BlockedAccount] {
        try await repository.blockedAccounts()
    }
}
