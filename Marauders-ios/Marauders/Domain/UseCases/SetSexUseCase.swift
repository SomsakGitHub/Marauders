//
//  SetSexUseCase.swift
//  Marauders
//

import Foundation

struct SetSexUseCase {
    private let repository: UserProfileRepository

    init(repository: UserProfileRepository) {
        self.repository = repository
    }

    /// Picks the sex the signed-in user's profile shows, or takes it off with nil, and returns it as the server has it
    /// afterwards.
    func execute(_ sex: ProfileSex?) async throws -> ProfileSex? {
        try await repository.setSex(sex)
    }
}
