//
//  SetUserBlockUseCase.swift
//  Marauders
//

import Foundation

struct SetUserBlockUseCase: Sendable {
    private let repository: UserBlockRepository

    init(repository: UserBlockRepository) {
        self.repository = repository
    }

    func execute(handle: String, blocked: Bool) async throws {
        try await repository.setBlocked(blocked, handle: handle)
    }
}
