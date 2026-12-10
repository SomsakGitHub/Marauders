//
//  SetReadyForSexUseCase.swift
//  Marauders
//

import Foundation

struct SetReadyForSexUseCase {
    private let repository: UserProfileRepository

    init(repository: UserProfileRepository) {
        self.repository = repository
    }

    /// Turns the signed-in user's "ready for sex" status on or off and returns the status as the server has it afterwards.
    func execute(_ isReady: Bool) async throws -> Bool {
        try await repository.setReadyForSex(isReady)
    }
}
