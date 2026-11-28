//
//  UITestUserBlockRepository.swift
//  Marauders
//

import Foundation

/// In-memory blocks for UI tests — no network. It behaves like the Worker's list: a block adds the account at the top
/// (once), an unblock takes it off, and `blockedAccounts()` answers newest first. `blocked` is the list at launch.
final class UITestUserBlockRepository: UserBlockRepository, @unchecked Sendable {
    private var accounts: [BlockedAccount]

    init(blocked: [BlockedAccount] = []) {
        accounts = blocked
    }

    func setBlocked(_ blocked: Bool, handle: String) async throws {
        let normalized = UserHandle.normalized(handle)
        if blocked {
            guard !accounts.contains(where: { $0.id == normalized }) else { return }
            accounts.insert(BlockedAccount(handle: normalized, avatarURL: nil), at: 0)
        } else {
            accounts.removeAll { $0.id == normalized }
        }
    }

    func blockedAccounts() async throws -> [BlockedAccount] {
        accounts
    }
}
