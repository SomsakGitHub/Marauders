//
//  UITestPushDeviceRepository.swift
//  Marauders
//

import Foundation

/// The Worker's push-device routes for UI tests: no network, and nothing is kept. Both calls take whatever they are
/// given and return, so a UI test never registers a token anywhere.
final class UITestPushDeviceRepository: PushDeviceRepository, @unchecked Sendable {
    func register(token: String, environment: PushEnvironment) async throws {}

    func unregister(token: String) async throws {}
}
