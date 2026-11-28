//
//  UserBlockRepository.swift
//  Marauders
//

import Foundation

protocol UserBlockRepository: Sendable {
    /// Blocks the account with `handle`, or takes the block back, as the signed-in viewer. Both are safe to repeat.
    func setBlocked(_ blocked: Bool, handle: String) async throws

    /// The accounts the viewer has blocked, newest block first.
    func blockedAccounts() async throws -> [BlockedAccount]
}
