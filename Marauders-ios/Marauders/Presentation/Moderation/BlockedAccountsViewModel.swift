//
//  BlockedAccountsViewModel.swift
//  Marauders
//

import Foundation
import Observation

/// The Blocked accounts screen of Settings: the accounts the viewer has blocked, newest block first, each with an
/// Unblock. `ModerationViewModel` makes it for the viewer there is when the screen opens. Once that viewer is gone (a
/// sign-out, or another account signing in) it does nothing: a request still out when they go changes nothing when its
/// answer lands (not the list, not the accounts the app hides, not the text), and a new one is not sent, since it would
/// go out under the next viewer's session. The next viewer never sees the list of the one before, or has an unblock
/// applied to their own accounts.
@MainActor
@Observable
final class BlockedAccountsViewModel {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        /// The words the person is shown; they can ask again with `reload()`.
        case failed(String)
    }

    private(set) var state: LoadState = .idle
    /// Newest block first, as the Worker lists them: one row per account.
    private(set) var accounts: [BlockedAccount] = []
    /// Why the last unblock or refresh failed, in the viewer's language. The next one clears it.
    private(set) var errorMessage: String?

    private let loadBlocked: LoadBlockedAccountsUseCase
    private let setBlock: SetUserBlockUseCase
    /// The accounts the app hides for the viewer: one that is unblocked is shown again.
    private let blocked: BlockedHandles
    /// Whether the viewer this model was made for is still the viewer.
    private let isCurrent: () -> Bool
    /// The accounts whose Unblock is out, by `UserHandle.normalized`: a second tap on one of them sends nothing.
    private var unblocking: Set<String> = []

    init(
        loadBlocked: LoadBlockedAccountsUseCase,
        setBlock: SetUserBlockUseCase,
        blocked: BlockedHandles,
        isCurrent: @escaping () -> Bool
    ) {
        self.loadBlocked = loadBlocked
        self.setBlock = setBlock
        self.blocked = blocked
        self.isCurrent = isCurrent
    }

    /// Whether the Unblock of `account` is out, so its row can show that it is.
    func isUnblocking(_ account: BlockedAccount) -> Bool {
        unblocking.contains(account.id)
    }

    /// Whether the viewer this model was made for is still the viewer. A view that reads it in its body is updated when
    /// they go: `ModerationViewModel` observes the count of viewers it answers from.
    var viewerIsCurrent: Bool { isCurrent() }

    func loadIfNeeded() async {
        guard state == .idle else { return }
        await reload()
    }

    /// Asks for the list again. A list that is already showing stays on screen while it refreshes, and stays as it is
    /// when the refresh fails, with a text that says so.
    func reload() async {
        guard isCurrent() else { return }
        errorMessage = nil
        if state != .loaded { state = .loading }
        do {
            let list = try await loadBlocked.execute()
            guard isCurrent() else { return }
            accounts = list
            state = .loaded
        } catch {
            guard isCurrent() else { return }
            // A load that was cancelled (SwiftUI cancels the task that started it when the viewer leaves the screen)
            // has not failed. A screen with no list yet goes back to waiting, so showing it again loads it.
            if Task.isCancelled {
                if state == .loading { state = .idle }
                return
            }
            AppLog.warning("moderation", "blocked accounts load failed: \(error.localizedDescription)")
            let message = String(localized: "Couldn't load this list")
            if state == .loaded { errorMessage = message } else { state = .failed(message) }
        }
    }

    /// Takes the block back. The row goes when the Worker has taken it, and when it says the account is gone (404):
    /// either way no block is left. Any other answer keeps the row and says so. A second tap while the first is out
    /// sends nothing.
    func unblock(_ account: BlockedAccount) async {
        guard isCurrent() else { return }
        let key = account.id
        guard unblocking.insert(key).inserted else { return }
        defer { unblocking.remove(key) }
        errorMessage = nil
        do {
            try await setBlock.execute(handle: account.handle, blocked: false)
            guard isCurrent() else { return }
            remove(account)
        } catch ModerationError.notFound {
            guard isCurrent() else { return }
            remove(account)
        } catch {
            guard isCurrent() else { return }
            AppLog.warning("moderation", "unblock failed: \(error.localizedDescription)")
            errorMessage = String(localized: "Couldn't unblock \(account.handle). Please try again.")
        }
    }

    /// Takes the row off and shows the account to the viewer again wherever the app hides it.
    private func remove(_ account: BlockedAccount) {
        accounts.removeAll { $0.id == account.id }
        blocked.unhide(account.handle)
    }
}
