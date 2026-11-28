//
//  ModerationViewModel.swift
//  Marauders
//

import Foundation
import Observation
import SwiftUI

/// Something a report or a block takes off the screen.
enum ModerationEffect: Equatable {
    case clip(UUID)
    case comment(UUID)
    /// A person, by handle, with their clips, comments and place on the map.
    case account(String)
}

/// What a report or a block did: what leaves the screen, and the words that tell the viewer.
struct ModerationOutcome: Equatable {
    let effects: [ModerationEffect]
    /// Already in the viewer's language.
    let banner: String
}

/// Who a block alert asks about.
struct BlockRoute: Identifiable, Equatable {
    let handle: String

    /// The normalized handle: one alert per person.
    var id: String { UserHandle.normalized(handle) }
}

/// What the viewer's reports and blocks do to the screens, and the banner that says so. A report sheet and a block hand it
/// their outcome; it hides the people, tells the screens that show clips and people, and shows the banner for a few
/// seconds. It has no callback for a comment: the list that shows comments drops the row from the same outcome.
@MainActor
@Observable
final class ModerationViewModel {
    /// What the viewer was last told, while it is up.
    private(set) var banner: String?

    /// Told the id of each clip a report hid, so the feed, the map and the saved copy let it go. Set by the composition
    /// root.
    @ObservationIgnored var onClipHidden: (UUID) -> Void = { _ in }
    /// Told the handle of each person a block or a report hid, so every screen that shows them lets them go. Set by the
    /// composition root.
    @ObservationIgnored var onAccountBlocked: (String) -> Void = { _ in }

    private let report: ReportContentUseCase
    private let setBlock: SetUserBlockUseCase
    /// Lists the accounts the viewer has blocked, for the screen that unblocks them. It is kept here with `setBlock` and
    /// `blocked`, which that screen needs too, and is not read by anything else.
    private let loadBlocked: LoadBlockedAccountsUseCase
    private let blocked: BlockedHandles
    private let bannerDuration: Duration
    /// Takes the banner down when its time is up. A newer banner ends it and starts its own.
    @ObservationIgnored private var bannerTimer: Task<Void, Never>?
    /// Counts the resets. A block takes the count when its request is sent, a report sheet and the Blocked accounts
    /// screen when they are made: if `reset()` has moved it on by the time an answer lands, the answer belongs to the
    /// viewer before and changes nothing. Observed, so that the screen made for one viewer (Blocked accounts) is
    /// updated, and closes, when the count moves on.
    private var generation = 0

    init(
        report: ReportContentUseCase,
        setBlock: SetUserBlockUseCase,
        loadBlocked: LoadBlockedAccountsUseCase,
        blocked: BlockedHandles,
        bannerDuration: Duration = .seconds(4)
    ) {
        self.report = report
        self.setBlock = setBlock
        self.loadBlocked = loadBlocked
        self.blocked = blocked
        self.bannerDuration = bannerDuration
    }

    /// A report sheet for `route`, whose outcome comes back here, unless a `reset()` came first: the sheet was made for the
    /// viewer before, so its answer is neither applied here nor told to the screen that opened it (the sheet's phase
    /// becomes `.discarded` and it closes). The count is taken now, when the sheet is made, not when it sends.
    func makeReportViewModel(for route: ReportRoute) -> ReportViewModel {
        let generation = generation
        return ReportViewModel(
            route: route, report: report, isCurrent: { [weak self] in self?.generation == generation },
            apply: { [weak self] outcome in self?.apply(outcome) })
    }

    /// The model of the Blocked accounts screen, made for the viewer there is now: after a `reset()` its answers change
    /// nothing, as a report sheet's don't. Unblocking shows an account to the viewer again through `BlockedHandles`,
    /// and takes no banner: the row just goes.
    func makeBlockedAccountsViewModel() -> BlockedAccountsViewModel {
        let generation = generation
        return BlockedAccountsViewModel(
            loadBlocked: loadBlocked, setBlock: setBlock, blocked: blocked,
            isCurrent: { [weak self] in self?.generation == generation })
    }

    /// Blocks the account. The answer is what was done, or nil when the request failed and nothing was: the banner says so.
    /// A `reset()` while the request is out makes the answer the viewer before's: it is nil and nothing is done or said.
    func block(handle: String) async -> ModerationOutcome? {
        let generation = generation
        let outcome: ModerationOutcome
        do {
            try await setBlock.execute(handle: handle, blocked: true)
            guard generation == self.generation else { return nil }
            outcome = ModerationOutcome(
                effects: [.account(handle)],
                banner: String(localized: "Blocked \(handle). You can undo this in Settings."))
        } catch ModerationError.notFound {
            guard generation == self.generation else { return nil }
            // Not a failure to the person: the account is gone, or a block already hides it. It leaves the screen.
            outcome = ModerationOutcome(
                effects: [.account(handle)], banner: String(localized: "That's no longer available."))
        } catch {
            guard generation == self.generation else { return nil }
            AppLog.warning("moderation", "block failed: \(error.localizedDescription)")
            apply(
                ModerationOutcome(
                    effects: [], banner: String(localized: "Couldn't block \(handle). Please try again.")))
            return nil
        }
        apply(outcome)
        return outcome
    }

    /// Hides each account in `BlockedHandles` and tells the screens about it and about each clip, then shows the banner.
    func apply(_ outcome: ModerationOutcome) {
        for effect in outcome.effects {
            switch effect {
            case .account(let handle):
                blocked.hide(handle)
                onAccountBlocked(handle)
            case .clip(let id):
                onClipHidden(id)
            case .comment:
                // The list that shows the comment drops it, from this same outcome.
                break
            }
        }
        show(outcome.banner)
    }

    /// Forgets the banner and every blocked handle: after a sign-in or a sign-out they belong to the viewer before.
    /// A block or a report still out belongs to them too: its answer, when it lands, changes nothing.
    func reset() {
        generation += 1
        bannerTimer?.cancel()
        bannerTimer = nil
        banner = nil
        blocked.reset()
    }

    /// Shows `text` for `bannerDuration` and says it aloud. It replaces a banner that is still up, and the time starts
    /// again.
    private func show(_ text: String) {
        banner = text
        AccessibilityNotification.Announcement(text).post()
        bannerTimer?.cancel()
        let duration = bannerDuration
        bannerTimer = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.banner = nil
        }
    }
}
