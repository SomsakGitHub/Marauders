//
//  LoadEveryoneLocationsUseCase.swift
//  Marauders
//

import Foundation

/// The people an admin's map adds to their friends' pins: everyone who shares their location and has agreed that admins
/// see it.
struct LoadEveryoneLocationsUseCase: Sendable {
    private let repository: LocationSharingRepository

    init(repository: LocationSharingRepository) {
        self.repository = repository
    }

    func execute() async throws -> EveryoneLocations {
        try await repository.everyoneLocations()
    }
}
