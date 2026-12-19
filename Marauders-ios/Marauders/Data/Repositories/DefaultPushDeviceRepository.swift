//
//  DefaultPushDeviceRepository.swift
//  Marauders
//

import Foundation

struct DefaultPushDeviceRepository: PushDeviceRepository {
    private let apiClient: PushDeviceAPIClient

    init(apiClient: PushDeviceAPIClient) {
        self.apiClient = apiClient
    }

    func register(token: String, environment: PushEnvironment) async throws {
        try await apiClient.register(token: token, environment: environment)
    }

    func unregister(token: String) async throws {
        try await apiClient.unregister(token: token)
    }
}
